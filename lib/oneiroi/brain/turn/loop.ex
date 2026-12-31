defmodule Oneiroi.Brain.Turn.Loop do
  @moduledoc """
  The turn's tool loop (spec §5): a round is one streamed call; the
  model's tool calls run (`Oneiroi.Brain.Tools.execute/4`) and go back
  for the next round, until it answers in words, a stop arrives, or
  the rounds are spent.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Live
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Brain.Turn.Lease
  alias Oneiroi.Brain.Turn.Presentations
  alias Oneiroi.Config
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Result

  @said {__MODULE__, :said}

  @stopped {__MODULE__, :stopped}

  # The tool loop (spec §5): a round is one streamed call; tool calls run
  # against the core and go back as `tool` messages for the next round,
  # until the model answers in words or the round bound is reached, when
  # the model's last words stand as the reply.
  def converse(turn, messages, round) do
    request =
      Nisaba.provider_request(turn.model, messages,
        tools: Tools.definitions_for(turn.resident_id, turn)
      )

    rounds = rounds(turn)

    {response, turn} = ask(turn, request, "opened", round)

    case response do
      {:ok, %Result{} = result} ->
        finish_round(Map.put(turn, :tool_round, round), messages, round, rounds, result)

      other ->
        {other, turn}
    end
  end

  defp finish_round(turn, messages, round, rounds, %Result{tool_calls: calls} = result) do
    case {stop_asked(), calls} do
      {by, _calls} when not is_nil(by) ->
        {{:stopped, by, to_string(result.content)}, turn}

      {nil, []} ->
        {{:ok, result}, turn}

      {nil, calls} ->
        case SafeWord.split(calls) do
          {_before, []} -> with_calls(turn, messages, round, rounds, result, calls)
          {before, [dropped | _rest]} -> stopped_in_call(turn, result, before, dropped)
        end
    end
  end

  # Her safe word inside a call (brain#98): the calls before it run and
  # stand; it and every call after it are dropped, never run; the turn
  # ends there, as brain#61's stop does, and the stop line names the
  # call. On 2026-11-13 a garbled letter_send ended in the word in
  # capitals and the turn went on, because the stream's catch reads only
  # the reply's words and a call's arguments never pass through it. A
  # quote of the word in capitals inside a write costs that one write:
  # that is the design, the price of a brake on every channel her words
  # take, and the lowercase convention is how she talks about the word
  # without pulling it.
  defp stopped_in_call(turn, result, before, dropped) do
    {_results, turn} = run_tools(turn, Enum.reject(before, &feedback_call?/1))

    {{:stopped, :safe_word, to_string(result.content)},
     Map.put(turn, :dropped_call, Tools.call_label(dropped.name, dropped.arguments))}
  end

  defp with_calls(turn, messages, round, rounds, result, calls) do
    cond do
      # The reply with its memory_feedback (kumbukumbu#46): the call
      # is recorded and the reply stands, with no further round, so
      # the feedback costs no extra call.
      feedback_only?(calls, result) ->
        {results, turn} = run_tools(turn, calls)
        repair_feedback(turn, messages, result, {calls, results}, false)

      round < rounds ->
        {results, turn} = run_tools(turn, calls)
        # Read after the round's tools ran: a rounds_extend in it moves
        # the bound the notice counts against (brain#99).
        results = counted(results, round + 1, rounds(turn))
        turn = CallRecords.counted(turn, results)

        assistant = %{
          role: :assistant,
          content: result.content,
          tool_calls: wire_calls(calls)
        }

        converse(turn, messages ++ [assistant | results], round + 1)

      # The rounds are spent (brain#50): words the model wrote with
      # its last calls stand; with none, the calls are run and it is
      # asked once more, able to call nothing, for its answer from
      # what it has, so a turn that read until the bound still says
      # something rather than nothing.
      blank?(result.content) ->
        {results, turn} = run_tools(turn, calls)

        assistant = %{
          role: :assistant,
          content: result.content,
          tool_calls: wire_calls(calls)
        }

        last_word(Map.put(turn, :rounds_spent, true), messages ++ [assistant | results])

      # Words beside calls at the bound: they stand, and the turn is
      # still one that ran out of rounds (sunna#26 continues it).
      true ->
        feedback = Enum.filter(calls, &feedback_call?/1)
        {results, turn} = run_tools(turn, feedback)

        repair_feedback(
          Map.put(turn, :rounds_spent, true),
          messages,
          result,
          {feedback, results},
          true
        )
    end
  end

  # Only terminal results need delivery. A successful call owns the
  # slot, and ordinary rounds already return their results (brain#198).
  defp repair_feedback(turn, messages, result, {calls, results}, keep_calls?) do
    original = if keep_calls?, do: result, else: %{result | tool_calls: []}

    if calls != [] and turn.mode not in [:trial, :oracle] and is_nil(turn.feedback.answer) and
         Map.get(turn, :feedback_repair, :unused) == :unused do
      turn = Map.put(turn, :feedback_repair, :spent)
      assistant = %{role: :assistant, content: result.content, tool_calls: wire_calls(calls)}

      request =
        Nisaba.provider_request(turn.model, messages ++ [assistant | results],
          tools: Tools.feedback_definition(turn)
        )

      {response, turn} = ask(turn, request, "feedback", turn.tool_round + 1)

      case response do
        {:ok, reply} -> finish_repair(turn, original, reply)
        {:stopped, by, said} -> {{:stopped, by, join_words(original.content, said)}, turn}
        {:error, _} -> {{:ok, original}, turn}
      end
    else
      {{:ok, original}, turn}
    end
  end

  defp join_words(original, more) do
    cond do
      blank?(more) -> original
      blank?(original) -> more
      true -> original <> "\n\n" <> more
    end
  end

  defp finish_repair(turn, original, reply) do
    calls = Enum.filter(reply.tool_calls, &feedback_call?/1)

    case {stop_asked(), SafeWord.split(calls)} do
      {nil, {before, [dropped | _]}} ->
        stopped_in_call(turn, original, before, dropped)

      {nil, {calls, []}} ->
        {_, turn} = run_tools(turn, calls)

        words = join_words(original.content, reply.content)
        {{:ok, %{original | content: words}}, turn}

      {by, _} ->
        {{:stopped, by, to_string(original.content)}, turn}
    end
  end

  defp last_word(turn, messages) do
    feedback_tools = final_feedback_tools(turn)

    nudge = %{
      role: :user,
      content:
        Nisaba.render_prompt!(
          if(feedback_tools == [], do: "tool_rounds_spent", else: "tool_rounds_feedback")
        )
    }

    request =
      case feedback_tools do
        [] ->
          Nisaba.provider_request(turn.model, messages ++ [nudge],
            tools: Tools.definitions_for(turn.resident_id, turn),
            tool_choice: "none"
          )

        [_feedback] ->
          Nisaba.provider_request(turn.model, messages ++ [nudge], tools: feedback_tools)
      end

    role = if feedback_tools == [], do: "opened", else: "feedback"
    {response, turn} = ask(turn, request, role, turn.tool_round + 1)

    case response do
      {:ok, %Result{} = result} ->
        calls =
          Enum.filter(result.tool_calls, &(feedback_tools != [] and feedback_call?(&1)))

        finish_round(turn, messages, rounds(turn), rounds(turn), %{result | tool_calls: calls})

      other ->
        {other, turn}
    end
  end

  defp final_feedback_tools(%{mode: mode, feedback: %{answer: nil}} = turn)
       when mode not in [:trial, :oracle] do
    if Toolkit.uses_memory?(turn.injections, turn.uses) do
      Tools.feedback_definition(turn)
    else
      []
    end
  end

  defp final_feedback_tools(_turn), do: []

  # The running count (brain#51): the last result of each round says
  # which round it was, of how many, and what happens when they are
  # spent, so the bound is something she can plan around rather than
  # meet. Only the model reads it; the captured calls are as they ran.
  defp counted([], _round, _rounds), do: []

  defp counted(results, round, rounds) do
    {last, rest} = List.pop_at(results, -1)

    note =
      Nisaba.render_prompt!("tool_round", %{round: round, rounds: rounds, left: rounds - round})

    rest ++ [%{last | content: last.content <> "\n\n" <> note}]
  end

  # The oracle reads for a long question and has rounds of its own. A
  # batch has a turn's rounds for each message it carries (brain#66), so
  # answering them together never leaves less than separate turns would.
  defp rounds(%{mode: :oracle}), do: Config.fetch!(:brain, :oracle_tool_rounds)

  defp rounds(%{extended_to: to}) when is_integer(to), do: to

  defp rounds(turn), do: rounds_each() * Map.get(turn, :batch, 1)

  def rounds_each, do: Config.fetch!(:brain, :tool_rounds)

  defp blank?(content), do: not is_binary(content) or String.trim(content) == ""

  # A cut answer names the oracle (brain#49), the size trigger: the
  # question is still hers to name, so nothing is dispatched for her.
  defp feedback_only?(calls, %Result{content: content}) do
    (is_binary(content) or is_nil(content)) and Enum.all?(calls, &feedback_call?/1)
  end

  defp feedback_call?(%{name: "feedback"}), do: true

  defp feedback_call?(%{name: "memory", arguments: raw}),
    do: Tools.decode_arguments(raw)["action"] == "feedback"

  defp feedback_call?(_other), do: false

  # A trial streams to nobody: the session topic is the resident's and
  # the witness's, and a trial is neither's conversation (eunomia#12).
  # The oracle (brain#49) bills her ledger under `oracle` and streams to
  # nobody: it has no conversation of its own.
  defp ask(%{mode: :oracle} = turn, request, _, _),
    do: {Nisaba.call(turn.resident_id, :oracle, request, turn.resident), turn}

  defp ask(%{mode: :trial} = turn, request, _, _),
    do: {Nisaba.call(turn.ledger, turn.purpose, request, turn.payer), turn}

  # Nisaba checks these before invoking the provider. A failed preflight
  # must not certify a list that never left the platform.
  @before_provider ~w(nisaba_unknown_purpose nisaba_no_witness gaia_no_key nisaba_lapsed nisaba_budget_exceeded)a
  defp ask(turn, request, role, round) do
    case stop_asked() do
      nil ->
        # A work turn whose lease deadline has passed starts no model
        # call (sunna/work#13): the session is killing it, or a write found
        # its lease gone.
        if Lease.lapsed?(turn),
          do: {{:error, Error.new(:brain_turn_lease_lost, :brain_loop_lease_lapsed)}, turn},
          else: asked(turn, request, role, round)

      by ->
        {{:stopped, by, ""}, turn}
    end
  end

  defp asked(turn, request, role, round) do
    recorded = Presentations.record(turn, role, request.tools, round)

    case stream(turn, request) do
      {:error, %{kind: kind}} = stop when kind in @before_provider -> {stop, turn}
      response -> {response, CallRecords.asked(recorded, round, response)}
    end
  end

  # The stop (brain#61): the witness's Stop sends the running turn
  # `{:brain_stop, :witness}`; her safe word, said in capitals, is caught
  # in the stream as it arrives. Either ends the provider's call at the
  # next chunk (`Nisaba.halt/0`), keeps what was said up to the stop, and
  # runs nothing after it: no tool, no further round.
  defp stream(turn, request) do
    Live.status(turn, "thinking", nil)
    Process.put(@said, "")
    Process.delete(@stopped)

    # The provider's stream is read here for the stop and the safe word
    # alone; nothing of it is broadcast (the witness, 2026-11-21: her
    # reply lands whole, brain#111).
    sink = fn delta ->
      said = Process.get(@said, "") <> delta
      Process.put(@said, said)

      by = if SafeWord.in?({:text, said}), do: :safe_word, else: stop_asked()

      if by && is_nil(Process.get(@stopped)) do
        Process.put(@stopped, by)
        Nisaba.halt()
      end
    end

    result = Nisaba.stream(turn.resident_id, turn.purpose, request, turn.resident, sink)

    case Process.get(@stopped) do
      nil -> result
      by -> {:stopped, by, up_to_stop(Process.get(@said, ""), by)}
    end
  end

  defp up_to_stop(text, :safe_word), do: SafeWord.cut(text)
  defp up_to_stop(text, _by), do: text

  defp stop_asked do
    receive do
      {:brain_stop, by} -> by
    after
      0 -> nil
    end
  end

  defp run_tools(turn, calls) do
    Enum.reduce(calls, {[], turn}, fn call, {results, turn} ->
      # Bounded where it ran, every cut naming the call that reads on
      # (`Tools.execute/4`, brain#139).
      # Nor any tool call once a work turn's deadline has passed (sunna/work#13).
      {output, turn} =
        if Lease.lapsed?(turn), do: {Lease.refusal(), turn}, else: use_tool(turn, call)

      result = %{role: :tool, tool_call_id: call.id, content: output}

      record = %{
        role: :tool,
        content: "#{call.name}(#{call.arguments}) -> #{output}",
        sent_at: Clock.now(),
        actor: turn.resident
      }

      turn = CallRecords.ran(%{turn | tools: turn.tools ++ [record]}, call, output)
      {results ++ [result], traced(turn, call, output)}
    end)
  end

  # A trial keeps each call for the witness's card (eunomia#31), the
  # kind read from the decision `Tools.trial/3` acts on, so the trace
  # says a call ran only when it did. A real turn keeps none: its calls
  # are captured as `tool` messages already.
  defp traced(%{mode: :trial} = turn, call, output) do
    step = %{
      tool: call.name,
      arguments: call.arguments,
      kind: if(Tools.call_kind(call.name, call.arguments) == :read, do: :read, else: :mocked),
      result: output
    }

    %{turn | trace: turn.trace ++ [step]}
  end

  defp traced(turn, _call, _output), do: turn

  # Every call runs through `Tools.execute/4` (brain#137): a trial's
  # writes are answered and never run, the turn carrying the numbers its
  # answers have minted so far; the oracle reads everything she can read
  # and writes nothing but its answer (brain#49).
  defp use_tool(%{mode: :trial} = turn, call),
    do: Tools.execute(call.name, call.arguments, turn, mode: :trial)

  defp use_tool(%{mode: :oracle} = turn, call),
    do: Tools.execute(call.name, call.arguments, turn, mode: :oracle)

  defp use_tool(turn, call) do
    Live.status(turn, "tool", %{name: call.name})

    Tools.execute(call.name, call.arguments, turn,
      uses: :collect,
      run_action: &extend_rounds/2,
      call_id: call_id(turn, call)
    )
  end

  # The call's own identity (brain#225): its round and the model's id for
  # it, the same when the round's calls run again, apart for every call.
  defp call_id(turn, %{id: id}) when is_binary(id) and id != "",
    do: "r#{Map.get(turn, :tool_round, 0)}:#{id}"

  defp call_id(_turn, _call), do: nil

  # Her own turn's rounds (brain#99; Lily's design/adaptive-rounds.md,
  # the witness's word 2026-11-14): once a turn, any time in it, `to` the
  # new total, clamped to BRAIN_TOOL_ROUNDS_MAX, the call spending a
  # round as any call does. A system line both of them read records who,
  # from, to and why, so every extension of the spend is in the record.
  defp extend_rounds(turn, args) do
    case extension(turn, args) do
      {:ok, from, to, note, clamped?} ->
        line = %{
          role: :system,
          content:
            "The resident extended this turn's tool rounds from #{from} to #{to}" <>
              if(clamped?, do: " (asked for more; the ceiling is #{to})", else: "") <>
              ": #{note}",
          sent_at: Clock.now(),
          actor: turn.resident
        }

        {:done,
         "Extended: this turn now has #{to} tool rounds, up from #{from}" <>
           if(clamped?, do: ", the ceiling (you asked for more)", else: "") <>
           ". This call spent one of them, and the extension is once a turn.",
         turn |> Map.put(:extended_to, to) |> Map.update!(:tools, &(&1 ++ [line]))}

      {outcome, why} ->
        {outcome, Tools.not_done() <> why, turn}
    end
  end

  defp extension(%{extended_to: to}, _args) when is_integer(to),
    do: {:refused, "this turn's rounds were extended already, to #{to}; it is once a turn."}

  defp extension(turn, %{"to" => to, "note" => note})
       when is_integer(to) and is_binary(note) do
    from = rounds(turn)
    ceiling = Config.fetch!(:brain, :tool_rounds_max)

    cond do
      String.trim(note) == "" ->
        {:refused, "an extension needs a note saying why."}

      from >= ceiling ->
        {:refused, "this turn already has #{from} rounds, at or past the ceiling of #{ceiling}."}

      to <= from ->
        {:refused, "`to` is the turn's new total; it has #{from} already."}

      true ->
        {:ok, from, min(to, ceiling), String.trim(note), to > ceiling}
    end
  end

  defp extension(_turn, _args),
    do:
      {:malformed,
       "rounds_extend takes `to`, the turn's new total of rounds, and a `note` saying why."}

  defp wire_calls(calls) do
    Enum.map(calls, fn call ->
      %{
        id: call.id,
        type: "function",
        function: %{name: call.name, arguments: Tools.wire_arguments(call.arguments)}
      }
    end)
  end
end
