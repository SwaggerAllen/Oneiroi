defmodule Oneiroi.Brain.CallRecordTest do
  @moduledoc """
  A tool call kept as emitted, as received and as answered (brain#227,
  kumbukumbu#257; task #250's acceptance examples 3, 4, 7 to 10, 18 and
  19): the platform's stream pieces before the join, with the count of
  events that did not decode; a runner's raw input paired with what the
  MCP endpoint received; a failed turn's calls kept; a record that could
  not be kept never failing her turn.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Provider.OpenRouter.SSE

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", actor)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, actor)
    configure(%{{:brain, :tool_rounds} => 3})

    {:ok,
     id: resident.id,
     key: key,
     actor: actor,
     account: account,
     resident: Actor.new(:resident, resident.id, "fake/model")}
  end

  defp turn!(ctx, script) do
    Process.put(:script, script)

    Fake.script(fn _request ->
      [answer | rest] = Process.get(:script)
      Process.put(:script, rest)
      answer
    end)

    result = Turn.Run.run(ctx.id, ctx.key, Kumbukumbu.turn_ref(), ctx.actor, surface_kind: :chat)
    {ran(ctx), result}
  end

  # The turn that ran, by its call records (a failed turn returns none).
  defp ran(ctx) do
    Oneiroi.Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.one(
        from(c in Oneiroi.Kumbukumbu.ConversationStore.ToolCall,
          where: c.resident_id == ^ctx.id,
          select: c.turn_ref,
          limit: 1
        )
      )
    end)
  end

  defp call(ctx, ref, n) do
    {:ok, call} = Brain.tool_call({:account, ctx.account.id}, ctx.id, ref, n)
    call
  end

  @list ~s({"action":"list"})

  test "example 3 a joining fault shows different, naming the changed keys", ctx do
    # The pieces as streamed join to one text; the joiner gave another.
    pieces = [~s({"action":"list","pinned"), ~s(:true})]

    {ref, {:ok, _}} =
      turn!(ctx, [
        {:calls,
         [%{name: "bookmark", arguments: ~s({"action":"list","pinned":false}), pieces: pieces}]},
        {:ok, "done"}
      ])

    c = call(ctx, ref, 1)
    assert c.emitted.recorded
    assert c.emitted.pieces == pieces
    assert c.emitted.text == Enum.join(pieces)
    assert c.received.text == ~s({"action":"list","pinned":false})
    assert c.comparison.verdict == :different
    assert c.comparison.changed == ["pinned"]
    assert c.comparison.words =~ "changed pinned"
  end

  test "example 4 an undecodable stream event is counted beside the emitted panel", ctx do
    # The stream's own count: one event that does not decode.
    {events, ""} = SSE.feed("data: {\"choices\":[]}\n\ndata: {not json\n\n")
    state = Enum.reduce(events, SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))
    assert SSE.result(state).undecodable == 1

    {ref, {:ok, _}} =
      turn!(ctx, [
        {:calls, [%{name: "bookmark", arguments: @list, undecodable: 1}]},
        {:ok, "done"}
      ])

    assert call(ctx, ref, 1).emitted.undecodable == 1
  end

  test "example 7 unparseable arguments: the emitted text as sent, the refusal, and what she was shown back",
       ctx do
    {ref, {:ok, _}} =
      turn!(ctx, [
        {:calls, [%{name: "bookmark", arguments: ~s({"action":"list",)}]},
        {:ok, "done"}
      ])

    c = call(ctx, ref, 1)
    assert c.emitted.text == ~s({"action":"list",)
    assert c.received.text == ~s({"action":"list",)
    assert c.comparison.verdict == :identical
    assert c.result.text =~ "Not done"
    assert c.shown_back == "{}"
  end

  test "example 18 a failed turn keeps the calls that ran; her transcript is unchanged", ctx do
    {ref, {:error, _}} =
      turn!(ctx, [
        {:calls, [%{name: "bookmark", arguments: @list}]},
        {:calls, [%{name: "bookmark", arguments: ~s({"action":"list","pinned":true})}]},
        {:error, {:transport, :closed}}
      ])

    assert {:ok, %{state: :open, record: :kept, calls: [%{number: 1}, %{number: 2}]}} =
             Brain.tool_calls({:account, ctx.account.id}, ctx.id, ref)

    assert call(ctx, ref, 2).received.text =~ "pinned"

    # Her transcript holds the witness's words alone, as before.
    {:ok, _s, messages} = Conversations.transcript({:resident, ctx.id}, ctx.key)
    refute Enum.any?(messages, &(&1.turn_ref == ref and to_string(&1.role) == "tool"))
  end

  test "example 19 a record that cannot be kept never fails her turn; the view says it is missing",
       ctx do
    ref = Kumbukumbu.turn_ref()

    turn = %{
      mode: :chat,
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: ref,
      model: "fake/model",
      resident: ctx.resident,
      surface: %{},
      # A result that is no text: keeping it raises.
      calls: [
        %{
          round: 0,
          tool: "bookmark",
          call_id: "c",
          digest: nil,
          emitted: %{why: "x"},
          received: @list,
          result: {:bad},
          shown_back: nil,
          reached: true
        }
      ]
    }

    assert :ok = CallRecords.record(turn, "captured")

    assert {:ok, %{record: :missing, calls: []}} =
             Brain.tool_calls({:account, ctx.account.id}, ctx.id, ref)
  end

  describe "a runner turn" do
    # The record says its runtime; any of her conversations holds it.
    setup ctx, do: {:ok, rkey: ctx.key}

    defp runner!(ctx, received, emitted) do
      ref = Kumbukumbu.turn_ref()
      at = Clock.now()

      lines =
        for r <- received,
            do: %{
              role: :tool,
              content: "#{r.tool}(#{r.received}) -> #{r.result}",
              sent_at: at,
              actor: ctx.resident
            }

      :ok = Kumbukumbu.capture(ctx.id, ctx.rkey, ref, at, lines, ctx.resident)

      turn =
        CallRecords.runner(
          %{
            mode: :chat,
            resident_id: ctx.id,
            session_key: ctx.rkey,
            turn_ref: ref,
            model: "claude",
            resident: ctx.resident,
            surface: %{}
          },
          received,
          emitted
        )

      :ok = CallRecords.record(turn, "captured")
      ref
    end

    defp view(ctx, ref, n) do
      {:ok, c} = Brain.tool_call({:resident, ctx.id}, ctx.id, ref, n)
      c
    end

    test "example 8 the new kit: raw input and what was received; a removed turn is named; the schema is the runner's",
         ctx do
      ref =
        runner!(
          ctx,
          [
            %{
              tool: "household",
              tool_use_id: "toolu_1",
              received: ~s({"turn":"t","action":"read"}),
              result: "Read."
            }
          ],
          [
            %{
              "id" => "toolu_1",
              "name" => "mcp__oneiroi__household",
              "input" => ~s({"action":"read","turn":"t"})
            }
          ]
        )

      c = view(ctx, ref, 1)
      assert c.head.runtime == :runner
      assert c.emitted.text == ~s({"action":"read","turn":"t"})
      assert c.received.text == ~s({"turn":"t","action":"read"})
      assert c.comparison.verdict == :same_content
      assert c.matched
      assert c.schema.heading == "Schema given to the runner"
    end

    test "example 9 a call Claude Code rejected itself shows its emitted side and that it never reached the platform",
         ctx do
      ref =
        runner!(
          ctx,
          [%{tool: "bookmark", tool_use_id: "toolu_1", received: @list, result: "Listed."}],
          [
            %{"id" => "toolu_1", "name" => "mcp__oneiroi__bookmark", "input" => @list},
            %{
              "id" => "toolu_2",
              "name" => "mcp__oneiroi__household",
              "input" => ~s({"action":"read"})
            }
          ]
        )

      c = view(ctx, ref, 2)
      assert c.emitted.text == ~s({"action":"read"})
      refute c.reached
      assert c.result.words == "Never reached the platform."
    end

    test "example 10 two same-named calls with no shared id, one arrived: shown not matched",
         ctx do
      ref =
        runner!(
          ctx,
          [%{tool: "bookmark", tool_use_id: nil, received: @list, result: "Listed."}],
          [
            %{"id" => nil, "name" => "mcp__oneiroi__bookmark", "input" => @list},
            %{
              "id" => nil,
              "name" => "mcp__oneiroi__bookmark",
              "input" => ~s({"action":"list","pinned":true})
            }
          ]
        )

      first = view(ctx, ref, 1)
      assert first.matched == false
      refute first.emitted.recorded
      assert first.emitted.why =~ "not matched"
      assert Enum.all?([view(ctx, ref, 2), view(ctx, ref, 3)], &(&1.matched == false))
    end
  end
end
