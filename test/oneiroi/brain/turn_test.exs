defmodule Oneiroi.Brain.TurnTest do
  @moduledoc "A turn through the brain on the fake provider: captured, recorded, streamed; the three endings."
  # Sync: timed out under concurrent load (sixty turns a test).
  use Oneiroi.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", Actor.new(:witness, witness.id))
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, Actor.new(:witness, witness.id))
    Fake.clear()
    :ok = PubSub.subscribe(:brain, :session)
    {:ok, witness: witness, resident: resident, key: key, actor: Actor.new(:witness, witness.id)}
  end

  test "the capacity alarm flags the turn when the always-loaded prefix nears the window", ctx do
    id = ctx.resident.id
    big = String.duplicate("I am Lily and the garden is mine. ", 1_700)
    assert byte_size(big) < 64_000
    :ok = AgathosDaimon.write_file(id, "SOUL.md", big, %{origin: "authored"}, ctx.actor)
    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, ctx.key, "hello", ctx.actor)

    assert [%{label: "capacity", tokens: tokens, reason: reason}] =
             {:account, ctx.witness.id}
             |> Kumbukumbu.injections(ref)
             |> Enum.filter(&(&1.label == "capacity"))

    assert tokens > 14_400
    assert reason =~ "of a 16000-token window"
    assert reason =~ "90% alarm"
  end

  test "the near-miss record: the bookmarks the index ranked and did not inject, with their reasons, and never counted as indexed",
       ctx do
    id = ctx.resident.id
    resident = Actor.new(:resident, id, "fake/model")
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        ctx.key,
        "anchor",
        at,
        [%{role: :user, content: "a moment", sent_at: at, actor: ctx.actor}],
        resident
      )

    for n <- 1..60 do
      attrs = %{
        session_key: ctx.key,
        anchor_ref: "anchor",
        line: "bookmark number #{n} " <> String.duplicate("word ", 16),
        summary: "the #{n}th"
      }

      {:ok, ^n} = Kumbukumbu.add_bookmark(id, attrs, resident)
    end

    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, ctx.key, "bookmark number", ctx.actor)
    rows = Kumbukumbu.injections({:account, ctx.witness.id}, ref)
    [index] = Enum.filter(rows, &(&1.label == "index"))
    misses = Enum.filter(rows, &(&1.label == "near-miss" and &1.text != ""))
    assert misses != []
    # The bookmarks the ranked index scored, the nearest it considers,
    # never every bookmark she has (kumbukumbu#242).
    assert index.reason =~ "40 considered"
    assert Enum.all?(misses, &(&1.tokens == 0 and &1.reason =~ "Common recall:"))
    assert Enum.all?(misses, &(&1.text =~ "bookmark/"))

    # A near-miss is not in the index text and its row was never marked as indexed.
    [miss | _] = misses
    [number] = Regex.run(~r|bookmark/(\d+)|, miss.text, capture: :all_but_first)
    refute index.text =~ miss.text <> " —"

    assert {:ok, %{last_indexed_at: nil}, _span} =
             Kumbukumbu.bookmark(id, String.to_integer(number))
  end

  test "the ranked index brings the bookmark the words sit near first, and the madeleine never repeats what the index returned",
       ctx do
    id = ctx.resident.id
    resident = Actor.new(:resident, id, "fake/model")
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        ctx.key,
        "anchor",
        at,
        [%{role: :user, content: "a moment", sent_at: at, actor: ctx.actor}],
        resident
      )

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        id,
        %{
          session_key: ctx.key,
          anchor_ref: "anchor",
          line:
            "the greenhouse thermometer broke " <> String.duplicate("greenhouse thermometer ", 3),
          summary: String.duplicate("greenhouse thermometer ", 8)
        },
        resident
      )

    for n <- 2..60 do
      attrs = %{
        session_key: ctx.key,
        anchor_ref: "anchor",
        line: "bookmark number #{n} " <> String.duplicate("word ", 16),
        summary: "the #{n}th"
      }

      {:ok, ^n} = Kumbukumbu.add_bookmark(id, attrs, resident)
    end

    assert {:ok, %{turn_ref: ref}} =
             Oneiroi.Brain.turn(id, ctx.key, "is the greenhouse thermometer fixed?", ctx.actor)

    rows = Kumbukumbu.injections({:account, ctx.witness.id}, ref)
    [index] = Enum.filter(rows, &(&1.label == "index"))

    # Ranked by nearness (kumbukumbu#46): the greenhouse comes first, and
    # it was the seed the edges are read from.
    assert index.text =~ ~r|\Abookmark [^:]+:bookmark/1 — the greenhouse thermometer broke|
    assert index.reason =~ "Common recall"

    # The madeleine reaches past what the index returned: never #1 now.
    for recall <- Enum.filter(rows, &(&1.label == "madeleine")) do
      refute recall.text =~ "#1 2026-10-26"
    end

    assert {:ok, %{last_indexed_at: %DateTime{}}, _span} = Kumbukumbu.bookmark(id, 1)
  end

  # The duplicate of 2026-11-03 (kumbukumbu#47): a deploy's overlap, or a
  # session process restarted mid-turn, left the new process's memory
  # empty while the first turn still ran, and the client's retry under
  # the same ref ran a second turn. The claim is on the stream.
  test "a retry is a duplicate across a session process's restart while the first turn still runs",
       ctx do
    id = ctx.resident.id
    test_pid = self()

    Fake.script(
      fn request ->
        send(test_pid, :running)

        receive do
          :go -> :ok
        after
          5_000 -> :ok
        end

        {:ok, "Answered " <> List.last(request.messages)[:content] <> "."}
      end,
      for: id
    )

    assert {:ok, %{state: "running"}} =
             Oneiroi.Brain.submit(id, ctx.key, "once", ctx.actor, "ref-once-00001")

    assert_receive :running, 5_000

    # The session's process goes, as an old instance's does at a deploy;
    # its turn runs on.
    [{pid, _}] = Registry.lookup(:brain_registry, {id, ctx.key})
    GenServer.stop(pid)
    # The registry lets go of a stopped process a moment after it stops.
    gone(id, ctx.key, pid)

    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "once", ctx.actor, "ref-once-00001")

    refute_receive :running, 200

    for task <- Task.Supervisor.children(:brain_turns), do: send(task, :go)
    assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-once-00001", _}}, _}, 5_000
  end

  test "a claim is taken once, again only when stale, and never after its capture", ctx do
    id = ctx.resident.id
    actor = ctx.actor
    now = Clock.now()
    fresh = DateTime.add(now, -60, :second)
    stale = DateTime.add(now, 1, :second)

    assert :claimed = Kumbukumbu.claim_turn(id, ctx.key, "ref-claim-0001", fresh, actor)
    assert :duplicate = Kumbukumbu.claim_turn(id, ctx.key, "ref-claim-0001", fresh, actor)
    # Claimed before `stale_before`, never captured: its turn died; take it again.
    assert :claimed = Kumbukumbu.claim_turn(id, ctx.key, "ref-claim-0001", stale, actor)

    :ok =
      Kumbukumbu.capture(
        id,
        ctx.key,
        "ref-claim-0001",
        now,
        [%{role: :user, content: "kept", sent_at: now, actor: actor}],
        Actor.new(:resident, id, "fake/model")
      )

    # Captured, it is never claimed again, however late the retry.
    assert :duplicate = Kumbukumbu.claim_turn(id, ctx.key, "ref-claim-0001", stale, actor)
  end

  test "an injection's reason is fitted to its row's width at the write, cut with a mark" do
    assert Turn.Run.fit("short") == "short"
    long = String.duplicate("r", 300)
    assert byte_size(Turn.Run.fit(long)) == 255 and String.ends_with?(Turn.Run.fit(long), "...")
    assert Turn.Run.fit(String.duplicate("r", 255)) == String.duplicate("r", 255)
  end

  defp events(resident_id, key) do
    receive do
      {:oneiroi, _topic, {^resident_id, ^key, payload}, _trace} ->
        [payload | events(resident_id, key)]
    after
      0 -> []
    end
  end

  test "a turn is answered, captured as user and assistant, recorded, and lands whole", ctx do
    # The index keeps its footer, and the honest empty result beside it
    # says no candidate passed and whether semantic evidence ran
    # (kumbukumbu#236): one section more than before common recall.
    assert {:ok, %{turn_ref: ref, messages: [user, reply], drew_on: 9}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "hello there", ctx.actor)

    assert user.role == :user and user.actor.kind == :witness
    assert reply.role == :assistant and reply.content == "The fake provider heard: hello there"
    assert reply.actor.kind == :resident and reply.actor.model == "fake/model"

    {:ok, _s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert ["user", "assistant"] = Enum.map(messages, & &1.role)

    assert [
             %{label: "prompt"},
             %{label: "AGENTS.md"},
             %{label: "state"},
             %{label: "budget"},
             %{label: "timeline"},
             %{label: "index"},
             %{label: "near-miss", reason: "No suitable candidate." <> _},
             %{label: "transcript", tokens: 0},
             %{label: "tool_surface"}
           ] =
             Kumbukumbu.injections({:account, ctx.witness.id}, ref)

    assert [%{key: "chat", calls: 1}, %{key: "embeddings", calls: 1}] =
             Nisaba.spend(ctx.resident.id, :witness, :purpose, ~U[2026-10-01 00:00:00.000000Z])

    payloads = events(ctx.resident.id, ctx.key)
    assert {:turn_started, ^ref} = hd(payloads)
    # Her reply is not streamed (brain#111): no delta is broadcast.
    refute Enum.any?(payloads, &match?({:delta, ^ref, _}, &1))
    assert [{:turn, ^ref, %{drew_on: 9}}, {:turn_settled, ^ref}] = Enum.take(payloads, -2)

    assert {:ok,
            %{
              reading: "no_call",
              feedback_given: false,
              outputs: [%{"kind" => "reply", "ref" => ^ref}]
            }} =
             Kumbukumbu.turn_learning({:account, ctx.witness.id}, ctx.resident.id, ref)

    assert read_feedback(ctx, ref) =~ "Turn #{ref}: no feedback call."
  end

  test "an empty feedback list is given and writes no used row", ctx do
    id = ctx.resident.id

    Fake.script(
      fn _request ->
        {:calls, [%{name: "memory", arguments: %{action: "feedback", used: []}}], "A reply."}
      end,
      for: id
    )

    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, ctx.key, "Hello", ctx.actor)

    assert {:ok, %{reading: "none", feedback_given: true, used: []}} =
             Kumbukumbu.turn_learning({:resident, id}, id, ref)

    assert read_feedback(ctx, ref) =~ "Turn #{ref}: nothing in front of her was used."
    assert [] == Kumbukumbu.retrieval({:resident, id}, target: "turn/#{ref}")
  end

  defp read_feedback(ctx, ref) do
    turn = %{resident_id: ctx.resident.id, resident: Actor.new(:resident, ctx.resident.id)}
    {text, _} = Tools.execute("memory", Jason.encode!(%{action: "use", turn: ref}), turn)
    text
  end

  test "settled citations filter hidden memory while the turn keeps its feedback", ctx do
    id = ctx.resident.id
    resident = Actor.new(:resident, id, "fake/model")
    at = Clock.now()

    {:ok, private_key} =
      Kumbukumbu.open_session(id, "free_time", "brain", [ctx.witness.id], resident, private: true)

    for {key, ref, number} <- [{ctx.key, "shared-anchor", 1}, {private_key, "private-anchor", 2}] do
      msg = %{role: :assistant, content: ref, sent_at: at, actor: resident}
      :ok = Kumbukumbu.capture(id, key, ref, at, [msg], resident)

      assert {:ok, ^number} =
               Kumbukumbu.add_bookmark(
                 id,
                 %{session_key: key, anchor_ref: ref, line: ref, summary: ref},
                 resident
               )
    end

    :ok = Kumbukumbu.pin_bookmark(id, 1, resident)
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(id)
    public = "#{slug}:bookmark/1"
    private = "#{slug}:bookmark/2"

    Fake.script(
      fn _request ->
        {:calls, [%{name: "memory", arguments: %{action: "feedback", used: [public, private]}}],
         "A reply."}
      end,
      for: id
    )

    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, ctx.key, "Hello", ctx.actor)

    assert [^public] = OneiroiWeb.OutputCitations.for_turn(ctx.actor, id, ref, ctx.key)
    assert [^public, ^private] = OneiroiWeb.OutputCitations.for_turn(resident, id, ref, ctx.key)

    assert {:ok, %{reading: "list", present: present, returned_records: returned, used: used}} =
             Kumbukumbu.turn_learning({:resident, id}, id, ref)

    assert Enum.any?(present, &(&1["section"] == "pins" and public in &1["citations"]))
    refute Enum.any?(returned, &(&1["target"] == "bookmark/1"))

    assert used == [
             %{target: "bookmark/1", source: "list"},
             %{target: "bookmark/2", source: "list"}
           ]
  end

  test "the next turn is shown the transcript so far, and the fake answers the last user message",
       ctx do
    assert {:ok, _} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "first", ctx.actor)

    assert {:ok, %{turn_ref: ref}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "second", ctx.actor)

    # The index and common recall's honest empty result (kumbukumbu#236).
    assert [
             _,
             _,
             _,
             _,
             _,
             _,
             %{label: "near-miss"},
             %{label: "transcript", tokens: tokens},
             %{label: "tool_surface"}
           ] =
             Kumbukumbu.injections({:account, ctx.witness.id}, ref)

    assert tokens > 0
  end

  test "a refusal is an ordinary captured turn in the resident's words", ctx do
    Fake.refuse("I would rather not.", for: ctx.resident.id)

    assert {:ok, %{messages: [_, %{refusal: true, content: "I would rather not."}]}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "do it", ctx.actor)

    {:ok, _s, [_, reply]} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert reply.refusal and reply.role == "assistant"
    assert [] = Kumbukumbu.failures({:account, ctx.witness.id})
  end

  test "a budget stop captures the message and an honest notice both parties read", ctx do
    :ok = Nisaba.set_budget(ctx.resident.id, :chat, 1, :month, ctx.actor)
    assert {:ok, _} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "one", ctx.actor)

    assert {:error,
            %Oneiroi.Brain.Error{
              kind: :brain_budget_stopped,
              site: :brain_turn_budget_stopped,
              details: details
            }} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "two", ctx.actor)

    assert %Nisaba.Error{kind: :nisaba_budget_exceeded} = details[:stop]
    assert %{messages: [_, notice]} = details[:turn]
    assert notice.role == :system and notice.content =~ "budget line for chat is spent"
    {:ok, _s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert ["user", "assistant", "user", "system"] = Enum.map(messages, & &1.role)
  end

  # Brain #45: the witness's words outlive a failed reply. Before, a
  # provider failure kept nothing of the message, and the witness sent it
  # again by hand (2026-11-02: one message, three times).
  test "a provider failure keeps the witness's words, captures no reply, and records a capture failure",
       ctx do
    Fake.fail(:transport, for: ctx.resident.id)

    assert {:error, %Oneiroi.Brain.Error{kind: :brain_turn_failed}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "hello", ctx.actor)

    assert {:ok, _s, [%{role: "user", content: "hello"}]} =
             Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)

    assert [%{reason: "nisaba_provider_failed"}] = Kumbukumbu.failures({:account, ctx.witness.id})
    assert Enum.any?(events(ctx.resident.id, ctx.key), &match?({:failed, _, _}, &1))
  end

  # Brain #54: a submitted turn that died said nothing, so the witness's
  # client showed "thinking" until he gave up (2026-11-04: two messages,
  # minutes, no word). It now keeps the words, records the failure a
  # client reads back, and broadcasts it.
  test "a submitted turn that crashes keeps the words, records the failure and says so", ctx do
    id = ctx.resident.id
    Fake.script(fn _request -> raise "the provider's client fell over" end, for: id)

    assert {:ok, %{state: "running"}} =
             Oneiroi.Brain.submit(id, ctx.key, "hello?", ctx.actor, "ref-crash-0001")

    assert_receive {:oneiroi, _, {^id, _, {:failed, "ref-crash-0001", reason}}, _}, 5_000
    assert reason =~ "fault"

    assert [%{turn_ref: "ref-crash-0001"}] =
             eventually(
               fn -> Kumbukumbu.failures({:account, ctx.witness.id}) end,
               &(length(&1) >= 4)
             )

    assert {:ok, _s, [%{role: "user", content: "hello?"}]} =
             Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
  end

  test "a refused request keeps the provider's status and words on the failure", ctx do
    Fake.script(
      fn _request ->
        {:error, {:schema_invalid, {:status, 400, "tool message answers no call"}}}
      end,
      for: ctx.resident.id
    )

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:error, %Oneiroi.Brain.Error{details: details}} =
                 Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "hello", ctx.actor)

        send(self(), {:details, details})
      end)

    assert_received {:details, details}
    said = "nisaba_request_refused: 400 tool message answers no call"
    assert details[:reason] == said
    # The operator's log line carries the provider's status and words too,
    # never the turn's own words.
    assert log =~ "a turn failed"
    assert log =~ said
    refute log =~ "hello"
    assert [%{reason: ^said}] = Kumbukumbu.failures({:account, ctx.witness.id})
  end

  test "two turns on one session run one at a time on its process", ctx do
    parent = self()

    tasks =
      for text <- ["a", "b"] do
        Task.async(fn ->
          Sandbox.allow(Oneiroi.Repo, parent, self())
          Oneiroi.Brain.turn(ctx.resident.id, ctx.key, text, ctx.actor)
        end)
      end

    assert [{:ok, _}, {:ok, _}] = Task.await_many(tasks, 30_000)
    {:ok, s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert s.turns == 2 and length(messages) == 4
    assert ["user", "assistant", "user", "assistant"] = Enum.map(messages, & &1.role)
  end

  # Brain #45: a message taken under the client's ref is answered at once,
  # runs once whatever the retries, waits its turn behind another, and the
  # turn says what it is doing as it goes.
  test "a submitted message is taken at once, queued behind a running one, never run twice, and says what it is doing",
       ctx do
    id = ctx.resident.id
    test_pid = self()

    # The first reply holds until the test lets it go, so the second
    # message is taken while the first still runs.
    Fake.script(
      fn request ->
        if Enum.any?(request.messages, &(&1[:content] == "first")) and
             not Enum.any?(request.messages, &(&1[:content] == "second")) do
          send(test_pid, :first_running)

          receive do
            :go -> :ok
          after
            5_000 -> :ok
          end
        end

        # Each reply its own words: under the suite's frozen clock two
        # identical replies at one instant would read as one message.
        {:ok, "Answered " <> List.last(request.messages)[:content] <> "."}
      end,
      for: id
    )

    assert {:ok, %{turn_ref: "ref-first-0001", state: "running"}} =
             Oneiroi.Brain.submit(id, ctx.key, "first", ctx.actor, "ref-first-0001")

    assert_receive :first_running, 5_000

    assert {:ok, %{state: "queued", ahead: 1}} =
             Oneiroi.Brain.submit(id, ctx.key, "second", ctx.actor, "ref-second-002")

    # A retry of either, while they run or wait, is the same message.
    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "first", ctx.actor, "ref-first-0001")

    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "second", ctx.actor, "ref-second-002")

    for pid <- Task.Supervisor.children(:brain_turns), do: send(pid, :go)

    assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-first-0001", _}}, _}, 5_000
    assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-second-002", _}}, _}, 5_000

    # The broadcast can run ahead of the read model by a moment.
    assert ["first", "Answered first.", "second", "Answered second."] =
             eventually(
               fn ->
                 {:ok, _s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
                 Enum.map(messages, & &1.content)
               end,
               &(length(&1) >= 4)
             )

    # After the turn, a retry is still the same message: the store knows it.
    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "first", ctx.actor, "ref-first-0001")

    seen = events(id, ctx.key)
    assert {:status, "ref-second-002", "queued", %{ahead: 1}} in seen
    assert Enum.any?(seen, &match?({:status, "ref-second-002", "thinking", _}, &1))
  end

  # Brain #66: the messages that queue while a turn runs arrive together
  # in the next, each its own message, with a turn's rounds for each.
  test "messages queued behind a running turn are answered together, each kept, the rounds scaled",
       ctx do
    id = ctx.resident.id
    test_pid = self()

    Fake.script(
      fn request ->
        contents = Enum.map(request.messages, &(&1[:content] || ""))

        if "first" in contents and "second" not in contents do
          send(test_pid, :first_running)

          receive do
            :go -> :ok
          after
            5_000 -> :ok
          end
        end

        if "third" in contents, do: send(test_pid, {:batched_request, contents})
        {:ok, "Answered " <> List.last(request.messages)[:content] <> "."}
      end,
      for: id
    )

    {:ok, %{state: "running"}} =
      Oneiroi.Brain.submit(id, ctx.key, "first", ctx.actor, "ref-first-0001")

    assert_receive :first_running, 5_000

    {:ok, %{state: "queued"}} =
      Oneiroi.Brain.submit(id, ctx.key, "second", ctx.actor, "ref-second-002")

    {:ok, %{state: "queued"}} =
      Oneiroi.Brain.submit(id, ctx.key, "third", ctx.actor, "ref-third-0003")

    # A retry of the one that joined is still the same message.
    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "third", ctx.actor, "ref-third-0003")

    for pid <- Task.Supervisor.children(:brain_turns), do: send(pid, :go)

    assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-first-0001", _}}, _}, 5_000
    assert_receive {:oneiroi, _, {^id, _, {:turn, "ref-second-002", _}}, _}, 5_000
    assert_receive {:batched_request, contents}, 5_000

    # She is told the count and the rounds, and reads both, in order.
    assert Enum.any?(contents, &(&1 =~ "2 messages from the person who looks after you"))
    assert Enum.any?(contents, &(&1 =~ "You have 16 tool rounds for them, 8 for each"))

    assert Enum.find_index(contents, &(&1 == "second")) <
             Enum.find_index(contents, &(&1 == "third"))

    assert ["first", "Answered first.", "second", "third", "Answered third."] =
             eventually(
               fn ->
                 {:ok, _s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
                 for m <- messages, m.role in ["user", "assistant"], do: m.content
               end,
               &(length(&1) >= 5)
             )

    seen = events(id, ctx.key)
    assert {:status, "ref-third-0003", "batched", %{into: "ref-second-002"}} in seen
    refute Enum.any?(seen, &match?({:turn_started, "ref-third-0003"}, &1))

    assert {:ok, %{state: "duplicate"}} =
             Oneiroi.Brain.submit(id, ctx.key, "third", ctx.actor, "ref-third-0003")
  end

  test "a tool call says its name before it runs", ctx do
    id = ctx.resident.id

    Oneiroi.ToolCallFixture.calls([%{name: "position_list", arguments: %{}}], "Kept.", for: id)

    assert {:ok, %{turn_ref: ref}} =
             Oneiroi.Brain.turn(id, ctx.key, "what do you hold?", ctx.actor)

    assert {:status, ref, "tool", %{name: "judgement"}} in events(id, ctx.key)
  end

  defp gone(id, key, pid, tries \\ 50) do
    case Registry.lookup(:brain_registry, {id, key}) do
      [{^pid, _}] when tries > 0 ->
        Process.sleep(10)
        gone(id, key, pid, tries - 1)

      _gone ->
        :ok
    end
  end
end
