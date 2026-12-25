defmodule Oneiroi.Brain.ToolsTest do
  @moduledoc "The brain's memory tools: a scripted tool call lands a bookmark in the turn, and the next turn's index lists it."
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Nisaba.Provider.Fake

  @once ~s({"line":"keep this","summary":"s"})

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, witness: witness, resident: resident, key: key, actor: actor}
  end

  test "a tool call runs against memory, is captured as a tool message, and the reply stands",
       ctx do
    Oneiroi.ToolCallFixture.calls(
      [
        %{
          name: "bookmark_add",
          arguments: %{
            line: "she asked me to remember",
            summary: "the ask",
            register: "instruction"
          }
        }
      ],
      "I will remember.",
      for: ctx.resident.id
    )

    # Nine: the index and common recall's honest empty result beside it
    # (kumbukumbu#236).
    assert {:ok, %{turn_ref: ref, messages: messages, drew_on: 9}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "remember this", ctx.actor)

    assert [:user, :tool, :assistant] = Enum.map(messages, & &1.role)

    assert Enum.at(messages, 1).content =~ "bookmark(" and
             Enum.at(messages, 1).content =~ "Bookmarked as #1."

    assert List.last(messages).content == "I will remember."

    assert [
             %{
               number: 1,
               anchor_ref: ^ref,
               line: "she asked me to remember",
               last_indexed_at: nil,
               register: "instruction"
             }
           ] =
             Kumbukumbu.bookmarks(ctx.resident.id)

    {:ok, _s, transcript} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert ["user", "tool", "assistant"] = Enum.map(transcript, & &1.role)

    # The next turn's index lists it, the injection carries the verbatim
    # text and the number, and the row records that it was in the index.
    Fake.clear(for: ctx.resident.id)

    assert {:ok, %{turn_ref: ref2}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "remember", ctx.actor)

    assert [
             %{label: "prompt"},
             %{label: "AGENTS.md"},
             %{label: "state"},
             %{label: "budget"},
             %{label: "timeline"},
             %{label: "index", text: text},
             %{label: "near-miss", reason: reason},
             %{label: "transcript"},
             %{label: "tool_surface"}
           ] =
             Kumbukumbu.injections({:account, ctx.witness.id}, ref2)

    assert text =~ "#{ctx.resident.slug}:bookmark/1 — she asked me to remember"
    assert reason in ["Existing semantic evidence", "Semantic evidence unavailable"]
    assert [%{last_indexed_at: %DateTime{}}] = Kumbukumbu.bookmarks(ctx.resident.id)
    assert {:ok, _b, span} = Kumbukumbu.bookmark(ctx.resident.id, 1)

    assert ["remember this", "I will remember."] =
             span |> Enum.reject(&(&1.role == "tool")) |> Enum.map(& &1.content)
  end

  # The fixture's turn 2 used four tools and every turn after it was
  # refused: the stored `tool` rows went back bare, answering no call.
  test "the turn after one that used tools sends each use back as a call and its answer", ctx do
    Oneiroi.ToolCallFixture.calls(
      [
        # One object twice over, as fixture run 41248366617's journal_add
        # arrived; the fake refuses it on the wire, as that provider did.
        %{name: "bookmark_add", arguments: @once <> @once},
        %{name: "figure_list", arguments: "null"}
      ],
      "Kept.",
      for: ctx.resident.id
    )

    assert {:ok, %{messages: first}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "keep this", ctx.actor)

    assert [:user, :tool, :tool, :assistant] = Enum.map(first, & &1.role)
    # The transcript keeps what the model sent; the wire gets one object.
    {:ok, once} = Jason.decode(@once)
    wire = Jason.encode!(Map.put(once, "action", "add"))
    assert Enum.at(first, 1).content =~ wire <> wire

    test = self()

    Oneiroi.ToolCallFixture.script(
      fn %{messages: shown} ->
        send(test, {:shown, shown})
        {:ok, "still here"}
      end,
      for: ctx.resident.id
    )

    assert {:ok, %{messages: [_, %{content: "still here"}]}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "and now?", ctx.actor)

    assert_received {:shown, shown}
    replayed = Enum.drop_while(shown, &(&1.content != "keep this"))

    assert [
             %{role: :user, content: "keep this"},
             %{role: :assistant, tool_calls: [%{id: a, function: %{name: "bookmark"} = f}]},
             %{role: :tool, tool_call_id: a, content: "Bookmarked as #1."},
             %{
               role: :assistant,
               tool_calls: [
                 %{id: b, function: %{name: "judgement", arguments: ~s({"action":"figure_list"})}}
               ]
             },
             %{role: :tool, tool_call_id: b, content: "No figures yet."},
             %{role: :assistant, content: "Kept."},
             %{role: :system, content: "The tool surface kind was not named." <> _},
             %{role: :system, content: "End this turn with one memory (action: " <> _},
             %{role: :user, content: "and now?"}
           ] = replayed

    assert a != b
    assert f.arguments == wire
  end

  test "folded actions remain callable and share refusal detail with help", ctx do
    turn =
      Tools.open_surface(%{
        resident_id: ctx.resident.id,
        resident: Actor.new(:resident, ctx.resident.id),
        surface_kind: :free_time
      })

    judgement = Enum.find(turn.tool_surface.definitions, &(&1.function.name == "judgement"))
    assert judgement.function.parameters.properties == %{action: %{type: "string"}}
    assert turn.tool_surface.notice =~ "judgement"

    assert {"No figures yet.", _turn} =
             Tools.execute("judgement", ~s({"action":"figure_list"}), turn)

    assert {help, _turn} =
             Tools.execute("judgement", ~s({"action":"help","for_action":"position_take"}), turn)

    assert {refusal, _turn} = Tools.execute("judgement", ~s({"action":"position_take"}), turn)
    [detail] = help |> String.split("\n") |> Enum.filter(&String.contains?(&1, " accepts "))
    assert refusal =~ detail
  end

  test "a flat name teaches the canonical call and writes nothing", ctx do
    turn = %{resident_id: ctx.resident.id, resident: Actor.new(:resident, ctx.resident.id)}
    assert {words, ^turn} = Tools.execute("bookmark_add", @once, turn)
    assert words =~ ~s|Not done: use bookmark with action: "add"|
    assert Kumbukumbu.bookmarks(ctx.resident.id) == []
  end

  test "what goes back on the wire is one JSON object, whatever the model sent" do
    assert Tools.wire_arguments(@once) == @once
    assert Tools.wire_arguments(@once <> @once) == @once
    assert Tools.wire_arguments(" " <> @once <> " ") == " " <> @once <> " "

    for none <- ["null", "", "not json", "[1]", @once <> ~s({"other":1})],
        do: assert(Tools.wire_arguments(none) == "{}", inspect(none))
  end

  test "a habit named with seed number 0 graduates nothing and is named", ctx do
    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.resident.id, "fake/model")
    }

    for n <- ["0", "-0", "-3"] do
      args = ~s({"name":"brief #{n}","stance":"keep","words":["brief"],"seed_number":#{n}})
      assert Tools.run("habit_define", args, turn) =~ "Named as habit #"
    end
  end

  test "transcript_search's phrase half pages, with each hit's day (kumbukumbu#67)", ctx do
    at = Clock.now()
    brain = Actor.new(:resident, ctx.resident.id, "fake/model")

    messages =
      for n <- 1..21,
          do: %{role: :assistant, content: "the plover #{n}", sent_at: at, actor: brain}

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "plovers", at, messages, brain)

    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: brain
    }

    first = Tools.run("transcript_search", ~s({"q":"plover","by":"phrase"}), turn)
    assert first =~ "[transcript search · page: 1 · next_page: 2]\n"
    assert first =~ "Page 1:"
    # The next page's call, exact (brain#138).
    assert first =~
             "(Not the end: more matches remain. The next page: transcript with action: \"search\", q: \"plover\", by: \"phrase\", page: 2.)"

    assert first =~ "assistant, #{Date.to_iso8601(DateTime.to_date(at))}"

    second = Tools.run("transcript_search", ~s({"q":"plover","by":"phrase","page":2}), turn)
    assert second =~ "Page 2:"
    assert second =~ "next_page: end"
    refute second =~ "Not the end"
    assert length(String.split(second, "the plover")) == 2
  end

  # brain#139: past the bound on one answer, a turn read whole comes a
  # page at a time, and a page of a conversation holds what fits.
  test "transcript_read pages a long turn by character and fits a page of messages to the bound",
       ctx do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:brain, :tool_result_chars}, 3_000))

    at = Clock.now()
    brain = Actor.new(:resident, ctx.resident.id, "fake/model")
    long = String.duplicate("a long passage of hers. ", 250)

    messages =
      for n <- 1..3,
          do: %{role: :assistant, content: "#{n}: " <> long, sent_at: at, actor: brain}

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "t-long", at, messages, brain)

    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: brain
    }

    args = Jason.encode!(%{session: ctx.key, message: "t-long"})
    {first, _} = Oneiroi.ToolCallFixture.execute("transcript_read", args, turn)
    assert first =~ ~r/^\[transcript read · from: 0 · next_from: (\d+) · total: \d+ characters\]/
    [_, next] = Regex.run(~r/next_from: (\d+)/, first)
    assert String.length(first) <= 3_000

    assert first =~
             "The next page: transcript with action: \"read\", session: #{inspect(ctx.key)}, message: \"t-long\", from: #{next}.)"

    {second, _} =
      Oneiroi.ToolCallFixture.execute(
        "transcript_read",
        Jason.encode!(%{session: ctx.key, message: "t-long", from: String.to_integer(next)}),
        turn
      )

    assert second =~ "[transcript read · from: #{next} · "

    # A page of the conversation: as many messages as fit, the next page
    # starting where it stopped.
    {page, _} =
      Oneiroi.ToolCallFixture.execute("transcript_read", Jason.encode!(%{session: ctx.key}), turn)

    assert page =~ "next_from: 1 · total: 3 messages]"

    assert page =~
             "The next page: transcript with action: \"read\", session: #{inspect(ctx.key)}, from: 1.)"
  end

  test "the tools answer in words, misuse included", ctx do
    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.resident.id, "fake/model")
    }

    assert Tools.run("tag_list", "{}", turn) =~ "empty"
    assert "Done." = Tools.run("tag_propose", ~s({"slug":"haven","note":"why"}), turn)
    assert Tools.run("tag_list", "{}", turn) == "haven (proposed)"

    assert Tools.run(
             "tag_apply",
             ~s({"slug":"haven","target_kind":"conversation","target_id":"#{ctx.key}"}),
             turn
           ) =~ "only an active tag"

    assert Tools.run("bookmark_open", ~s({"number": 7}), turn) =~ "no bookmark has that number"
    assert Tools.run("nope", "{}", turn) == "Not done: there is no tool named nope."
    assert Tools.run("bookmark_add", "not json", turn) =~ "not a JSON object"
    assert Tools.run("transcript_search", ~s({"q":"zzz"}), turn) =~ "Nothing"
    # kumbukumbu#67: the phrase search's paging and range, misuse in words.
    assert Tools.run("transcript_search", ~s({"q":"zzz","page":0}), turn) =~
             "page is a whole number"

    assert Tools.run("transcript_search", ~s({"q":"zzz","sort":"best"}), turn) =~
             "newest or oldest"

    assert Tools.run("transcript_search", ~s({"q":"zzz","from":"May"}), turn) =~ "YYYY-MM-DD"

    assert Tools.run("transcript_search", ~s({"q":"zzz","by":"phrase","page":2}), turn) =~
             "Page 2 is past the last match"

    assert Tools.run(
             "transcript_search",
             ~s({"q":"zzz","by":"phrase","from":"2026-01-01","to":"2026-01-31","sort":"oldest"}),
             turn
           ) =~ "No message holds that phrase"

    assert "Bookmarked as #1." =
             Tools.run("bookmark_add", ~s({"line":"a line","summary":"s"}), turn)

    assert Tools.run("bookmark_open", ~s({"number": 1}), turn) =~ "#1 a line"
    assert Tools.run("bookmark_extend", ~s({"number": 1, "turns_back": 3}), turn) == "Done."
    assert Enum.any?(Tools.Runtime.definitions(), &(&1.function.name == "bookmark"))
  end

  test "bookmark_list pages back through every bookmark in the room, in the index's lines, and says what lies further back",
       ctx do
    id = ctx.resident.id
    brain = Actor.new(:resident, id, "fake/model")
    size = Oneiroi.Config.fetch!(:kumbukumbu, :page_bookmarks)

    turn = %{
      resident_id: id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: brain
    }

    {:ok, ikey} = Kumbukumbu.open_session(id, "free_time", "brain", [ctx.witness.id], ctx.actor)
    Fixtures.declare_domains!(id, ctx.witness.id, ~w(intimate))
    :ok = Kumbukumbu.tag_domain(id, ikey, "t-elsewhere", nil, "intimate", ctx.actor)

    total = size + 3

    for n <- 1..total do
      if n == 2 do
        {:ok, 2} =
          Kumbukumbu.add_bookmark(
            id,
            %{
              session_key: ikey,
              anchor_ref: "t-elsewhere",
              anchor_at: Clock.now(),
              line: "kept to the room"
            },
            brain
          )
      else
        said = Tools.run("bookmark_add", ~s({"line":"moment #{n}","summary":"s"}), turn)
        assert said == "Bookmarked as ##{n}."
      end
    end

    :ok = Kumbukumbu.pin_bookmark(id, 3, ctx.actor)

    # In the definitions and among the reads, so a trial runs it for real.
    assert Enum.any?(Tools.Runtime.definitions(), &(&1.function.name == "bookmark"))
    assert "bookmark_list" in Tools.Runtime.reads()
    assert Tools.Runtime.trial_kind("bookmark_list") == :read

    first = Tools.run("bookmark_list", "{}", turn)
    oldest = total - size + 1
    # One read contract (brain#138): the header, by `before`, since her
    # `from` is a day; the room holds all but the intimate one.
    [header | lines] = String.split(first, "\n")
    assert header == "[bookmark list · next_before: #{oldest} · total: #{total - 1} bookmarks]"
    assert length(lines) == size + 2
    [top | _] = lines
    assert top == Index.line(hd(Kumbukumbu.bookmarks(id)))
    assert top =~ "##{total} "
    # The room's line: the intimate room's bookmark is never listed here.
    refute first =~ "kept to the room"
    last = List.last(lines)

    assert last ==
             "(Not the end: 2 bookmarks remain. The next page: bookmark with action: \"list\", before: #{oldest}.)"

    rest = Tools.run("bookmark_list", ~s({"before": #{oldest}}), turn)
    assert rest =~ "#3 " and rest =~ "#1 "
    refute rest =~ "kept to the room"

    assert rest =~
             "[bookmark list · before: #{oldest} · next_before: end · total: #{total - 1} bookmarks]"

    refute rest =~ "Not the end"

    pinned = Tools.run("bookmark_list", ~s({"pinned": true}), turn)

    assert ["[bookmark list · next_before: end · total: 1 bookmarks]", line] =
             String.split(pinned, "\n")

    assert line =~ "#3 " and line =~ "(pinned)"

    assert Tools.run("bookmark_list", ~s({"text": "MOMENT 1"}), turn) =~ "#1 "

    assert Tools.run("bookmark_list", ~s({"text": "nowhere"}), turn) ==
             "[bookmark list · next_before: end · total: 0 bookmarks]\nNo bookmark matches."

    assert Tools.run("bookmark_list", ~s({"from": "the first of May"}), turn) ==
             "Not done: from is a day written YYYY-MM-DD."

    # From the intimate room it reaches its own and the common room's.
    elsewhere = Tools.run("bookmark_list", ~s({"before": 4}), %{turn | session_key: ikey})
    assert elsewhere =~ "kept to the room"
    # And across domains when she means to cross (P23-R1 §2).
    assert Tools.run("bookmark_list", ~s({"before": 4, "across_domains": true}), turn) =~
             "kept to the room"
  end

  # Fixture runs of 10-31: `commitment_list(null)` refused, then the
  # model told its witness it held no commitments; `bookmark_add` with
  # one object twice over refused, and no bookmark made.
  test "a tool taking nothing takes null or nothing, and one object repeated is that object",
       ctx do
    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.resident.id, "fake/model")
    }

    for blank <- ["null", "", " null "], do: assert(Tools.run("tag_list", blank, turn) =~ "empty")

    once = ~s({"line":"twice over","summary":"s"})
    assert "Bookmarked as #1." = Tools.run("bookmark_add", once <> once, turn)

    assert Tools.run("bookmark_add", once <> ~s({"line":"other","summary":"s"}), turn) ==
             "Not done: the arguments were not a JSON object."

    assert Tools.run("bookmark_add", "[1]", turn) =~ "Not done: "
  end

  test "a refusal reads as two sentences, marked not done", ctx do
    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.resident.id, "fake/model")
    }

    said = Tools.run("bookmark_open", ~s({"number": 7}), turn)
    assert String.starts_with?(said, "Not done: ")
    assert said =~ ~r/\. [A-Z]/
  end

  test "a session that outgrows its window is compacted at the next turn: flush, summary, record",
       ctx do
    at = Clock.now()
    resident_actor = Actor.new(:resident, ctx.resident.id, "fake/model")

    messages =
      for n <- 1..8 do
        role = if rem(n, 2) == 1, do: :user, else: :assistant
        %{role: role, content: "line #{n}", sent_at: at, actor: resident_actor}
      end

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "big", at, messages, resident_actor)

    test = self()

    Oneiroi.ToolCallFixture.script(
      fn %{messages: msgs} ->
        system = fn prefix ->
          Enum.any?(msgs, &(&1.role == :system and String.starts_with?(&1.content, prefix)))
        end

        cond do
          Enum.any?(msgs, &(&1.role == :tool)) ->
            {:ok, "Kept one."}

          system.("This conversation is about to be compacted") ->
            {:calls,
             [
               %{
                 name: "bookmark_add",
                 arguments: %{line: "worth keeping", summary: "from the flush"}
               }
             ]}

          system.("You are the compaction machinery") ->
            prompt = Enum.find(msgs, &(&1.role == :system))
            send(test, {:compaction, prompt.content})
            {:ok, "SUMMARY: eight lines were said."}

          true ->
            {:ok, "after the compaction"}
        end
      end,
      for: ctx.resident.id
    )

    assert {:ok, %{turn_ref: ref, messages: [_, %{content: "after the compaction"}]}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "ninth", ctx.actor)

    # The summary keeps movement, not only state (P34): the prompt asks for it.
    assert_received {:compaction, prompt}
    assert prompt =~ "where it can resume"
    assert prompt =~ "dormant, not abandoned"

    assert {:ok, %{summary: "SUMMARY: eight lines were said.", compacted_through: through}, 2} =
             Kumbukumbu.uncompacted(ctx.resident.id, ctx.key)

    assert through > 0
    assert [%{line: "worth keeping", anchor_ref: ^ref}] = Kumbukumbu.bookmarks(ctx.resident.id)

    injections = Kumbukumbu.injections({:resident, ctx.resident.id}, ref)
    labels = Enum.map(injections, & &1.label)

    # The flush creates the sole bookmark. It misses "ninth" by rank,
    # but exploration draws it once, so it is no longer a near-miss (#231).
    assert [%{text: drawn}] = Enum.filter(injections, &(&1.label == "exploration"))
    assert drawn =~ "worth keeping"

    assert [
             "prompt",
             "AGENTS.md",
             "state",
             "budget",
             "timeline",
             "index",
             "exploration",
             "summary",
             "near-miss",
             "transcript",
             "tool_surface"
           ] = labels

    # The history and the whole transcript are both intact: compaction deletes nothing.
    {:ok, _s, transcript} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.key)
    assert length(transcript) == 10

    assert ["user", "assistant"] =
             ctx.resident.id |> Kumbukumbu.recent(ctx.key, 40) |> Enum.map(& &1.role)

    # The summary reaches the next turn as machine-state, marked as the
    # machinery's in the context itself (spec §5, P1 and P24).
    test = self()

    Oneiroi.ToolCallFixture.script(
      fn %{messages: shown} ->
        send(test, {:shown, shown})
        {:ok, "read it"}
      end,
      for: ctx.resident.id
    )

    assert {:ok, _} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "tenth", ctx.actor)
    assert_received {:shown, shown}

    assert [%{content: summary}] =
             Enum.filter(shown, &(&1.role == :system and &1.content =~ "SUMMARY: eight lines"))

    assert String.starts_with?(summary, "# Compaction summary: machine-state")
  end

  test "a session with a tool's use in it compacts: the flush sees the call and its answer, the summary sees words",
       ctx do
    at = Clock.now()
    resident_actor = Actor.new(:resident, ctx.resident.id, "fake/model")

    messages =
      for n <- 1..8 do
        case rem(n, 3) do
          1 ->
            %{role: :user, content: "line #{n}", sent_at: at, actor: resident_actor}

          2 ->
            %{role: :tool, content: "tag_list({}) -> #{n}", sent_at: at, actor: resident_actor}

          0 ->
            %{role: :assistant, content: "line #{n}", sent_at: at, actor: resident_actor}
        end
      end

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "big", at, messages, resident_actor)
    test = self()

    Oneiroi.ToolCallFixture.script(
      fn %{messages: msgs} ->
        system = fn prefix ->
          Enum.any?(msgs, &(&1.role == :system and String.starts_with?(&1.content, prefix)))
        end

        cond do
          system.("You are the compaction machinery") ->
            send(test, {:summarised, msgs})
            {:ok, "SUMMARY: tools were used."}

          system.("This conversation is about to be compacted") ->
            send(test, {:flushed, msgs})
            {:ok, "nothing to keep"}

          true ->
            {:ok, "after the compaction"}
        end
      end,
      for: ctx.resident.id
    )

    assert {:ok, %{messages: [_, %{content: "after the compaction"}]}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "ninth", ctx.actor)

    assert {:ok, %{summary: "SUMMARY: tools were used."}, _} =
             Kumbukumbu.uncompacted(ctx.resident.id, ctx.key)

    assert_received {:flushed, flushed}
    assert [%{tool_call_id: id, content: "2"} | _] = Enum.filter(flushed, &(&1.role == :tool))
    assert Enum.any?(flushed, &match?(%{tool_calls: [%{id: ^id}]}, &1))

    assert_received {:summarised, summarised}
    refute Enum.any?(summarised, &(&1.role == :tool or Map.has_key?(&1, :tool_calls)))

    assert Enum.any?(
             summarised,
             &(&1.role == :assistant and &1.content == "tag_list({}) -> 2")
           )
  end

  test "a flush that fails leaves the session uncompacted and the turn goes on", ctx do
    at = Clock.now()
    resident_actor = Actor.new(:resident, ctx.resident.id, "fake/model")

    messages =
      for n <- 1..8, do: %{role: :user, content: "line #{n}", sent_at: at, actor: resident_actor}

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "big", at, messages, resident_actor)

    Oneiroi.ToolCallFixture.script(
      fn %{messages: msgs} ->
        if Enum.any?(
             msgs,
             &(&1.role == :system and String.starts_with?(&1.content, "This conversation"))
           ),
           do: {:error, {:transport, :scripted}},
           else: {:ok, "still here"}
      end,
      for: ctx.resident.id
    )

    assert {:ok, %{messages: [_, %{content: "still here"}]}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "ninth", ctx.actor)

    assert {:ok, %{summary: nil, compacted_through: 0}, 10} =
             Kumbukumbu.uncompacted(ctx.resident.id, ctx.key)
  end
end
