defmodule Oneiroi.Kumbukumbu.ToolCallViewTest do
  @moduledoc """
  A turn's tool calls opened raw (kumbukumbu#257, #258, brain#227,
  brain#228; task #250's acceptance examples 1, 2, 5, 6, 11 to 17, and
  the view's side of 7 to 10 and 18, which `Oneiroi.Brain.CallRecordTest`
  captures): the server decides what each reader is given.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.ToolCallView
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  import Ecto.Query, only: [from: 2]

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

  defp his(ctx), do: {:account, ctx.account.id}
  defp her(ctx), do: {:resident, ctx.id}

  defp turn!(ctx, script, opts \\ []) do
    Process.put(:script, script)

    Fake.script(fn _request ->
      [answer | rest] = Process.get(:script)
      Process.put(:script, rest)
      answer
    end)

    {:ok, %{turn_ref: ref}} =
      Turn.Run.run(
        ctx.id,
        ctx.key,
        Kumbukumbu.turn_ref(),
        ctx.actor,
        [surface_kind: :chat] ++ opts
      )

    ref
  end

  defp call(reader, ctx, ref, n) do
    {:ok, c} = Brain.tool_call(reader, ctx.id, ref, n)
    c
  end

  defp line!(ctx, key, ref, content, opts \\ []) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "go", sent_at: at, actor: ctx.actor},
          %{role: :tool, content: content, sent_at: at, actor: ctx.resident}
        ],
        ctx.resident,
        opts
      )
  end

  test "example 1 a refused read: both panels identical, both keys found nowhere, the schema of that turn and the whole refusal",
       ctx do
    args = ~s({"action":"read","pathstr":"notes.md","path_type":"file"})
    ref = turn!(ctx, [{:calls, [%{name: "household", arguments: args}]}, {:ok, "done"}])
    c = call(his(ctx), ctx, ref, 1)

    assert c.emitted.text == args
    assert c.received.text == args
    assert c.comparison.verdict == :identical

    assert Enum.map(c.unknown_keys, &{&1.key, &1.verdict}) == [
             {"path_type", :nowhere},
             {"pathstr", :nowhere}
           ]

    assert c.schema.status == :offered
    assert c.schema.tool["function"]["name"] == "household"
    # The family was folded on that turn: its actions' keys were not
    # offered, and the view says so beside the keys.
    assert c.keys_check.status == :folded
    assert c.keys_check.words =~ "folded on this turn"
    assert c.result.text =~ "Not done"
    # The refusal whole, as she was sent it.
    {:ok, _s, messages} = Kumbukumbu.Conversations.transcript(her(ctx), ctx.key)
    line = Enum.find(messages, &(&1.turn_ref == ref and to_string(&1.role) == "tool")).content
    # The whole refusal she was sent: the line's, then the round's note.
    [_, as_kept] = String.split(line, ") -> ", parts: 2)
    assert String.starts_with?(c.result.text, as_kept)
    assert c.result.text =~ "Tool round 1 of 3"
  end

  test "example 2 a borrowed key belongs to another action", ctx do
    # The family opened on that turn, so its actions' schemas were offered.
    ref =
      turn!(
        ctx,
        [
          {:calls, [%{name: "household", arguments: ~s({"action":"skip","hours":1})}]},
          {:ok, "done"}
        ],
        surface_additions: ["household"]
      )

    c = call(his(ctx), ctx, ref, 1)

    assert [%{key: "hours", verdict: :other_action, actions: actions, words: words}] =
             c.unknown_keys

    assert "watch" in actions
    assert words =~ "belongs to another action: "
    assert c.keys_check.status == :checked
  end

  # Lily's 250.7 review, item 4: the keys are checked against the schema
  # as resolved for the call, on a runner turn and an older turn alike.
  defp borrowed_turn!(ctx) do
    turn!(
      ctx,
      [
        {:calls, [%{name: "household", arguments: ~s({"action":"skip","hours":1})}]},
        {:ok, "done"}
      ],
      surface_additions: ["household"]
    )
  end

  defp drop_records!(ctx, ref) do
    Oneiroi.Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.delete_all(
        from(c in Kumbukumbu.ConversationStore.ToolCall,
          where: c.resident_id == ^ctx.id and c.turn_ref == ^ref
        )
      )
    end)
  end

  test "keys on an older turn are checked against its stored tool list", ctx do
    ref = borrowed_turn!(ctx)
    drop_records!(ctx, ref)
    c = call(his(ctx), ctx, ref, 1)

    assert c.schema.status == :offered
    assert c.keys_check.status == :checked
    assert [%{key: "hours", verdict: :other_action}] = c.unknown_keys
    assert ToolCallView.text(c) =~ "- hours: belongs to another action"
  end

  test "keys on a runner turn are checked against its stored tool list", ctx do
    ref = borrowed_turn!(ctx)
    drop_records!(ctx, ref)

    turn =
      CallRecords.runner(
        %{
          mode: :chat,
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: ref,
          model: "claude",
          resident: ctx.resident,
          surface: %{}
        },
        [
          %{
            tool: "household",
            tool_use_id: nil,
            received: ~s({"action":"skip","hours":1}),
            result: "Skipped."
          }
        ],
        nil
      )

    :ok = CallRecords.record(turn, "captured")
    c = call(his(ctx), ctx, ref, 1)

    assert c.head.runtime == :runner
    assert c.schema.status == :offered
    assert c.keys_check.status == :checked
    assert [%{key: "hours", verdict: :other_action}] = c.unknown_keys
  end

  test "keys with no known schema say they could not be checked, never an empty list", ctx do
    line!(ctx, ctx.key, "old-keys", ~s|bookmark({"action":"list","pinnned":true}) -> Listed.|)
    c = call(his(ctx), ctx, "old-keys", 1)

    assert c.schema.status == :unknown
    assert c.unknown_keys == nil
    assert c.keys_check.status == :unchecked
    assert c.keys_check.words =~ "Could not be checked"
    assert ToolCallView.text(c) =~ "Keys this tool's schema does not have: Could not be checked"
  end

  test "example 5 a 60,000-character document write shows whole", ctx do
    content = String.duplicate("a long line of her words. ", 2400)
    assert String.length(content) > 60_000
    args = Jason.encode!(%{action: "write", path: "long.md", content: content})
    ref = turn!(ctx, [{:calls, [%{name: "document", arguments: args}]}, {:ok, "done"}])
    c = call(his(ctx), ctx, ref, 1)
    assert c.emitted.text == args
    assert c.received.text == args
    # Her read pages it rather than cut it (brain#228, brain#135).
    text = ToolCallView.text(c)
    assert String.length(text) > 60_000
  end

  test "example 6 awkward text: shown correctly on a new turn; an old line that cannot be split is shown whole",
       ctx do
    args = ~s|{"action":"list","note":"a) -> b"}|
    ref = turn!(ctx, [{:calls, [%{name: "bookmark", arguments: args}]}, {:ok, "done"}])
    assert call(his(ctx), ctx, ref, 1).received.text == args

    # An old line split with certainty: one cut whose arguments read.
    line!(ctx, ctx.key, "old-1", ~s|bookmark({"q":"x) -> y"}) -> Listed.|)
    old = call(his(ctx), ctx, "old-1", 1)
    assert old.received.text == ~s|{"q":"x) -> y"}|
    assert old.result.text == "Listed."

    # One that cannot be: the line whole, unsplit.
    line!(ctx, ctx.key, "old-2", "bookmark(oops ) -> a) -> b")
    unsplit = call(his(ctx), ctx, "old-2", 1)
    assert unsplit.line == "bookmark(oops ) -> a) -> b"
    refute unsplit.received.recorded
    assert ToolCallView.split("bookmark(oops ) -> a) -> b") == :uncertain
  end

  test "example 7 unparseable arguments, read back: as sent, the refusal, and {} shown back",
       ctx do
    ref = turn!(ctx, [{:calls, [%{name: "bookmark", arguments: "{oops"}]}, {:ok, "done"}])
    c = call(his(ctx), ctx, ref, 1)
    assert c.emitted.text == "{oops"
    assert c.shown_back == "{}"
    assert c.result.text =~ "Not done"
  end

  test "example 11 old kit, old turn: each says its emitted side was not recorded, and why; no empty panel",
       ctx do
    line!(ctx, ctx.key, "old-1", ~s|bookmark({"action":"list"}) -> Listed.|)
    old = call(his(ctx), ctx, "old-1", 1)
    refute old.emitted.recorded
    assert old.emitted.why =~ "from before"

    ref = Kumbukumbu.turn_ref()
    line!(ctx, ctx.key, ref, ~s|bookmark({"action":"list"}) -> Listed.|)

    turn =
      CallRecords.runner(
        %{
          mode: :chat,
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: ref,
          model: "claude",
          resident: ctx.resident,
          surface: %{}
        },
        [
          %{
            tool: "bookmark",
            tool_use_id: nil,
            received: ~s({"action":"list"}),
            result: "Listed."
          }
        ],
        nil
      )

    :ok = CallRecords.record(turn, "captured")
    kit = call(his(ctx), ctx, ref, 1)
    refute kit.emitted.recorded
    assert kit.emitted.why == "emitted: not recorded by this runner version"

    for c <- [old, kit], side <- [c.emitted, c.received] do
      assert side.recorded or is_binary(side.why)
    end

    # One full stop, whether or not the reason ends in one.
    for words <- [old.comparison.words, ToolCallView.compare(%{text: "{}"}, nil, :platform).words] do
      assert String.ends_with?(words, ".")
      refute words =~ ".."
    end
  end

  test "example 12 a sealed turn: no arguments, schema, result or count for him; she reads every call uncut",
       ctx do
    ref =
      turn!(ctx, [
        {:calls, [%{name: "bookmark", arguments: ~s({"action":"list"})}]},
        {:ok, "done"}
      ])

    # Sealed after the fact for the test: her answer to a sealed letter.
    Oneiroi.Scope.resident(ctx.id, fn ->
      Oneiroi.Repo.update_all(
        from(m in Kumbukumbu.ConversationStore.Message,
          where: m.resident_id == ^ctx.id and m.turn_ref == ^ref
        ),
        set: [sealed: true]
      )
    end)

    assert {:ok, %{state: :sealed, message: "This turn is sealed."} = answer} =
             Brain.tool_call(his(ctx), ctx.id, ref, 1)

    assert Map.keys(answer) |> Enum.sort() == [:message, :state]
    assert {:ok, %{state: :sealed} = list} = Brain.tool_calls(his(ctx), ctx.id, ref)
    refute Map.has_key?(list, :calls)
    assert call(her(ctx), ctx, ref, 1).received.text == ~s({"action":"list"})
  end

  test "example 13 a private session: he is told it is private, no contents or count; she reads uncut; shared, he can",
       ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.resident,
        private: true
      )

    line!(ctx, free, "p-1", ~s|bookmark({"action":"list"}) -> Listed.|)

    assert {:ok,
            %{state: :private, message: "This conversation is private: she hasn't shared it."}} =
             Brain.tool_calls(his(ctx), ctx.id, "p-1")

    assert {:ok, %{state: :private} = answer} = Brain.tool_call(his(ctx), ctx.id, "p-1", 1)
    refute Map.has_key?(answer, :of)
    assert call(her(ctx), ctx, "p-1", 1).result.text == "Listed."

    :ok = Kumbukumbu.share_session(ctx.id, free, "read it", ctx.resident)
    assert call(his(ctx), ctx, "p-1", 1).result.text == "Listed."
  end

  test "example 14 anyone else is refused, another witness in the house included; she opens hers unscoped, by her read too",
       ctx do
    line!(ctx, ctx.key, "t-1", ~s|bookmark({"action":"list"}) -> Listed.|)
    other = Fixtures.account!()
    sibling = Fixtures.resident!(ctx.account)

    assert :not_found = Brain.tool_calls({:account, other.id}, ctx.id, "t-1")
    assert :not_found = Brain.tool_call({:account, other.id}, ctx.id, "t-1", 1)
    assert :not_found = Brain.tool_call({:resident, sibling.id}, ctx.id, "t-1", 1)

    # Hers in a domain other than her current conversation's, by her read.
    {:ok, other_key} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.resident)

    :ok = Kumbukumbu.tag_domain(ctx.id, other_key, "d-1", nil, nil, ctx.resident)
    line!(ctx, other_key, "d-1", ~s|bookmark({"action":"list"}) -> Listed there.|)

    read =
      Tools.run(
        "transcript_read",
        Jason.encode!(%{session: other_key, message: "d-1", call: 1}),
        %{
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: "reading",
          resident: ctx.resident,
          started_at: Clock.now()
        }
      )

    assert read =~ "Listed there."
    assert read =~ "call 1 of 1"

    past =
      Tools.run(
        "transcript_read",
        Jason.encode!(%{session: other_key, message: "d-1", call: 4}),
        %{
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: "reading",
          resident: ctx.resident,
          started_at: Clock.now()
        }
      )

    assert past =~ "has 1 tool call; there is no call 4"
  end

  test "example 15 a letter withheld by a domain policy shows her arguments and the refusal as she got it",
       ctx do
    refusal =
      "Not done: withheld by policy (decision d-unreviewed): it draws on recovery, and the policies hold it from resident:x. Nothing was delivered, and the audience learns nothing of it."

    args = ~s({"action":"send","to":"x","body":"hello"})
    line!(ctx, ctx.key, "t-1", "letter(#{args}) -> #{refusal}")
    c = call(his(ctx), ctx, "t-1", 1)
    assert c.received.text == args
    assert c.result.text == refusal
    assert call(her(ctx), ctx, "t-1", 1).result.text == refusal
  end

  test "example 16 a round's last result includes the round-count note she was sent", ctx do
    ref =
      turn!(ctx, [
        {:calls,
         [
           %{id: "a", name: "bookmark", arguments: ~s({"action":"list"})},
           %{id: "b", name: "bookmark", arguments: ~s({"action":"list","pinned":true})}
         ]},
        {:ok, "done"}
      ])

    first = call(his(ctx), ctx, ref, 1)
    last = call(his(ctx), ctx, ref, 2)
    {:ok, _s, messages} = Kumbukumbu.Conversations.transcript(her(ctx), ctx.key)
    [_, line] = for m <- messages, m.turn_ref == ref, to_string(m.role) == "tool", do: m.content

    refute first.result.text =~ "round"

    assert String.length(last.result.text) >
             String.length(line) -
               String.length(~s|bookmark({"action":"list","pinned":true}) -> |)

    assert last.result.text =~ "round"
  end

  test "example 17 two tool lists: each call shows the list its own request carried", ctx do
    configure(%{{:brain, :tool_rounds} => 1})
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        "old",
        at,
        [%{role: :user, content: "old words", sent_at: at, actor: ctx.actor}],
        ctx.resident
      )

    {:ok, _} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: "old", line: "remember this", summary: "a memory"},
        ctx.resident
      )

    list = {:calls, [%{name: "bookmark", arguments: %{action: "list"}}]}
    feedback = {:calls, [%{name: "memory", arguments: %{action: "feedback", used: []}}], "answer"}
    ref = turn!(ctx, [list, list, feedback])

    calls = for n <- 1..3, do: call(his(ctx), ctx, ref, n)
    [a, b, c] = calls
    assert a.schema.digest == b.schema.digest
    refute c.schema.digest == a.schema.digest
    assert c.schema.tool["function"]["name"] == "memory"
    assert length(c.schema.lists) == 2
  end

  test "example 18 the view of a failed turn: the calls that ran open from it", ctx do
    Process.put(:script, [
      {:calls, [%{name: "bookmark", arguments: ~s({"action":"list"})}]},
      {:error, {:transport, :closed}}
    ])

    Fake.script(fn _r ->
      [a | rest] = Process.get(:script)
      Process.put(:script, rest)
      a
    end)

    {:error, _} =
      Turn.Run.run(ctx.id, ctx.key, Kumbukumbu.turn_ref(), ctx.actor, surface_kind: :chat)

    [ref] =
      Oneiroi.Scope.resident(ctx.id, fn ->
        Oneiroi.Repo.all(
          from(c in Kumbukumbu.ConversationStore.ToolCall,
            where: c.resident_id == ^ctx.id,
            select: c.turn_ref
          )
        )
      end)

    assert {:ok, %{record: :kept, calls: [%{tool: "bookmark"}]}} =
             Brain.tool_calls(his(ctx), ctx.id, ref)

    assert call(his(ctx), ctx, ref, 1).head.runtime == :platform
  end
end
