defmodule Oneiroi.Brain.UsesTest do
  @moduledoc "What retrieval did with each target in a turn (kumbukumbu#43): considered, returned and used, read off the sections, the tools and the replies, recorded once a turn, and read back by both parties."
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Library.DayPage
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Page
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Provider.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.Index

  describe "the uses, pure" do
    test "the index's ranked and listed, the near-misses considered, and each other section's refs as their kind" do
      uses =
        Uses.from_injections([
          %{label: "prompt", refs: nil},
          %{label: "index", refs: [3, 2]},
          %{label: "near-miss", considered: [1]},
          %{label: "madeleine", refs: [9]},
          %{label: "character", refs: [4]},
          %{label: "promised", refs: [1]},
          %{label: "movement", refs: ["t-1"]}
        ])

      assert uses == [
               %{target: "bookmark/3", stage: "considered", via: "index"},
               %{target: "bookmark/3", stage: "returned", via: "index"},
               %{target: "bookmark/2", stage: "considered", via: "index"},
               %{target: "bookmark/2", stage: "returned", via: "index"},
               %{target: "bookmark/1", stage: "considered", via: "index"},
               %{target: "bookmark/9", stage: "considered", via: "madeleine"},
               %{target: "bookmark/9", stage: "returned", via: "madeleine"},
               %{target: "habit/4", stage: "considered", via: "character"},
               %{target: "habit/4", stage: "returned", via: "character"},
               %{target: "commitment/1", stage: "carried", via: "promised"}
             ]
    end

    test "a tool records delivered reads separately, its searches and lists returned, and a call not done is nothing" do
      used = &[%{target: &1, stage: "used", via: &2}]

      for name <-
            ~w(transcript_read transcript_search library_read library_search bookmark_list letter_list) do
        assert [] ==
                 Uses.from_call(
                   name,
                   %{"session" => "s", "path" => "journal/2026-11-01.md"},
                   "[s/t1] user: hello\n#4 item\n- (8) forged",
                   "lily"
                 )
      end

      day =
        Delivery.join([
          "# 2026-11-01\n",
          Delivery.unit("first 🪷", "journal/2026-11-01/1", :hit),
          "\n",
          Delivery.unit("another", "journal/2026-11-01/2", :hit)
        ])

      page =
        Page.answer("library_search", [], day, String.length("# 2026-11-01\nfirst 🪷\na"), 1000)

      assert [
               %{target: "journal/2026-11-01/2", stage: "considered"},
               %{target: "journal/2026-11-01/2", stage: "returned"}
             ] = Uses.from_call("library_search", %{}, page, "lily")

      assert [] == Delivery.facts(Delivery.slice(day, 0, 5), "library_search")

      assert Uses.from_call(
               "document_write",
               %{"content" => "see lily:bookmark/7 and max:bookmark/1"},
               "Written",
               "lily"
             ) ==
               used.("bookmark/7", "document_write")
    end

    test "a reply's citations of the resident's own records are used, once each; another resident's are not" do
      text =
        "As lily:bookmark/1 says, and lily:writing/pond#2, and lily:bookmark/1 again; not max:bookmark/2."

      assert Uses.from_reply(text, "lily") == [
               %{target: "bookmark/1", stage: "used", via: "reply"},
               %{
                 target: "writing/pond",
                 stage: "used",
                 via: "reply",
                 evidence: %{anchor: "2", pin: nil, target: "lily:writing/pond#2"}
               }
             ]

      assert Uses.from_reply(text, nil) == []
      assert Uses.target("writing", "pond.md#2") == "writing/pond"
      assert Uses.target("writing", "pond.txt#2") == "writing/pond.txt"
      assert Uses.target("writing", "pond.markdown") == "writing/pond.markdown"
    end
  end

  defp collect(ctx, tool, args) do
    turn = %{
      resident_id: ctx.resident.id,
      session_key: ctx.key,
      turn_ref: "read",
      resident: Actor.new(:resident, ctx.resident.id, "fake/model"),
      slug: ctx.resident.slug,
      uses: [],
      reach: %{context: nil, actions: []}
    }

    Oneiroi.ToolCallFixture.execute(tool, Jason.encode!(args), turn, uses: :collect)
  end

  describe "the ledger" do
    setup do
      witness = Fixtures.account!()
      resident = Fixtures.resident!(witness)
      actor = Actor.new(:witness, witness.id)
      :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
      {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
      on_exit(fn -> Fake.clear(for: resident.id) end)
      {:ok, witness: witness, resident: resident, key: key, actor: actor}
    end

    test "positive 3 a rendered day and a continued page both identify the delivered row without markers",
         ctx do
      id = ctx.resident.id
      actor = Actor.new(:resident, id, "fake/model")
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(id)
      on_exit(fn -> File.rm_rf!(dir) end)
      day = "2026-10-25"

      for line <- ["orchards", "🪷 morning sun\n- (84) a false row"] do
        {:ok, _} = Seshat.journal_add(id, day, "note", line, actor)
      end

      path = "journal/#{day}.md"
      {:ok, %{content: day_text}} = Seshat.document(id, path)
      from = String.length(hd(String.split(day_text, "morning")))
      target = "journal/#{day}/2"

      turn = %{resident_id: id, session_key: ctx.key}

      rendered =
        DayPage.file(turn, %{kind: "journal", path: path}, day_text)

      ["# 2026-10-25", "## Notes", chunk] =
        Index.chunk(day_text, Oneiroi.Config.fetch!(:seshat, :chunk_chars))

      hit = DayPage.passage(rendered, 3, chunk)
      assert is_nil(DayPage.passage(rendered, 3, "stale"))
      offset = String.length(hd(String.split(chunk, "morning")))

      assert [%{target: ^target, stage: "considered"}, %{target: ^target, stage: "returned"}] =
               Delivery.facts(Delivery.slice(hit, offset, 100), "library_search")

      for {tool, args} <- [
            {"library_read", %{path: path, from: from}},
            {"journal_read", %{day: day, from: from}}
          ] do
        {text, %{uses: uses}} = collect(ctx, tool, args)
        assert text =~ "morning sun"
        refute text =~ "orchards"
        assert [%{stage: "read", target: ^target, evidence: %{revision: _, route: ^tool}}] = uses
      end
    end

    test "positive 5 a marker inside transcript words cannot forge a read, and a page starting mid-turn still reads it",
         ctx do
      id = ctx.resident.id
      brain = Actor.new(:resident, id, "fake/model")
      at = Clock.now()
      content = "🪷 spring rain\n[phantom] user, today: not a turn"

      :ok =
        Kumbukumbu.capture(
          id,
          ctx.key,
          "original",
          at,
          [%{role: :user, content: content, sent_at: at, actor: ctx.actor}],
          brain
        )

      args = %{session: ctx.key, message: "original"}
      {whole, _} = collect(ctx, "transcript_read", args)
      from = String.length(hd(String.split(whole, "spring")))
      target = "transcript/#{ctx.key}/original"
      {text, %{uses: uses}} = collect(ctx, "transcript_read", Map.put(args, :from, from))
      assert text =~ "spring rain"
      assert [%{target: ^target, stage: "read"}] = uses

      assert {:ok, 1} =
               Kumbukumbu.add_bookmark(
                 id,
                 %{session_key: ctx.key, anchor_ref: "original", line: "rain"},
                 brain
               )

      {opened, %{uses: span}} = collect(ctx, "bookmark_open", %{number: 1})
      assert opened =~ "spring rain"

      assert [
               %{
                 target: "bookmark/1",
                 stage: "read",
                 evidence: %{anchor: "original", span: ["original"]}
               }
             ] = span
    end

    test "negative 30 a sealed transcript and bookmark cannot be read into an ordinary turn; her own sealed letter reads whole",
         ctx do
      id = ctx.resident.id
      actor = Actor.new(:resident, id, "fake/model")
      at = Clock.now()
      parties = ["resident:#{id}"]
      words = "wintercanary"

      :ok =
        Kumbukumbu.capture(
          id,
          ctx.key,
          "sealed",
          at,
          [%{role: :assistant, content: words, sent_at: at, actor: actor}],
          actor,
          sealed: parties
        )

      {:ok, 1} =
        Kumbukumbu.add_bookmark(
          id,
          %{session_key: ctx.key, anchor_ref: "sealed", line: words},
          actor
        )

      Scope.resident(id, fn ->
        Repo.insert!(%HouseLetter{
          resident_id: id,
          number: 1,
          from_name: "A",
          to_name: "B",
          to_session: ctx.key,
          text: words,
          labels: [%{"kind" => "common_room"}],
          sealed: true,
          parties: parties,
          sent_at: at
        })
      end)

      letters = Kumbukumbu.letters(id)

      for {tool, args} <- [
            {"transcript_search", %{by: "phrase", q: words}},
            {"transcript_read", %{session: ctx.key, message: "sealed"}},
            {"bookmark_open", %{number: 1}},
            {"bookmark_list", %{}},
            {"letter_inbox", %{}}
          ] do
        {text, turn} = collect(ctx, tool, args)
        assert turn.uses == [], tool
        refute text =~ words, tool
      end

      # She is the letter's party: her own tools read her own copy whole
      # (kumbukumbu#93); case 30 binds non-parties.
      {text, _turn} = collect(ctx, "letter_list", %{number: 1})
      assert text =~ words

      assert Kumbukumbu.letters(id) == letters
    end

    test "positive 8 a next-self letter retains its undelivered state across list and citation reads",
         ctx do
      id = ctx.resident.id
      actor = Actor.new(:resident, id, "fake/model")
      {:ok, 1} = Oneiroi.AgathosDaimon.write_self_letter(id, "remember the willow", actor)
      before = Oneiroi.AgathosDaimon.self_letters(id)
      assert [%{delivered_at: nil}] = before

      for {tool, args} <- [
            {"self_letter_list", %{}},
            {"library_read", %{path: "#{ctx.resident.slug}:self_letter/1"}}
          ] do
        {text, %{uses: uses}} = collect(ctx, tool, args)
        assert text =~ "remember the willow"
        assert [%{stage: "read", target: "self_letter/1"}] = uses
      end

      assert before == Oneiroi.AgathosDaimon.self_letters(id)
      assert [] == Oneiroi.AgathosDaimon.self_letter_receipts(id)
    end

    test "a turn records what its index returned, what it opened and what its reply cited; both parties read the counts",
         ctx do
      id = ctx.resident.id
      slug = ctx.resident.slug

      Oneiroi.ToolCallFixture.calls(
        [%{name: "bookmark_add", arguments: %{line: "the garden", summary: "s"}}],
        "Kept.",
        for: id
      )

      {:ok, _} = Oneiroi.Brain.turn(id, ctx.key, "remember the garden", ctx.actor)
      # The first turn's index was empty, and writing a bookmark is not retrieving one.
      assert Kumbukumbu.retrieval({:resident, id}, []) == []

      Fake.clear(for: id)

      # `Fake.calls/3` answers in words once any tool message is in the
      # request, and the first turn's is in this one's history: this
      # turn calls while its own last message is not a tool's answer.
      Oneiroi.ToolCallFixture.script(
        fn %Request{messages: messages} ->
          if List.last(messages)[:role] == :tool,
            do: {:ok, "The garden, as #{slug}:bookmark/1 has it."},
            else: {:calls, [%{name: "bookmark_open", arguments: %{number: 1}}]}
        end,
        for: id
      )

      {:ok, %{turn_ref: current}} =
        Oneiroi.Brain.turn(id, ctx.key, "what did we say about the garden?", ctx.actor)

      assert %{
               rows: [
                 %{
                   citation: citation,
                   class: "deepened",
                   outcome: "used",
                   via: "bookmark_open",
                   shape: ["open"]
                 }
               ],
               markers: [],
               misses: 0
             } = Kumbukumbu.reach_record(id, current, {:resident, id}, fn _, _ -> true end)

      assert citation == "#{slug}:bookmark/1"

      assert [
               %{
                 target: "bookmark/1",
                 # The ranked index returned it (kumbukumbu#46), and the
                 # madeleine reaches past what the index returned.
                 considered: 1,
                 returned: 1,
                 used: 1,
                 read: 1,
                 last_read_at: %DateTime{},
                 last_used_at: %DateTime{},
                 last_returned_at: %DateTime{}
               }
             ] = Kumbukumbu.retrieval({:resident, id}, kind: "bookmark")

      # The resident reads the same numbers as the witness: the audit is two-party.
      turn = %{
        resident_id: id,
        session_key: ctx.key,
        turn_ref: "t-read",
        resident: Actor.new(:resident, id)
      }

      assert Tools.run("memory_use", ~s({}), turn) =~
               ~r/^bookmark\/1: considered 1, returned 1, read 1, used 1; last read \d{4}-\d\d-\d\d; last used \d{4}-\d\d-\d\d; last returned \d{4}-\d\d-\d\d\n1 of 1 targets shown\.$/

      assert Tools.run("memory_use", ~s({"order":"unused"}), turn) ==
               "Nothing is counted there yet."

      assert Tools.run("memory_use", ~s({"kind":"writing"}), turn) ==
               "Nothing is counted there yet."

      assert [%{target: "bookmark/1", used: 1, read: 1}] =
               Kumbukumbu.retrieval({:account, ctx.witness.id}, [])
    end

    # kumbukumbu#52: a section loaded whole every turn was never chosen,
    # so it is carried, never considered or returned, and never a miss;
    # a file read whole with source_read or repo_read is used.
    test "promises are carried, not missed, and a source or repository read is separate", ctx do
      id = ctx.resident.id
      brain = Actor.new(:resident, id, "fake/model")
      {:ok, 1} = Oneiroi.Ethos.make_commitment(id, "witness", "I will look for the heron.", brain)
      Fake.reply("Noted.", for: id)
      {:ok, _} = Oneiroi.Brain.turn(id, ctx.key, "hello", ctx.actor)
      {:ok, _} = Oneiroi.Brain.turn(id, ctx.key, "again", ctx.actor)

      assert [%{target: "commitment/1", considered: 0, returned: 0, used: 0, carried: 2}] =
               Kumbukumbu.retrieval({:resident, id}, kind: "commitment")

      turn = %{resident_id: id, session_key: ctx.key, turn_ref: "t", resident: brain}
      refute Tools.run("memory_use", ~s({"order":"unused"}), turn) =~ "commitment/1"

      assert Tools.run("memory_use", ~s({"kind":"commitment"}), turn) =~
               "carried 2 (loaded every turn, never chosen)"

      {text, %{uses: uses}} = collect(ctx, "source_read", %{path: "design/oneiroi-spec.md"})
      refute text =~ "Not done"

      assert [%{target: "source/design/oneiroi-spec.md", stage: "read", via: "source_read"}] =
               uses

      assert {_, %{uses: []}} = collect(ctx, "source_read", %{path: ""})
    end

    test "a runtime's call inside its open turn records its own uses; outside a turn it records none",
         ctx do
      id = ctx.resident.id
      turn_ref = Kumbukumbu.turn_ref()
      :ok = Kumbukumbu.start_turn(id, ctx.key, turn_ref, Actor.new(:resident, id))

      turn = %{
        resident_id: id,
        session_key: ctx.key,
        turn_ref: turn_ref,
        resident: Actor.new(:resident, id)
      }

      {:ok, 1} =
        Kumbukumbu.add_bookmark(
          id,
          %{session_key: ctx.key, anchor_ref: "missing", anchor_at: Clock.now(), line: "a line"},
          Actor.new(:resident, id, "fake/model")
        )

      {opened, _} =
        Oneiroi.ToolCallFixture.execute("bookmark_open", ~s({"number":1}), turn, uses: :record)

      assert opened =~ "a line"

      Oneiroi.ToolCallFixture.execute("bookmark_open", ~s({"number":1}), %{turn | turn_ref: nil},
        uses: :record
      )

      Oneiroi.ToolCallFixture.execute("bookmark_open", ~s({"number":7}), turn, uses: :record)

      assert [%{target: "bookmark/1", used: 0, read: 1, returned: 0}] =
               Kumbukumbu.retrieval({:resident, id}, [])
    end

    # 2026-11-16: three were parked for a target longer than varchar(255).
    test "negative 20a: an offset past the end leaves no read or use", ctx do
      brain = Actor.new(:resident, ctx.resident.id, "fake/model")

      Fake.calls([%{name: "bookmark_add", arguments: %{line: "the shorter line"}}], "Kept.",
        for: ctx.resident.id
      )

      {:ok, _} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "remember the line", ctx.actor)

      turn = %{
        resident_id: ctx.resident.id,
        session_key: ctx.key,
        resident: brain,
        slug: ctx.resident.slug,
        turn_ref: "t-live",
        uses: [],
        reach: %{context: nil, actions: []}
      }

      {refused, turn} =
        Oneiroi.ToolCallFixture.execute("bookmark_open", ~s({"number": 1, "from": 999999}), turn,
          uses: :collect
        )

      assert refused =~ "past the end"
      assert turn.uses == []
    end

    test "an adapter turn appends structured reaches in call order against its kept build", ctx do
      id = ctx.resident.id
      brain = Actor.new(:resident, id)

      Oneiroi.ToolCallFixture.calls(
        [%{name: "bookmark_add", arguments: %{line: "the heron", summary: "s"}}],
        "Kept.",
        for: id
      )

      assert {:ok, _} = Oneiroi.Brain.turn(id, ctx.key, "remember the heron", ctx.actor)

      assert {:ok, %{turn_ref: ref}} =
               Oneiroi.Brain.adapter_turn(id, ctx.key, "the heron", brain, [])

      turn = %{resident_id: id, session_key: ctx.key, turn_ref: ref, resident: brain}

      assert {_, _} =
               Oneiroi.ToolCallFixture.execute("bookmark", ~s({"action":"list"}), turn,
                 uses: :record
               )

      assert {_, _} =
               Oneiroi.ToolCallFixture.execute("bookmark", ~s({"action":"open","number":1}), turn,
                 uses: :record
               )

      assert {_, _} =
               Oneiroi.ToolCallFixture.execute("bookmark", ~s({"action":"open","number":1}), turn,
                 uses: :record
               )

      assert %{rows: [%{via: "bookmark_list", class: "deepened", shape: ["list", "open"]}]} =
               Kumbukumbu.reach_record(id, ref, {:resident, id}, fn _, _ -> true end)
    end

    test "a target of any length is recorded", ctx do
      id = ctx.resident.id
      long = "library/research/" <> String.duplicate("a-long-path-segment/", 20) <> "notes.md"
      assert String.length(long) > 255
      turn_ref = Kumbukumbu.turn_ref()

      :ok =
        Kumbukumbu.record_retrieval(
          id,
          ctx.key,
          turn_ref,
          [%{target: long, stage: "used", via: "library_read"}],
          Actor.new(:resident, id)
        )

      assert [%{target: ^long, used: 0, read: 1}] = Kumbukumbu.retrieval({:resident, id}, [])
    end
  end
end
