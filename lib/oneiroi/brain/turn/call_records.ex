defmodule Oneiroi.Brain.Turn.CallRecords do
  @moduledoc """
  A platform turn's calls kept as emitted, as received and as answered
  (brain#227, kumbukumbu#257): the pieces of each call's arguments as the
  provider streamed them, before the join, with the count of stream
  events that could not be decoded; the joined text as it reached the
  tool code; the result as returned to her, a round's last result with
  its round-count note; and what she was shown back in the next round
  when it differs from what she emitted. Each with its order, round, tool
  name, call id, the digest of the tool list its request carried and, on
  the platform, the upstream host the stream named (brain/tools#20).

  Kept on the turn as it runs and recorded with its ending
  (`Oneiroi.Brain.Turn.Capture`); never a cost of her turn: a part that
  cannot be kept is recorded as missing. A trial and the oracle keep
  their own traces and none of this.
  """

  require Logger

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.Presentations
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Result

  @doc "The request a round asked, for the calls its answer carries: its round, the digest of its tool list, the stream's undecodable count and the upstream host it named (brain/tools#20)."
  @spec asked(map(), non_neg_integer(), term()) :: map()
  def asked(turn, round, response) do
    {undecodable, host} =
      case response do
        {:ok, %Result{undecodable: n, host: host}} -> {n, host}
        _other -> {nil, nil}
      end

    Map.put(turn, :asked, %{
      round: round,
      digest: Map.get(turn, :offered),
      undecodable: undecodable,
      host: host
    })
  end

  @doc "A call that ran: its record kept on the turn."
  @spec ran(map(), map(), String.t()) :: map()
  def ran(%{mode: mode} = turn, _call, _output) when mode in [:trial, :oracle], do: turn

  def ran(turn, call, output) do
    asked = Map.get(turn, :asked) || %{}
    received = to_string(call.arguments)
    shown = Tools.wire_arguments(received)

    record = %{
      round: Map.get(asked, :round),
      tool: call.name,
      call_id: Map.get(call, :id),
      digest: Map.get(asked, :digest),
      emitted: emitted(call, asked),
      received: received,
      result: output,
      shown_back: if(shown != received, do: shown),
      reached: true,
      host: Map.get(asked, :host)
    }

    Map.update(turn, :calls, [record], &(&1 ++ [record]))
  end

  # The pieces as the provider streamed them; a provider that gives none
  # leaves the emitted side not recorded, saying why.
  defp emitted(call, asked) do
    case Map.get(call, :pieces) do
      pieces when is_list(pieces) ->
        %{pieces: pieces, undecodable: Map.get(asked, :undecodable)}

      _none ->
        %{why: "not recorded: the provider gave no pieces for this call"}
    end
  end

  @doc """
  Records the turn's calls with its ending (`outcome`: captured, stopped
  or failed). Never fails her turn: a record that cannot be kept is
  logged without its words and marked missing, so the view says so.
  """
  @spec record(map(), String.t()) :: :ok
  def record(%{mode: mode}, _outcome) when mode in [:trial, :oracle], do: :ok

  def record(turn, outcome) do
    case Map.get(turn, :calls) do
      [_ | _] = calls -> keep(turn, calls, outcome)
      _none -> :ok
    end
  end

  defp keep(turn, calls, outcome) do
    schemas = schemas(turn)

    {records, texts} =
      calls
      |> Enum.with_index(1)
      |> Enum.map_reduce(%{}, fn {call, number}, texts ->
        {record, more} = entry(call, number, schemas)
        {record, Map.merge(texts, more)}
      end)

    case Kumbukumbu.record_tool_calls(
           turn.resident_id,
           turn.session_key,
           turn.turn_ref,
           %{
             runtime: Map.get(turn, :call_runtime) || "platform",
             model: turn.model,
             outcome: outcome,
             calls: records,
             texts: texts
           },
           turn.resident
         ) do
      :ok -> :ok
      {:error, error} -> missing(turn, Oneiroi.Error.metadata(error))
    end
  rescue
    e ->
      missing(
        turn,
        Oneiroi.Error.metadata(
          Error.caught(:brain_call_records_unkept, :brain_call_records_record, e)
        )
      )
  end

  defp missing(turn, metadata) do
    Logger.warning(
      "brain: a turn's call records could not be kept (#{turn.turn_ref})",
      [component: "brain"] ++ Keyword.take(metadata, [:kind, :site])
    )

    Kumbukumbu.tool_calls_missing(turn.resident_id, turn.session_key, turn.turn_ref)
  rescue
    e ->
      failure = Error.caught(:brain_call_records_unkept, :brain_call_records_missing, e)

      Logger.warning(
        "brain: a turn's missing call records could not be marked",
        [component: "brain"] ++ Keyword.take(Oneiroi.Error.metadata(failure), [:kind, :site])
      )

      :ok
  end

  # The tool list each request carried, its text by its digest.
  defp schemas(turn) do
    turn
    |> Map.get(:surface, %{})
    |> Map.get(:presentations, [])
    |> Map.new(&{&1.digest, Presentations.json(&1)})
  end

  defp entry(call, number, schemas) do
    {emitted, emitted_texts} =
      case call.emitted do
        %{raw: raw} ->
          {%{raw: digest(raw)}, %{digest(raw) => raw}}

        %{pieces: pieces} = e ->
          {%{
             pieces: Enum.map(pieces, &digest/1),
             joined: digest(Enum.join(pieces)),
             undecodable: e.undecodable
           }, Map.new([Enum.join(pieces) | pieces], &{digest(&1), &1})}

        why ->
          {why, %{}}
      end

    words =
      [call.received, call.result, call.shown_back]
      |> Enum.filter(&is_binary/1)
      |> Map.new(&{digest(&1), &1})

    schema =
      case schemas[call.digest] do
        nil -> %{}
        text -> %{call.digest => text}
      end

    record = %{
      number: number,
      round: call.round,
      tool: call.tool,
      action: action(call.received || raw_of(call.emitted)),
      call_id: call.call_id,
      schema: call.digest,
      emitted: emitted,
      received: digest(call.received),
      result: digest(call.result),
      shown_back: call.shown_back && digest(call.shown_back),
      reached: call.reached,
      matched: Map.get(call, :matched),
      host: Map.get(call, :host)
    }

    {record, emitted_texts |> Map.merge(words) |> Map.merge(schema)}
  end

  defp raw_of(%{raw: raw}), do: raw
  defp raw_of(_emitted), do: nil

  defp action(received) do
    case Jason.decode(received || "") do
      {:ok, %{"action" => action}} when is_binary(action) -> action
      _other -> nil
    end
  end

  defp digest(nil), do: nil
  defp digest(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  @old_kit "emitted: not recorded by this runner version"

  @doc """
  A runner turn's calls (brain#227): what reached the MCP endpoint, as
  its tool records kept it, paired with what the kit reports Claude Code
  emitted. Paired by the call id Claude Code sends, else by order and
  tool name where they match without ambiguity; anything else is kept
  unpaired and shown as not matched. A kit that reports nothing
  (`emitted` nil) is an older kit: each emitted side says so. An emitted
  call nothing received, once every received call is paired, never
  reached the platform. The received calls keep their order, the
  transcript lines' own; the emitted-only follow them.
  """
  @spec runner(map(), [map()], [map()] | nil) :: map()
  def runner(turn, received, emitted) do
    calls =
      case emitted do
        nil -> Enum.map(received, &runner_call(&1, %{why: @old_kit}, true))
        list -> pair(received, Enum.map(list, &kit_call/1))
      end

    turn |> Map.put(:calls, calls) |> Map.put(:call_runtime, "runner")
  end

  defp kit_call(%{} = e) do
    %{
      id: e["id"] || e[:id],
      tool: String.replace_prefix(to_string(e["name"] || e[:name]), "mcp__oneiroi__", ""),
      input: e["input"] || e[:input]
    }
  end

  defp pair(received, emitted) do
    # Each its own, however alike two calls are.
    received = Enum.with_index(received, &Map.put(&1, :i, &2))
    emitted = Enum.with_index(emitted, &Map.put(&1, :i, &2))
    by_id = for e <- emitted, is_binary(e.id), into: %{}, do: {e.id, e}

    {paired, rest_r} = Enum.reduce(received, {%{}, []}, &by_id(&1, &2, by_id))

    used = paired |> Map.values() |> MapSet.new()
    rest_e = Enum.reject(emitted, &MapSet.member?(used, &1))

    # By order only where the names line up one for one.
    {paired, unmatched_r, unmatched_e} =
      if rest_r != [] and Enum.map(rest_r, & &1.tool) == Enum.map(rest_e, & &1.tool),
        do: {Enum.zip(rest_r, rest_e) |> Enum.into(paired), [], []},
        else: {paired, rest_r, rest_e}

    every_paired? = unmatched_r == []

    received_calls = Enum.map(received, &received_call(&1, paired[&1]))

    emitted_only =
      Enum.map(unmatched_e, fn e ->
        %{
          round: nil,
          tool: e.tool,
          call_id: e.id,
          digest: nil,
          emitted: emitted_side(e),
          received: nil,
          result: nil,
          shown_back: nil,
          reached: if(every_paired?, do: false, else: nil),
          matched: if(every_paired?, do: true, else: false)
        }
      end)

    received_calls ++ emitted_only
  end

  defp by_id(r, {paired, rest}, by_id) do
    case r[:tool_use_id] && by_id[r[:tool_use_id]] do
      %{} = e -> {Map.put(paired, r, e), rest}
      nil -> {paired, rest ++ [r]}
    end
  end

  defp received_call(r, %{} = e), do: runner_call(r, emitted_side(e), true)

  defp received_call(r, nil) do
    r
    |> runner_call(
      %{why: "not matched: no emitted call pairs with this one without ambiguity"},
      true
    )
    |> Map.put(:matched, false)
  end

  defp emitted_side(%{input: input}) when is_binary(input), do: %{raw: input}
  defp emitted_side(%{input: input}) when is_map(input), do: %{raw: Jason.encode!(input)}
  defp emitted_side(_e), do: %{why: "not recorded: the kit reported no input for this call"}

  defp runner_call(r, emitted, reached) do
    %{
      round: nil,
      tool: r.tool,
      call_id: r[:tool_use_id],
      digest: nil,
      emitted: emitted,
      received: r.received,
      result: r.result,
      shown_back: nil,
      reached: reached,
      matched: true
    }
  end

  @doc "A round's last result, as she was sent it: with its round-count note (brain#51)."
  @spec counted(map(), [map()]) :: map()
  def counted(turn, []), do: turn

  def counted(turn, results) do
    case {Map.get(turn, :calls), List.last(results)} do
      {[_ | _] = calls, %{content: content}} ->
        {last, rest} = List.pop_at(calls, -1)
        %{turn | calls: rest ++ [%{last | result: content}]}

      _none ->
        turn
    end
  end
end
