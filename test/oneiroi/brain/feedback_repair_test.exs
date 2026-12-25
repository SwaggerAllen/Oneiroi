defmodule Oneiroi.Brain.FeedbackRepairTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.Loop
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Nisaba.Provider.Fake

  @messages [%{role: :user, content: "hello"}]
  @bad %{id: "f", name: "memory", arguments: ~s|{"action":"feedback"}|}
  @good %{id: "g", name: "memory", arguments: ~s|{"action":"feedback","used":[]}|}
  @bookmarks %{id: "b", name: "bookmark", arguments: ~s|{"action":"list"}|}
  @write %{
    id: "j",
    name: "journal",
    arguments: ~s|{"action":"add","kind":"note","text":"dropped"}|
  }
  @noted "Noted: nothing in front of you was used this turn."

  setup do
    account = Fixtures.account!()
    r = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, key} = Kumbukumbu.main_session(r.id, account.id, witness)

    turn =
      %Oneiroi.Brain.Turn.Run{
        resident_id: r.id,
        resident: Actor.new(:resident, r.id, "fake/model"),
        ledger: r.id,
        payer: witness,
        purpose: :chat,
        session_key: key,
        turn_ref: "test-repair",
        started_at: Clock.now(),
        model: "fake/model",
        extended_to: 2,
        uses: [%{stage: "returned"}]
      }
      |> Tools.open_surface()

    {:ok, turn: turn}
  end

  defp run(turn, script, round \\ 1) do
    Process.put(:answers, script)
    Process.put(:requests, [])

    Fake.script(fn request ->
      Process.put(:requests, [{request.messages, request.tools} | Process.get(:requests)])
      [answer | rest] = Process.get(:answers)
      Process.put(:answers, rest)

      case answer do
        :stop ->
          send(self(), {:brain_stop, :witness})
          {:ok, ""}

        :error ->
          Fake.fail(:schema_invalid)
          Fake.complete(request, "fake")

        other ->
          other
      end
    end)

    {reply, final} = Loop.converse(turn, @messages, round)
    assert Process.get(:answers) == []
    [first | requests] = Enum.reverse(Process.get(:requests))
    assert first == {@messages, Tools.definitions_for(turn.resident_id, turn)}
    {reply, final, requests}
  end

  defp exchange(words, pairs) do
    calls =
      for {call, _} <- pairs,
          do: %{id: call.id, type: "function", function: Map.take(call, [:name, :arguments])}

    results =
      for {call, output} <- pairs, do: %{role: :tool, tool_call_id: call.id, content: output}

    [%{role: :assistant, content: words, tool_calls: calls} | results]
  end

  defp records(final, pairs) do
    assert Enum.map(final.tools, & &1.content) ==
             for({c, out} <- pairs, do: "#{c.name}(#{c.arguments}) -> #{out}")
  end

  defp output(turn, call), do: elem(Tools.execute(call.name, call.arguments, turn), 0)

  defp repair(turn, call \\ @bad) do
    assert [_] = tools = Tools.feedback_definition(turn)
    {@messages ++ exchange("W", [{call, output(turn, call)}]), tools}
  end

  test "3b F3 terminal refusal, accepted repair and no third request", %{turn: turn} do
    assert {{:ok, %{content: "W", tool_calls: []}}, final, requests} =
             run(turn, [{:calls, [@bad], "W"}, {:calls, [@good]}])

    assert requests == [repair(turn)]
    assert final.feedback.answer.reading == "list"
    records(final, [{@bad, output(turn, @bad)}, {@good, @noted}])
  end

  test "3c the second refusal ends the turn", %{turn: turn} do
    assert {{:ok, %{content: "W", tool_calls: []}}, final, requests} =
             run(turn, [{:calls, [@bad], "W"}, {:calls, [@bad]}])

    assert requests == [repair(turn)]
    assert final.feedback_repair == :spent
    {first, seen} = Tools.execute(@bad.name, @bad.arguments, turn)
    records(final, [{@bad, first}, {@bad, output(seen, @bad)}])
  end

  test "3d success ends the turn immediately", %{turn: turn} do
    assert {{:ok, %{content: "W", tool_calls: []}}, final, []} =
             run(turn, [{:calls, [@good], "W"}])

    records(final, [{@good, @noted}])
  end

  test "3e at the bound only feedback runs in either batch", %{turn: turn} do
    assert {{:ok, %{content: "W", tool_calls: [@write, @bad]}}, final, requests} =
             run(turn, [{:calls, [@write, @bad], "W"}, {:calls, [@write, @good]}], 2)

    assert requests == [repair(turn)]
    assert final.rounds_spent
    assert final.extended_to == 2
    records(final, [{@bad, output(turn, @bad)}, {@good, @noted}])
  end

  test "a failed repair at the bound also keeps the original calls", %{turn: turn} do
    assert {{:ok, %{content: "W", tool_calls: [@write, @bad]}}, final, requests} =
             run(turn, [{:calls, [@write, @bad], "W"}, :error], 2)

    assert requests == [repair(turn)]
    records(final, [{@bad, output(turn, @bad)}])
  end

  test "a stop during repair separates nonblank parts of the reply", %{turn: turn} do
    said = "more " <> String.upcase("ouroboros")

    for {original, expected} <- [{"W", "W\n\n" <> said}, {"  ", said}] do
      assert {{:stopped, :safe_word, ^expected}, _, [_]} =
               run(turn, [{:calls, [@bad], original}, {:ok, said <> " ignored"}])
    end
  end

  test "3f blank bound delivers both results to last word, whose own refusal gets one repair", %{
    turn: turn
  } do
    assert {{:ok, %{content: "W", tool_calls: []}}, final, requests} =
             run(
               turn,
               [{:calls, [@bookmarks, @bad]}, {:calls, [@bad], "W"}, {:calls, [@good]}],
               2
             )

    {first, seen} = Tools.execute(@bad.name, @bad.arguments, %{turn | tool_round: 2})
    batch = [{@bookmarks, output(turn, @bookmarks)}, {@bad, first}]
    second = {@bad, output(seen, @bad)}
    history = @messages ++ exchange("", batch)
    nudge = %{role: :user, content: Prompt.render!("tool_rounds_feedback")}
    tools = Tools.feedback_definition(turn)
    assert requests == [{history ++ [nudge], tools}, {history ++ exchange("W", [second]), tools}]
    records(final, batch ++ [second, {@good, @noted}])
  end

  test "3g ordinary mixed round delivers the refusal with its count", %{turn: turn} do
    assert {{:ok, %{content: "done", tool_calls: []}}, final, requests} =
             run(turn, [{:calls, [@bookmarks, @bad]}, {:ok, "done"}])

    listed = {@bookmarks, output(turn, @bookmarks)}
    refusal = output(turn, @bad)
    count = Prompt.render!("tool_round", %{round: 2, rounds: 2, left: 0})
    messages = @messages ++ exchange("", [listed, {@bad, refusal <> "\n\n" <> count}])
    assert requests == [{messages, Tools.definitions_for(turn.resident_id, turn)}]
    assert final.feedback_repair == :unused
    records(final, [listed, {@bad, refusal}])
  end

  test "3h stop, safe word and provider error preserve the reply", %{turn: turn} do
    unsafe = %{
      @bad
      | arguments: Jason.encode!(%{action: "feedback", used: [String.upcase("ouroboros")]})
    }

    for {answer, by} <- [
          {:stop, :witness},
          {{:calls, [unsafe, @good]}, :safe_word},
          {:error, nil}
        ] do
      {result, final, requests} = run(turn, [{:calls, [@bad], "W"}, answer])

      if by,
        do: assert(result == {:stopped, by, "W"}),
        else: assert(match?({:ok, %{content: "W", tool_calls: []}}, result))

      assert requests == [repair(turn)]
      records(final, [{@bad, output(turn, @bad)}])
    end
  end

  test "3i trial and oracle make no repair request", %{turn: turn} do
    for mode <- [:trial, :oracle] do
      turn = %{turn | mode: mode}

      assert {{:ok, %{content: "W", tool_calls: []}}, final, []} =
               run(turn, [{:calls, [@bad], "W"}])

      {words, _} = Tools.execute(@bad.name, @bad.arguments, turn, mode: mode)
      records(final, [{@bad, words}])
    end
  end

  test "a body refusal leaves the slot open and repair words follow the reply", %{turn: turn} do
    conflict = %{@bad | arguments: ~s|{"action":"feedback","used":["abc"],"no_memory":true}|}

    assert {{:ok, %{content: "W\n\nmore"}}, final, requests} =
             run(turn, [{:calls, [conflict], "W"}, {:calls, [@good], "more"}])

    assert requests == [repair(turn, conflict)]
    assert final.feedback.answer.reading == "list"
    records(final, [{conflict, output(turn, conflict)}, {@good, @noted}])
  end

  # See test/fixtures/brain/rebuilt/README.md for the reported batch.
  test "F5 seven journal calls in one round, plus a synthetic seven rounds", %{turn: turn} do
    calls = for i <- 1..7, do: %{id: "j#{i}", name: "journal", arguments: ~s|{"action":"add"}|}

    for rounds <- [[calls], Enum.map(calls, &[&1])] do
      script = Enum.map(rounds, &{:calls, &1}) ++ [{:ok, "done"}]
      {{:ok, %{content: "done"}}, final, requests} = run(%{turn | extended_to: 8}, script)
      assert length(requests) == length(rounds)
      assert [first | repeated] = final.tools
      assert length(repeated) == 6
      assert first.content =~ Structure.opening()
      assert first.content =~ "kind is required"
      assert first.content =~ "text is required"
      assert first.content =~ "A call that fits: journal"
      refute first.content =~ "same call"
      for record <- repeated, do: assert(record.content =~ "same call refused in round 1")
    end
  end
end
