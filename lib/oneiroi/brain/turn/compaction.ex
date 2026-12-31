defmodule Oneiroi.Brain.Turn.Compaction do
  @moduledoc """
  Compaction is ours (spec §5): when a session's messages since its last
  compaction reach `BRAIN_COMPACT_AFTER_MESSAGES`, the turn opens with a
  memory flush, where the resident, given the messages about to be
  summarised and its tools, bookmarks what it wants to keep; then a
  summary that never deletes history, recorded as `Compacted` on the
  session with the store sequence it covers. The live transcript the
  next turn sees is what follows that sequence, under the summary.

  Both calls go through the ledger as chat. A failure of either leaves
  the session as it was and the turn goes on uncompacted; the next turn
  tries again, since the count is still over the line. Nothing is logged
  about the content.

  A work turn's lease deadline (sunna/work#13, brain/turn#4) is read
  before each of the flush's model calls, each of its tool calls and the
  summary's call, as the turn loop reads it: once it has passed, no model
  call is made and the compaction fails with `brain_turn_lease_lost`, and
  a tool call answers the lease's refusal.
  """

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.History
  alias Oneiroi.Brain.Turn.Lease
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Result

  @doc "Compacts the turn's session if due. Her safe word in the flush, in its words or a call, stops the turn. Otherwise returns `:ok`, `:skipped`, or the failure."
  @spec maybe(map()) :: :ok | :stopped | :skipped | {:error, term()}
  def maybe(turn) do
    {result, _turn} = run_if_due(turn)
    result
  end

  @doc "Compact before assembly and retain the tool families called in the flush."
  def prepare(turn), do: elem(run_if_due(turn), 1)

  defp run_if_due(turn) do
    case over_the_line(turn) do
      {:ok, session} -> compact(turn, session)
      :no -> {:skipped, turn}
    end
  end

  @doc "Whether the turn's session has outgrown its window, so its next turn compacts first; reads, compacts nothing (brain#41)."
  @spec due?(map()) :: boolean()
  def due?(turn), do: over_the_line(turn) != :no

  # One line for the turn and the preview, so the preview cannot say a
  # compaction is coming that the turn would not run.
  # Off (brain#60), nothing is ever over the line: the window truncates.
  defp over_the_line(turn) do
    if Config.fetch!(:brain, :compaction), do: over(turn), else: :no
  end

  defp over(turn) do
    threshold = Config.fetch!(:brain, :compact_after_messages)

    case Kumbukumbu.uncompacted(turn.resident_id, turn.session_key) do
      {:ok, session, count} when count >= threshold -> {:ok, session}
      _other -> :no
    end
  end

  defp compact(turn, session) do
    messages = Kumbukumbu.since_compaction(turn.resident_id, turn.session_key)
    through = messages |> Enum.map(& &1.sequence) |> Enum.max(fn -> 0 end)

    zone = History.zone(turn.resident_id)
    transcript = History.messages(messages, zone)

    {result, turn} = flush(turn, transcript)

    result =
      with :ok <- result,
           {:ok, summary} <- summarise(turn, session, History.words(messages, zone)) do
        Kumbukumbu.compact(
          turn.resident_id,
          turn.session_key,
          turn.turn_ref,
          through,
          summary,
          turn.resident
        )
      end

    {result, turn}
  end

  # The flush is a tool round or two with the reply discarded: what it
  # produces is bookmarks, not words. Her safe word in it, in the words
  # or a call, stops the turn before assembly (brain/turn#2).
  defp flush(turn, transcript) do
    prompt = Nisaba.prompt_message("memory_flush")
    notice = get_in(Tools.surface_opened_of(turn) || %{}, [:notice])
    context = if notice in [nil, ""], do: [], else: [%{role: :system, content: notice}]
    messages = transcript ++ context ++ [prompt]
    rounds = Config.fetch!(:brain, :tool_rounds)
    loop(turn, messages, 0, rounds)
  end

  defp loop(turn, messages, round, rounds) do
    if Lease.lapsed?(turn),
      do: {lapsed(), turn},
      else: flush_call(turn, messages, round, rounds)
  end

  defp flush_call(turn, messages, round, rounds) do
    request =
      Nisaba.provider_request(turn.model, messages,
        tools: Tools.definitions_for(turn.resident_id, turn)
      )

    case Nisaba.call(turn.resident_id, :chat, request, turn.resident) do
      {:ok, %Result{} = result} -> answered(turn, messages, round, rounds, result)
      {:error, reason} -> {{:error, reason}, turn}
    end
  end

  # Her words first, before any of the round's calls runs, as the turn
  # loop's stream ends on the word before its round's calls run; then
  # her calls, split at the first carrying the word (brain#206).
  defp answered(turn, messages, round, rounds, %Result{content: content, tool_calls: calls}) do
    text = to_string(content)

    cond do
      SafeWord.in?({:text, text}) ->
        {:stopped, stop(turn, :words, SafeWord.cut(text))}

      calls in [nil, []] ->
        {:ok, turn}

      true ->
        case SafeWord.split(calls) do
          {before, [call | _]} ->
            {_results, turn} = run_calls(before, turn)
            {:stopped, stop(turn, {:call, Tools.call_label(call.name, call.arguments)}, text)}

          {_, []} when round < rounds ->
            {results, turn} = run_calls(calls, turn)
            loop(turn, messages ++ [assistant(calls) | results], round + 1, rounds)

          {_, []} ->
            {:ok, turn}
        end
    end
  end

  # The one stop outcome every ending reads (brain/turn#2): its cause and
  # the stopping round's words it keeps. A stop in a call also names the
  # call for the stop line (brain/turn#3); a stop in words names none.
  defp stop(turn, cause, text) do
    turn = Map.put(turn, :flush_stop, %{cause: cause, text: text})

    case cause do
      {:call, label} -> Map.put(turn, :dropped_call, label)
      :words -> turn
    end
  end

  defp run_calls(calls, turn) do
    Enum.map_reduce(calls, turn, fn call, turn ->
      {output, turn} =
        if Lease.lapsed?(turn),
          do: {Lease.refusal(), turn},
          else: Tools.execute(call.name, call.arguments, turn)

      {%{role: :tool, tool_call_id: call.id, content: output}, turn}
    end)
  end

  # A work turn whose lease deadline has passed starts no model call in
  # its compaction either (sunna/work#13): the session stays uncompacted.
  defp lapsed, do: {:error, Error.new(:brain_turn_lease_lost, :brain_compaction_lease_lapsed)}

  defp assistant(calls) do
    %{
      role: :assistant,
      content: "",
      tool_calls:
        Enum.map(
          calls,
          &%{
            id: &1.id,
            type: "function",
            function: %{name: &1.name, arguments: Tools.wire_arguments(&1.arguments)}
          }
        )
    }
  end

  defp summarise(turn, session, transcript) do
    if Lease.lapsed?(turn), do: lapsed(), else: summary_call(turn, session, transcript)
  end

  defp summary_call(turn, session, transcript) do
    previous =
      case session.summary do
        nil -> ""
        text -> "What you summarised before, to fold in:\n\n" <> text
      end

    prompt = Nisaba.prompt_message("compaction", %{previous: previous})
    request = Nisaba.provider_request(turn.model, [prompt | transcript])

    case Nisaba.call(turn.resident_id, :chat, request, turn.resident) do
      {:ok, %Result{content: content}} when is_binary(content) and content != "" ->
        {:ok, content}

      {:ok, %Result{}} ->
        {:error, Error.new(:brain_summary_empty, :brain_compaction_summary_empty)}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
