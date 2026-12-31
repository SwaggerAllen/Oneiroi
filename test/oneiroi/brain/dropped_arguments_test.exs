defmodule Oneiroi.Brain.DroppedArgumentsTest do
  @moduledoc """
  Scarlett's refused calls after brain#223 and brain#224 as fixtures, and
  what a refusal reaches (brain/tools#20; task #246, section 5 items 1, 4
  and 5, examples 1 to 5, 8 and 9). The calls are
  `test/fixtures/brain/dropped_arguments.json`: key names and types with
  placeholder values, run under the noun grammar whose definitions are
  kept, two under verbs, and one synthetic. Each runs as a turn against
  the scripted provider, so its refusal, its record and its view are the
  ones a real turn gets.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools.ToolCallView
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.ToolCall, as: ToolCallRow
  alias Oneiroi.Nisaba.Provider.Fake

  import Ecto.Query, only: [from: 2]

  @fixtures Path.expand("../../fixtures/brain/dropped_arguments.json", __DIR__)
  @not_run "Not done: the tool was not run, because the call does not fit its definition."

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", actor)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, actor)
    configure(%{{:brain, :tool_rounds} => 4})
    {:ok, id: resident.id, key: key, actor: actor, account: account}
  end

  defp fixtures, do: @fixtures |> File.read!() |> Jason.decode!()

  # A turn against the scripted provider: each request kept, in order,
  # and each answered by the next of `script` (a function of the request
  # where it needs one).
  defp turn!(ctx, script, opts \\ []) do
    Process.put(:script, script)
    Process.put(:requests, [])

    Fake.script(fn request ->
      Process.put(:requests, Process.get(:requests) ++ [request])
      [answer | rest] = Process.get(:script)
      Process.put(:script, rest)
      if is_function(answer, 1), do: answer.(request), else: answer
    end)

    result =
      Turn.Run.run(
        ctx.id,
        ctx.key,
        Kumbukumbu.turn_ref(),
        ctx.actor,
        [surface_kind: :chat] ++ opts
      )

    ref =
      case result do
        {:ok, %{turn_ref: ref}} -> ref
        _other -> nil
      end

    {ref, result, Process.get(:requests)}
  end

  defp call(ctx, ref, n) do
    {:ok, call} = Brain.tool_call({:account, ctx.account.id}, ctx.id, ref, n)
    call
  end

  defp tool_messages(request), do: Enum.filter(request.messages, &(&1[:role] == :tool))

  defp verdicts(call), do: Map.new(call.unknown_keys || [], &{&1.key, verdict(&1)})

  defp verdict(%{verdict: :nowhere}), do: "nowhere"

  defp verdict(%{verdict: :other_action, actions: actions}),
    do: "other_action:" <> Enum.join(actions, ",")

  describe "the fixtures (item 1)" do
    test "the fixtures hold names and types, never her values: one per distinct refused call" do
      f = fixtures()
      ids = Enum.map(f["nouns"] ++ f["verbs"], & &1["id"])
      assert ids == Enum.uniq(ids)
      assert length(f["nouns"]) == 12
      assert [%{"id" => "synthetic-pathstr"}] = Enum.filter(f["nouns"], & &1["synthetic"])

      # Placeholders only: empty strings, "placeholder", a placeholder
      # thread path, the action or kind, and small integers.
      for fx <- f["nouns"] ++ f["verbs"],
          {key, value} <- fx["arguments"],
          key not in ~w(action kind) do
        assert value in ["", "placeholder", "threads/placeholder", "C1", 0, 1],
               "#{fx["id"]} #{key}"
      end
    end

    for fx <-
          Jason.decode!(
            File.read!(Path.expand("../../fixtures/brain/dropped_arguments.json", __DIR__))
          )["nouns"] do
      @fx fx
      test "#{fx["id"]} (#{fx["source"]}) is refused under nouns, naming the field and the call that fits",
           ctx do
        fx = @fx
        raw = Jason.encode!(fx["arguments"])
        opts = if fx["open"], do: [surface_additions: [fx["tool"]]], else: []

        {ref, {:ok, _}, _requests} =
          turn!(ctx, [{:calls, [%{name: fx["tool"], arguments: raw}]}, {:ok, "done"}], opts)

        c = call(ctx, ref, 1)
        assert String.starts_with?(c.result.text, @not_run), c.result.text
        for words <- fx["refusal"], do: assert(c.result.text =~ words, words)
        assert c.comparison.verdict == :identical
        assert c.keys_check.status == if(fx["open"], do: :checked, else: :folded)

        for {key, expected} <- fx["keys"] do
          [kind | actions] = String.split(expected, ":")
          got = verdicts(c)[key]
          assert got, "#{key} not reported"
          assert String.starts_with?(got, kind)
          for a <- actions, do: assert(got =~ a)
        end
      end
    end

    for fx <-
          Jason.decode!(
            File.read!(Path.expand("../../fixtures/brain/dropped_arguments.json", __DIR__))
          )["verbs"] do
      @fx fx
      test "#{fx["id"]} is refused under verbs, naming the field", ctx do
        fx = @fx
        configure(%{{:brain, :tool_grammar} => :verbs})
        raw = Jason.encode!(fx["arguments"])

        {ref, {:ok, _}, _requests} =
          turn!(ctx, [{:calls, [%{name: fx["tool"], arguments: raw}]}, {:ok, "done"}])

        c = call(ctx, ref, 1)
        assert c.result.text =~ "Not done", c.result.text
        for words <- fx["refusal"], do: assert(c.result.text =~ words, c.result.text)
      end
    end
  end

  describe "the examples" do
    test "example 1 pieces split mid-value join to action and pathx: refused as unknown, path named, identical",
         ctx do
      pieces = [~s({"action":"re), ~s(ad","pathx":"y"})]

      {ref, {:ok, _}, _} =
        turn!(
          ctx,
          [
            {:calls, [%{name: "household", arguments: Enum.join(pieces), pieces: pieces}]},
            {:ok, "done"}
          ],
          surface_additions: ["household"]
        )

      c = call(ctx, ref, 1)
      assert c.emitted.pieces == pieces
      assert c.received.text == ~s({"action":"read","pathx":"y"})
      assert c.comparison.verdict == :identical

      assert c.result.text =~
               "pathx (sent as \"y\") is not one of this tool's parameters; probably path was meant"

      assert verdicts(c) == %{"pathx" => "nowhere"}
    end

    test "example 2 household skip with hours: refused, hours belongs to watch, thread missing",
         ctx do
      {ref, {:ok, _}, _} =
        turn!(
          ctx,
          [
            {:calls, [%{name: "household", arguments: ~s({"action":"skip","hours":1})}]},
            {:ok, "done"}
          ],
          surface_additions: ["household"]
        )

      c = call(ctx, ref, 1)
      assert c.result.text =~ "thread is required and was not given"
      assert verdicts(c)["hours"] =~ "other_action:"
      assert verdicts(c)["hours"] =~ "watch"
    end

    test "example 3 household read with 126 empty invented keys: refused, nothing run, each found nowhere",
         ctx do
      fx = Enum.find(fixtures()["nouns"], &(&1["id"] == "12-28-t1-c1"))
      invented = Map.keys(fx["arguments"]) -- ["action"]
      assert length(invented) == 126

      {ref, {:ok, _}, _} =
        turn!(
          ctx,
          [
            {:calls, [%{name: "household", arguments: Jason.encode!(fx["arguments"])}]},
            {:ok, "done"}
          ],
          surface_additions: ["household"]
        )

      c = call(ctx, ref, 1)
      assert String.starts_with?(c.result.text, @not_run)
      assert verdicts(c) == Map.new(invented, &{&1, "nowhere"})
    end

    test "example 4 research ask with no question while research is folded: refused naming question; the view says folded",
         ctx do
      {ref, {:ok, _}, _} =
        turn!(ctx, [
          {:calls, [%{name: "research", arguments: ~s({"action":"ask"})}]},
          {:ok, "done"}
        ])

      c = call(ctx, ref, 1)
      assert c.result.text =~ "question is required and was not given"
      assert c.keys_check.status == :folded
      assert c.keys_check.words =~ "folded on this turn"
    end

    test "example 5 the same bad call in rounds 2 and 3 names round 2; twice in round 2, both name round 2, and the records' rounds tell them apart",
         ctx do
      list = %{name: "bookmark", arguments: ~s({"action":"list"})}
      bad = %{name: "household", arguments: ~s({"action":"read","changes":"C1","hours":1})}

      {apart, {:ok, _}, _} =
        turn!(
          ctx,
          [{:calls, [list]}, {:calls, [list]}, {:calls, [bad]}, {:calls, [bad]}, {:ok, "done"}],
          surface_additions: ["household"]
        )

      {together, {:ok, _}, _} =
        turn!(
          ctx,
          [{:calls, [list]}, {:calls, [list]}, {:calls, [bad, bad]}, {:ok, "done"}],
          surface_additions: ["household"]
        )

      a = [call(ctx, apart, 3), call(ctx, apart, 4)]
      t = [call(ctx, together, 3), call(ctx, together, 4)]

      refute hd(a).result.text =~ "same call refused"
      assert List.last(a).result.text =~ "same call refused in round 2"
      refute hd(t).result.text =~ "same call refused"
      assert List.last(t).result.text =~ "same call refused in round 2"
      assert Enum.map(a, & &1.round) == [2, 3]
      assert Enum.map(t, & &1.round) == [2, 2]
    end

    test "example 8 a stream that names its host: the record and its view say SomeHost; one that names none, not recorded",
         ctx do
      list = ~s({"action":"list"})

      {named, {:ok, _}, _} =
        turn!(ctx, [
          {:calls, [%{name: "bookmark", arguments: list, host: "SomeHost"}]},
          {:ok, "done"}
        ])

      {unnamed, {:ok, _}, _} =
        turn!(ctx, [{:calls, [%{name: "bookmark", arguments: list}]}, {:ok, "done"}])

      c = call(ctx, named, 1)
      assert c.head.host == "SomeHost"

      assert ToolCallView.text(Map.put(c, :of, 1)) =~
               "model fake/model · host SomeHost"

      row =
        Oneiroi.Scope.resident(ctx.id, fn ->
          Oneiroi.Repo.one(
            from(r in ToolCallRow,
              where: r.resident_id == ^ctx.id and r.turn_ref == ^named,
              select: r.record
            )
          )
        end)

      assert row["host"] == "SomeHost"

      none = call(ctx, unnamed, 1)
      assert none.head.host == nil
      assert ToolCallView.text(Map.put(none, :of, 1)) =~ "host not recorded"
    end
  end

  describe "the count in her read (item 3)" do
    test "her text view says 0 when zero was counted, and not recorded when no count was kept",
         ctx do
      list = ~s({"action":"list"})

      {counted, {:ok, _}, _} =
        turn!(ctx, [{:calls, [%{name: "bookmark", arguments: list}]}, {:ok, "done"}])

      assert ToolCallView.text(call(ctx, counted, 1)) =~
               "(0 stream events could not be decoded):"

      {one, {:ok, _}, _} =
        turn!(ctx, [
          {:calls, [%{name: "bookmark", arguments: list, undecodable: 1}]},
          {:ok, "done"}
        ])

      assert ToolCallView.text(call(ctx, one, 1)) =~
               "(1 stream event could not be decoded):"

      ref = Kumbukumbu.turn_ref()

      :ok =
        CallRecords.record(
          %{
            mode: :chat,
            resident_id: ctx.id,
            session_key: ctx.key,
            turn_ref: ref,
            model: "fake/model",
            resident: Actor.new(:resident, ctx.id, "fake/model"),
            surface: %{},
            calls: [
              %{
                round: 0,
                tool: "bookmark",
                call_id: "c",
                digest: nil,
                emitted: %{pieces: [list], undecodable: nil},
                received: list,
                result: "Listed.",
                shown_back: nil,
                reached: true
              }
            ]
          },
          "captured"
        )

      text = ToolCallView.text(call(ctx, ref, 1))
      assert text =~ "(stream events that could not be decoded: not recorded):"
      assert text =~ "host not recorded"
    end
  end

  describe "delivery (item 5)" do
    @bad ~s({"action":"read","changes":"C1","hours":1})

    test "the next request holds the refusal word for word, and an unchanged second call is refused as a repeat of that round",
         ctx do
      bad = %{name: "household", arguments: @bad}

      {ref, {:ok, _}, requests} =
        turn!(ctx, [{:calls, [bad]}, {:calls, [bad]}, {:ok, "done"}],
          surface_additions: ["household"]
        )

      assert length(requests) == 3
      first = call(ctx, ref, 1)
      assert [%{content: sent}] = tool_messages(Enum.at(requests, 1))
      # Word for word: what the record says she was returned.
      assert sent == first.result.text
      assert String.starts_with?(sent, @not_run)

      second = call(ctx, ref, 2)
      assert second.result.text =~ "same call refused in round 0"
      assert List.last(tool_messages(Enum.at(requests, 2))).content == second.result.text
    end

    test "her safe word in a call ends the turn: no next request", ctx do
      calls = [
        %{name: "household", arguments: @bad},
        %{name: "bookmark", arguments: ~s({"action":"add","line":"OUROBOROS"})}
      ]

      {_ref, _result, requests} =
        turn!(ctx, [{:calls, calls}, {:ok, "never asked"}], surface_additions: ["household"])

      assert length(requests) == 1
    end

    test "a stop ends the turn: no next request", ctx do
      stop = fn _request ->
        send(self(), {:brain_stop, :witness})
        {:calls, [%{name: "household", arguments: @bad}]}
      end

      {_ref, _result, requests} =
        turn!(ctx, [stop, {:ok, "never asked"}], surface_additions: ["household"])

      assert length(requests) == 1
    end

    test "a provider failure ends the turn: no next request", ctx do
      {_ref, {:error, _}, requests} =
        turn!(
          ctx,
          [
            {:calls, [%{name: "household", arguments: @bad}]},
            {:error, {:transport, :closed}},
            {:ok, "never"}
          ],
          surface_additions: ["household"]
        )

      assert length(requests) == 2
    end

    test "a round of memory feedback alone asks only the repair, and the repair carries the refusal",
         ctx do
      feedback = %{name: "memory", arguments: ~s({"action":"feedback"})}

      {ref, {:ok, _}, requests} =
        turn!(ctx, [{:calls, [feedback], "My answer."}, {:ok, "after"}, {:ok, "never"}])

      assert length(requests) == 2
      repair = List.last(requests)
      assert Enum.map(repair.tools, & &1.function.name) == ["memory"]
      refusal = call(ctx, ref, 1).result.text
      assert refusal =~ "at least one of used and no_memory"
      assert [%{content: ^refusal}] = tool_messages(repair)
    end

    test "rounds spent with her words beside the calls: no next request", ctx do
      configure(%{{:brain, :tool_rounds} => 1})
      bad = %{name: "household", arguments: @bad}

      {_ref, {:ok, _}, requests} =
        turn!(ctx, [{:calls, [bad]}, {:calls, [bad], "My words."}, {:ok, "never"}],
          surface_additions: ["household"]
        )

      assert length(requests) == 2
    end
  end
end
