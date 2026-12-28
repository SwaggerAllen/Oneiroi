defmodule Oneiroi.Brain.WholeRecordTest do
  use Oneiroi.DataCase, async: true
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.RecallInventory
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.HuginnMuninn
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.Domains.Ledger
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.RecallHistory
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  @day "2020-02-01"
  @row "journal/2020-02-01/1"
  @scene "scenes/2020-02-01/1"
  @common [%{"kind" => "common_room"}]
  @path "wiki/garden.md"

  setup do
    # The garden's seven families in the room they had before the splat
    # set the anchors to six (kumbukumbu/retrieval#12): what these
    # examples measure is the selection, not K.
    configure(%{
      {:kumbukumbu, :common_memory_lines} => 8,
      {:kumbukumbu, :common_memory_tokens} => 1500
    })

    witness = Fixtures.account!()
    r = Fixtures.resident!(witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    actor = Actor.new(:resident, r.id, "fake/model")
    user = Actor.new(:witness, witness.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, witness.id, user)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        "origin",
        at,
        [%{role: :user, content: "garden fence", sent_at: at, actor: user}],
        actor
      )

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        r.id,
        %{session_key: key, anchor_ref: "origin", line: "garden soil", summary: "garden soil"},
        actor
      )

    {:ok, 1} =
      Eunomia.take_position(r.id, "garden beds", %{session_key: key, turn_ref: "origin"}, actor)

    {:ok, _} = Seshat.write(r.id, @path, "garden flowers", actor)
    {:ok, _} = Seshat.classify(r.id, @path, nil, nil, "common", actor)

    Scope.resident(r.id, fn ->
      Repo.insert!(%JournalEntry{
        resident_id: r.id,
        day: @day,
        number: 1,
        kind: "note",
        at: at,
        text: "garden water",
        labels: @common
      })

      Repo.insert!(%JournalEntry{
        resident_id: r.id,
        day: @day,
        number: 2,
        kind: "note",
        at: at,
        text: "garden hidden-row",
        labels: [%{"kind" => "unclassified"}]
      })

      Repo.insert!(%SceneDay{resident_id: r.id, day: @day})

      Repo.insert!(%Scene{
        resident_id: r.id,
        day: @day,
        number: 1,
        kind: "scene",
        at: at,
        summary: "garden light",
        from_turn: "origin",
        to_turn: "origin",
        people: ["Jo"]
      })

      Repo.insert!(%HouseLetter{
        resident_id: r.id,
        number: 1,
        from_name: "A",
        to_name: "B",
        text: "garden gate",
        labels: @common,
        sent_at: at
      })

      Repo.insert!(%HouseLetter{
        resident_id: r.id,
        number: 2,
        from_name: "C",
        to_name: "D",
        text: "garden hidden-letter",
        sealed: true,
        labels: @common,
        sent_at: at
      })
    end)

    {:ok,
     id: r.id,
     slug: r.slug,
     actor: actor,
     witness: witness.id,
     key: key,
     turn: %{
       session_key: "receiving",
       resident_id: r.id,
       slug: r.slug,
       resident: actor,
       turn_ref: "test"
     }}
  end

  # Default context matches no words (kumbukumbu#236): with no vector a
  # record reaches it by a citation in the turn's words, a supplied
  # origin or a learned connection. The fixture's turn cites one record
  # of each common family.
  defp build(c), do: build(c, cite(c, expected(c)))

  defp build(c, text) do
    base = Kumbukumbu.ranked_index(c.id, c.turn.session_key, nil)
    Recall.build(c.turn, c.slug, text, base, [])
  end

  defp cite(c, targets), do: Enum.map_join(targets, " ", &"#{c.slug}:#{&1}")

  defp run(c, name, args) do
    {text, turn} =
      Oneiroi.ToolCallFixture.execute(
        name,
        Jason.encode!(args),
        Map.merge(c.turn, %{uses: [], reach: %{context: nil, actions: []}}),
        uses: :collect
      )

    {text, turn.uses}
  end

  defp targets(index), do: Enum.map(index.common, & &1.target)

  defp facts(c, index) do
    [section] = Index.sections(c.turn, %{index: index})

    Uses.from_injections([
      Map.put(section.injection, :label, "index") | Index.near_misses(index, c.slug)
    ])
  end

  defp expected(c),
    do: [
      "bookmark/1",
      @row,
      @scene,
      "position/1",
      "letter/1",
      "wiki/garden",
      "transcript/#{c.key}/origin"
    ]

  test "positive 1 garden returns each of seven canonical sources once", c do
    index = build(c)
    assert Enum.sort(targets(index)) == Enum.sort(expected(c))
    uses = facts(c, index)

    for t <- expected(c) do
      assert Enum.count(uses, &(&1.stage == "returned" and &1.target == t)) == 1
      [kind, ref] = String.split(t, "/", parts: 2)
      assert Seshat.exists(c.id, kind, ref) == :ok
    end
  end

  test "positive 2 pin leaves rank and remains readable", c do
    :ok = Kumbukumbu.pin_bookmark(c.id, 1, c.actor)
    refute "bookmark/1" in targets(build(c))
    assert {:ok, %{line: "garden soil"}, _} = Kumbukumbu.bookmark(c.id, 1)
    assert [section] = Plugins.Pins.sections(c.turn, %{})
    assert section.message.content =~ "garden soil"
    refute Enum.any?(facts(c, build(c)), &(&1.target == "bookmark/1"))

    assert {words, [%{stage: "read", target: "bookmark/1", evidence: %{span: ["origin"]}}]} =
             run(c, "bookmark_open", %{number: 1})

    assert words =~ "garden fence"
  end

  test "positive 3 rendered day reads delivered row alone and today carries", c do
    assert {words, [%{target: @row, stage: "read"}]} =
             run(c, "library_read", %{path: "#{c.slug}:#{@row}"})

    assert words =~ "garden water"
    {:ok, _} = Seshat.journal_add(c.id, nil, "note", "garden today", c.actor)
    [s] = Plugins.Journal.sections(Map.put(c.turn, :mode, :preview), %{})

    assert [%{target: today, stage: "carried"}] =
             Uses.from_injections([Map.put(s.injection, :label, "journal")])

    refute today == @row
    refute Enum.any?(facts(c, build(c, cite(c, [today | expected(c)]))), &(&1.target == today))
  end

  test "negative 33 a direct row open is whole past her dyad too", c do
    args = %{"path" => "#{c.slug}:journal/#{@day}/2"}
    # A receiving context past her dyad: her deliberate read of her own
    # unclassified row is whole in every turn (kumbukumbu/domains#3), and
    # joins the turn's ledger unclassified, so it leaves nowhere.
    house = %{c | turn: Map.put(c.turn, :audience, Kumbukumbu.audience("household", "shared"))}

    assert {text, [%{stage: "read", evidence: %{labels: labels}}]} =
             run(house, "library_read", args)

    assert text =~ "hidden-row"
    assert labels == [%{"kind" => "unclassified"}]
  end

  test "positive 4 opening a scene does not read the covered turn", c do
    assert build(c).text =~ "origin–origin"

    assert {text, [%{stage: "read", target: @scene}]} =
             run(c, "library_read", %{path: "#{c.slug}:#{@scene}"})

    assert text =~ "garden light"
    target = "transcript/#{c.key}/origin"

    assert {words, [%{stage: "read", target: ^target}]} =
             run(c, "transcript_read", %{session: c.key})

    assert words =~ "garden fence"
  end

  test "positive 4 and 39 scene corrections append and verbatim copies add nothing", c do
    day = "2020-02-02"

    args = %{
      "title" => "At the fence",
      "day" => day,
      "from_turn" => "origin",
      "to_turn" => "origin",
      "summary" => "Garden fence!"
    }

    assert {:ok, %{number: 1}} = Seshat.scene_write(c.id, args, c.actor)
    refute "scenes/#{day}/1" in targets(build(c, cite(c, ["scenes/#{day}/1"])))

    reordered = Map.merge(args, %{"day" => "2020-02-03", "summary" => "The fence in the garden"})
    assert {:ok, _} = Seshat.scene_write(c.id, reordered, c.actor)
    refute "scenes/2020-02-03/1" in targets(build(c, cite(c, ["scenes/2020-02-03/1"])))

    corrected =
      Map.merge(args, %{"corrects" => 1, "summary" => "garden windows", "note" => "detail"})

    assert {:ok, %{number: 2}} = Seshat.scene_write(c.id, corrected, c.actor)

    assert [%{scenes: [%{summary: "Garden fence!"}, %{corrects: 1}]}] =
             Seshat.scenes(c.id, day, day)

    assert "scenes/#{day}/2" in targets(build(c, cite(c, ["scenes/#{day}/2"])))
  end

  test "positive 39 a long scene is checked against its range's words without reading them out",
       c do
    for n <- 1..40 do
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          c.id,
          c.key,
          "long-#{n}",
          at,
          [
            %{role: :user, content: "stone#{n} river", sent_at: at, actor: c.actor},
            %{role: :assistant, content: "Lantern#{n} Meadow_path", sent_at: at, actor: c.actor}
          ],
          c.actor
        )
    end

    write = fn day, summary ->
      args = %{
        "title" => "Long walk",
        "day" => day,
        "from_turn" => "long-1",
        "to_turn" => "long-40",
        "summary" => summary
      }

      assert {:ok, _} = Seshat.scene_write(c.id, args, c.actor)
    end

    # A splice of the first turn, the last and a word inside an
    # underscore, in another case, adds nothing.
    write.("2020-03-01", "Stone1, lantern40 and the MEADOW!")
    # A part of a word is not the word.
    write.("2020-03-02", "stone1 lant")
    write.("2020-03-03", "stone1 comet")

    scenes = ~w(scenes/2020-03-01/1 scenes/2020-03-02/1 scenes/2020-03-03/1)
    assert targets(build(c, cite(c, scenes))) == ~w(scenes/2020-03-02/1 scenes/2020-03-03/1)

    # One label row for the range, however many messages it spans, and
    # the check answers with keys alone: no message content leaves the
    # database on a turn.
    assert [["long-1", "long-40", _, _, false, nil, nil]] =
             Scope.resident(c.id, fn ->
               Kumbukumbu.ConversationStore.scene_labels(c.id, [{"long-1", "long-40"}])
             end)

    checks = [
      {7, "long-1", "long-40", ["lantern40", "stone1"]},
      {8, "long-1", "long-40", ["comet"]}
    ]

    assert CommonRecall.covered_terms(c.id, checks) == MapSet.new([7])
  end

  test "positive 6 replacement removes only the old stance from rank", c do
    assert {:ok, 2} =
             Eunomia.replace_position(
               c.id,
               1,
               "garden walks",
               %{session_key: c.key, turn_ref: "origin"},
               c.actor
             )

    rows = targets(build(c, cite(c, ~w(position/1 position/2))))
    assert "position/2" in rows
    refute "position/1" in rows
    assert Seshat.exists(c.id, "position", "1") == :ok
    assert {:ok, %{label: label}} = Seshat.follow(c.actor, "#{c.slug}:position/1", pinned: true)
    assert label =~ "historical"
    assert label =~ "position 2"
  end

  test "positive 7 a move keeps the document lineage and follows the current path", c do
    {:ok, %{document: doc}} = Seshat.document(c.id, @path)
    {:ok, _} = Seshat.move(c.id, @path, "wiki/gate.md", c.actor)
    {:ok, %{document: moved}} = Seshat.document(c.id, "wiki/gate.md")
    assert moved.lineage == doc.lineage
    refute "wiki/garden" in targets(build(c))
    {:ok, _} = Seshat.classify(c.id, "wiki/gate.md", nil, nil, "common", c.actor)
    index = build(c, "#{c.slug}:wiki/garden #{c.slug}:wiki/gate")
    assert ["wiki/gate"] == targets(index)
    assert [%{lineage: lineage, deduplicated: true}] = index.common
    assert lineage == doc.lineage
    uses = Uses.from_reply("#{c.slug}:wiki/garden #{c.slug}:wiki/gate", c.slug)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "alias", uses, c.actor)
    assert [%{target: "wiki/gate", used: 1}] = Kumbukumbu.retrieval({:resident, c.id}, [])
    {:ok, _} = Seshat.archive(c.id, "wiki/gate.md", "retired", c.actor)
    refute "wiki/gate" in targets(build(c, cite(c, ["wiki/gate"])))
    assert {:ok, %{content: archived}} = Seshat.document(c.id, "archive/wiki/gate.md")
    assert archived =~ "garden flowers"
  end

  test "positive 7 and 39 an old pin reads exact bytes after an edit and move", c do
    {:ok, pin} = Repos.head({:resident, c.id})
    pinned = "#{c.slug}:wiki/garden@#{pin}"
    first = Uses.from_reply("#{c.slug}:wiki/garden", c.slug)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "pin", first, c.actor)
    {:ok, _} = Seshat.write(c.id, @path, "garden tulips", c.actor)
    {:ok, _} = Seshat.move(c.id, @path, "wiki/moved.md", c.actor)
    {:ok, _} = Seshat.classify(c.id, "wiki/moved.md", nil, nil, "common", c.actor)
    {words, reads} = run(c, "library_read", %{path: pinned, pinned: true})
    assert words =~ "garden flowers"
    refute words =~ "tulips"
    assert [%{target: "wiki/moved", stage: "read"}] = reads
    index = build(c, pinned)
    uses = Uses.from_reply("#{pinned} #{c.slug}:wiki/garden #{c.slug}:wiki/moved", c.slug)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "pin", uses, c.actor)
    assert [%{target: "wiki/moved", used: 1}] = Kumbukumbu.retrieval({:resident, c.id}, [])
    {:ok, view} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "pin")
    assert Enum.any?(hd(view.facts).evidence["routes"], &(&1["evidence"]["pin"] == pin))
    call = Jason.encode!(%{used: [pinned, "wiki/moved@bad"]})
    answer = Tools.run("memory_feedback", call, %{c.turn | session_key: c.key})
    assert answer =~ "wiki/moved used"
    assert answer =~ "wiki/moved@bad"
    assert index.text =~ "garden tulips"
    assert [%{target: "wiki/moved", origins: [%{pin: ^pin}]}] = index.common
  end

  test "positive 8 letter body opens separately from a waiting notice", c do
    Scope.resident(c.id, fn ->
      l = Repo.get_by!(HouseLetter, number: 1)
      Repo.update!(Ecto.Changeset.change(l, to_session: c.key, to_name: "Oneiroi chat"))
    end)

    turn = %{c.turn | session_key: c.key}
    [notice] = Plugins.Letters.sections(turn, %{})
    refute notice.message.content =~ "garden gate"
    assert notice.message.content =~ "A"
    assert [] == Uses.from_injections([Map.put(notice.injection, :label, "letters")])
    assert Enum.count(targets(build(c)), &(&1 == "letter/1")) == 1
    assert {text, [%{target: "letter/1", stage: "read"}]} = run(c, "letter_list", %{number: 1})
    assert text =~ "garden gate"
  end

  test "positive 8 and 19 next self stays deliberate and retains receipts", c do
    assert {:ok, 1} = AgathosDaimon.write_self_letter(c.id, "garden future", c.actor)
    refute "self_letter/1" in targets(build(c, cite(c, ["self_letter/1"])))
    assert {words, [%{target: "self_letter/1", stage: "read"}]} = run(c, "self_letter_list", %{})
    assert words =~ "garden future"
    assert [] = AgathosDaimon.self_letter_receipts(c.id)
    assert {:ok, _} = Seshat.follow(Actor.new(:witness, c.witness), "#{c.slug}:self_letter/1", [])
    assert [_] = AgathosDaimon.self_letter_receipts(c.id)

    assert [%{target: "self_letter/1", stage: "used"}] =
             Uses.from_reply("#{c.slug}:self_letter/1", c.slug)
  end

  test "positive 1 and 45 direct and topic discovery do not depend on transcript words", c do
    target = "transcript/#{c.key}/origin"
    assert [^target] = targets(build(c, "#{c.slug}:#{target}"))
    assert [^target] = targets(build(c, "#{c.slug}:transcript/#{c.key}#origin"))
    [m] = Kumbukumbu.turn_messages(c.id, "origin")
    assert [^target] = targets(build(c, "#{c.slug}:transcript/#{c.key}/#{m.sequence}"))
    origin = %{origin: "topic", target: target, score: 1.0, path: []}
    assert [^target] = targets(build(%{c | turn: Map.put(c.turn, :recall_origins, [origin])}, ""))
    refute target in targets(build(%{c | turn: %{c.turn | session_key: c.key}}))
  end

  test "positive 1 a long turn is reached by its citation, never its words, and its line is bounded",
       c do
    at = Clock.now()
    words = String.duplicate("fève ", 110) <> "nasturtiums in bloom"
    message = %{role: :assistant, content: words, sent_at: at, actor: c.actor}
    :ok = Kumbukumbu.capture(c.id, c.key, "long", at, [message], c.actor)
    target = "transcript/#{c.key}/long"
    assert targets(build(c, "nasturtiums in bloom")) == []
    index = build(c, cite(c, [target]))
    assert targets(index) == [target]
    assert index.text =~ "fève"
    assert index.tokens <= CommonRecall.limits().ranked.tokens
  end

  test "default context issues no content scan over her transcript", c do
    at = Clock.now()

    for n <- 1..30 do
      message = %{role: :user, content: "garden fence #{n}", sent_at: at, actor: c.actor}
      :ok = Kumbukumbu.capture(c.id, c.key, "scan-#{n}", at, [message], c.actor)
    end

    {index, queries} = Oneiroi.StatementBudget.statements(fn -> build(c, "garden fence") end)
    assert queries != []
    refute Enum.any?(queries, &(&1 =~ ~r/ILIKE/i))
    # Only the turns named outright are read, by their refs.
    refute Enum.any?(
             index.retrieval_run.candidates,
             &String.starts_with?(&1.target, "transcript/")
           )

    assert index.common == []
    refute function_exported?(Kumbukumbu.ConversationStore, :recall_turns, 2)

    cited = build(c, cite(c, ["transcript/#{c.key}/scan-7"]))
    assert targets(cited) == ["transcript/#{c.key}/scan-7"]

    assert Enum.map(cited.retrieval_run.candidates, & &1.target)
           |> Enum.filter(&String.starts_with?(&1, "transcript/")) == [
             "transcript/#{c.key}/scan-7"
           ]
  end

  test "negative 12 cited and topic evidence have a single canonical return", c do
    topic = %{origin: "topic", target: "bookmark/1", score: 0.9, path: []}
    turn = Map.put(c.turn, :recall_origins, [topic])
    index = build(%{c | turn: turn}, cite(c, ["bookmark/1", "bookmark/1"]))
    assert [%{origins: origins}] = Enum.filter(index.common, &(&1.target == "bookmark/1"))
    assert Enum.sort(Enum.map(origins, & &1.origin)) == ["cited", "topic"]
    {_, listed} = run(c, "bookmark_list", %{})
    assert Enum.any?(listed, &(&1.target == "bookmark/1" and &1.stage == "returned"))
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "many", facts(c, index), c.actor)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "many", listed, c.actor)
    {:ok, view} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "many")
    [row] = Enum.filter(view.facts, &(&1.target == "bookmark/1" and &1.stage == "returned"))
    assert Enum.sort(Enum.map(row.evidence["routes"], & &1["via"])) == ["bookmark_list", "index"]
  end

  test "positive 17 before and after garden rank window and budget", c do
    before = Kumbukumbu.ranked_index(c.id, c.key, nil)
    words = build(c, "garden")
    after_ = build(c)
    assert before.included == [1]
    # The turn's words alone, with no vector, reach nothing (kumbukumbu#236).
    assert words.common == []
    assert Enum.sort(Enum.take(targets(after_), 8)) == Enum.sort(expected(c))
    assert after_.tokens <= CommonRecall.limits().ranked.tokens

    IO.puts(
      "garden baseline #{length(before.included)} hits #{before.tokens} tokens, words alone #{length(words.common)} hits #{words.tokens} tokens, cited #{length(after_.common)} hits #{after_.tokens} tokens"
    )
  end

  test "positive 17 garden by meaning: every family reached by its vectors, none by a citation",
       c do
    :ok = Oneiroi.Gaia.store_key(c.witness, "sk-or-test", Actor.new(:witness, c.witness))
    {:ok, _} = Kumbukumbu.refresh_madeleine(c.id, c.actor)
    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.actor)
    {:ok, _} = Seshat.index(c.id, c.actor)
    vectorless = build(c, "garden")
    opening = Kumbukumbu.memory_query(c.id, "garden", c.actor, paragraphs: true)
    without = Recall.assemble(c.turn, c.slug, "garden", opening, [])

    {:ok, %{more: false}} =
      RecordChunks.refresh(c.id, Recall.embeddable(c.id), c.actor)

    index = Recall.assemble(c.turn, c.slug, "garden", opening, [])
    # The unclassified row is embedded and found by meaning like any
    # record (kumbukumbu/domains#5); the sealed letter is not.
    assert Enum.sort(targets(index)) == Enum.sort(["journal/#{@day}/2" | expected(c)])
    assert index.semantic
    assert index.tokens <= CommonRecall.limits().ranked.tokens
    refute index.text =~ "hidden-letter"
    # Without the record chunks only the bookmark, the turn and the
    # document have vectors.
    assert Enum.sort(targets(without)) ==
             Enum.sort(["bookmark/1", "wiki/garden", "transcript/#{c.key}/origin"])

    IO.puts(
      "garden by meaning: vectorless #{length(vectorless.common)} hits #{vectorless.tokens} tokens, without record chunks #{length(without.common)} hits #{without.tokens} tokens, with record chunks #{length(index.common)} hits #{index.tokens} tokens"
    )
  end

  test "negative 30 sealed sources leave no near miss, count or route", c do
    index = build(c, cite(c, ["letter/2" | expected(c)]))
    refute Jason.encode!(index.common ++ index.near_misses) =~ "letter/2"
    refute index.text =~ "hidden-letter"
  end

  test "negative 33 mixed journal rows retain independent labels", c do
    index = build(c, cite(c, ["journal/#{@day}/2" | expected(c)]))
    assert index.text =~ "garden water"
    # Unclassified, the cited row is recalled too, with its own label.
    assert index.text =~ "hidden-row"

    assert %{labels: [%{"kind" => "unclassified"}]} =
             Enum.find(index.common, &(&1.target == "journal/#{@day}/2"))

    assert %{labels: @common} = Enum.find(index.common, &(&1.target == @row))
  end

  test "negative 36 semantic candidates require admitted numbers, unchanged words and the same model",
       c do
    vector = List.duplicate(0.25, 1536)
    model = "fixture"

    row = %{
      resident_id: c.id,
      kind: "bookmark",
      number: 1,
      model: model,
      text: "garden soil garden soil",
      hash: "fixture",
      embedding: vector,
      at: Clock.now()
    }

    Scope.resident(c.id, fn ->
      :ok = Kumbukumbu.RetrievalStore.put_vectors([row])
      assert [%{number: 1}] = Kumbukumbu.RetrievalStore.admitted_vectors(vector, [1], model, 1)
      assert [] = Kumbukumbu.RetrievalStore.admitted_vectors(vector, [], model, 1)
      assert [] = Kumbukumbu.RetrievalStore.admitted_vectors(vector, [1], "different", 1)
      :ok = Kumbukumbu.RetrievalStore.put_vectors([%{row | text: "old words"}])
      assert [] = Kumbukumbu.RetrievalStore.admitted_vectors(vector, [1], model, 1)
    end)
  end

  test "negative 36 classification changes invalidate prior candidates immediately", c do
    assert @row in targets(build(c))
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "before", facts(c, build(c)), c.actor)
    scope = {:account, c.witness}
    opts = [resident_id: c.id, target: @row, last_turn: true]
    assert [%{returned: 1}] = Kumbukumbu.retrieval(scope, opts)

    Scope.resident(c.id, fn ->
      row = Repo.get_by!(JournalEntry, day: @day, number: 1)

      Repo.update!(
        Ecto.Changeset.change(row, labels: [%{"person" => "person", "domain" => "other"}])
      )
    end)

    refute @row in targets(build(c))
    refute @row in targets(build(c, "#{c.slug}:#{@row}"))
    assert [] == Kumbukumbu.retrieval(scope, opts)
    {:ok, after_change} = Kumbukumbu.turn_learning(scope, c.id, "before")
    refute Jason.encode!(after_change) =~ @row

    Scope.resident(c.id, fn ->
      row = Repo.get_by!(JournalEntry, day: @day, number: 1)
      Repo.update!(Ecto.Changeset.change(row, labels: @common))
    end)

    assert [%{returned: 1}] = Kumbukumbu.retrieval(scope, opts)
    assert "journal/#{@day}/2" in targets(build(c, cite(c, ["journal/#{@day}/2"])))
  end

  test "negative 37 denied metadata stays out of serialized evidence and counts", c do
    uses = facts(c, build(c, cite(c, ["letter/2" | expected(c)])))
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "check", uses, c.actor)
    rows = Kumbukumbu.retrieval({:account, c.witness}, [])
    refute Jason.encode!(rows) =~ "letter/2"
    assert Enum.any?(rows, &(&1.target == "letter/1"))
  end

  test "positive 40 inventory partitions by authorization before and after reclassification", c do
    report = RecallInventory.resident(c.id)
    assert report.sources[{"letter", :protected}] == 1
    assert report.sources[{"letter", :common}] == 1
    assert report.sources[{"journal", :unclassified}] == 1
    assert report.sources[{"wiki", :common}] == 1
    assert report.turns == %{common: 1}
    assert report.vectors == []
    assert report == RecallInventory.resident(c.id)
    assert {:ok, _} = Seshat.archive(c.id, @path, "retired", c.actor)
    refute Map.has_key?(RecallInventory.resident(c.id).sources, {"wiki", :common})
  end

  test "positive 40 rebuilding twice keeps source bytes and counters stable", c do
    {:ok, %{content: original}} = Seshat.document(c.id, @path)
    assert build(c) == build(c)

    for _ <- 1..2,
        do: Kumbukumbu.record_retrieval(c.id, c.key, "again", facts(c, build(c)), c.actor)

    assert Enum.all?(Kumbukumbu.retrieval({:resident, c.id}, []), &(&1.returned == 1))
    assert {:ok, %{content: ^original}} = Seshat.document(c.id, @path)
  end

  test "negative 46 a journal-only result cannot pass the coverage check", c do
    all = MapSet.new(expected(c))
    assert MapSet.new(targets(build(c))) == all
    refute MapSet.new([@row]) == all
    # Her recall takes no audience decision (kumbukumbu/domains#3): a
    # turn whose answer goes to an ungranted publication recalls the same.
    denied = Map.put(c.turn, :audience, Kumbukumbu.audience("publication", "ungranted"))
    index = build(%{c | turn: denied})
    assert MapSet.new(targets(index)) == all

    for target <- all do
      assert {:ok, _} = Seshat.follow(c.actor, "#{c.slug}:#{target}", [])
    end

    reads =
      for target <- all do
        {tool, args} =
          case target do
            "transcript/" <> _ -> {"transcript_read", %{session: c.key}}
            "bookmark/1" -> {"bookmark_open", %{number: 1}}
            _ -> {"library_read", %{path: "#{c.slug}:#{target}"}}
          end

        assert {whole, [_]} = run(%{c | turn: denied}, tool, args)
        assert whole =~ "garden"
        {words, facts} = run(c, tool, args)
        assert words =~ "garden"
        assert [%{stage: "read", target: ^target} = read] = facts
        read
      end

    listed = Enum.map_join(all, " ", &"#{c.slug}:#{&1}")
    used = Uses.from_reply(listed, c.slug)
    assert MapSet.new(used, & &1.target) == all

    :ok =
      Kumbukumbu.record_retrieval(
        c.id,
        c.key,
        c.turn.turn_ref,
        facts(c, build(c)) ++ reads ++ used,
        c.actor
      )

    call = Jason.encode!(%{used: MapSet.to_list(all)})
    answer = Tools.run("memory_feedback", call, %{c.turn | session_key: c.key})
    assert answer =~ "Noted"
    refute answer =~ "Refused"
    counts = Kumbukumbu.retrieval({:resident, c.id}, [])
    assert MapSet.new(counts, & &1.target) == all
    assert Enum.all?(counts, &(&1.returned == 1 and &1.read == 1 and &1.used == 1))
  end

  defp carried(c) do
    for plugin <- [Plugins.State, Plugins.Promised],
        s <- plugin.sections(c.turn, %{}),
        do: Map.put(s.injection, :label, s.label)
  end

  test "positive 9 refreshed state and closed promises leave the carried surface", c do
    :ok = AgathosDaimon.set_state_line(c.id, "where", "garden", c.actor)
    {:ok, n} = Ethos.make_commitment(c.id, "witness", "garden", c.actor)

    assert Enum.map(Uses.from_injections(carried(c)), & &1.target) == [
             "state/where",
             "commitment/#{n}"
           ]

    assert {:ok, %{content: "garden"}} =
             Seshat.follow(c.actor, "#{c.slug}:root/STATE.md#where", [])

    assert [%{stage: "used", target: "state/where"}] =
             Uses.from_reply("#{c.slug}:root/STATE.md#where", c.slug)

    assert Tools.run("memory_feedback", Jason.encode!(%{used: ["state/where"]}), %{
             c.turn
             | session_key: c.key
           }) =~ "Noted"

    :ok = AgathosDaimon.set_state_line(c.id, "where", "inside", c.actor)
    assert [%{text: "inside"}] = AgathosDaimon.state_lines(c.id)
    :ok = AgathosDaimon.clear_state_line(c.id, "where", c.actor)
    :ok = Ethos.keep_commitment(c.id, n, "done", c.actor)
    assert Uses.from_injections(carried(c)) == []
    assert Seshat.exists(c.id, "commitment", to_string(n)) == :ok
  end

  test "positive 10 character measures trigger and near seed without ranking either", c do
    attrs = %{name: "watering", trigger: %{"words" => ["garden"]}, stance: "keep"}
    {:ok, 1} = Ethos.define_habit(c.id, attrs, c.actor)
    {:ok, 1} = Ethos.plant_seed(c.id, "garden", c.actor)
    assert %{numbers: [1]} = Ethos.how_i_act(c.id, %{text: "garden", tags: [], at: Clock.now()})

    :ok = Oneiroi.Gaia.store_key(c.witness, "sk-or-test", Actor.new(:witness, c.witness))
    [section] = Plugins.Character.sections(%{c.turn | session_key: c.key}, %{text: "garden"})
    assert section.message.content =~ "watering"
    assert section.message.content =~ "Near this"
    uses = Uses.from_injections([Map.put(section.injection, :label, "character")])

    assert for(%{stage: "returned", target: t} <- uses, do: t) == ["habit/1", "seed/1"]
    refute "habit/1" in targets(build(c, cite(c, ["habit/1"])))
    refute "seed/1" in targets(build(c, cite(c, ["seed/1"])))
    before = Ethos.habits(c.id)
    uses = Uses.from_reply("#{c.slug}:habit/1 #{c.slug}:seed/1", c.slug)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "character", uses, c.actor)
    assert Ethos.habits(c.id) == before
    assert [%{state: "open"}] = Ethos.seeds(c.id)
    assert :ok = Ethos.wilt_seed(c.id, 1, c.actor)
    refute Enum.any?(Ethos.seeds(c.id), &(&1.state == "open"))
    assert [%{stance: "keep"}] = Ethos.habits(c.id)
  end

  test "positive 10 and 11 graduated portraits retain their structured scene citation", c do
    {:ok, [%{"id" => path} | _]} =
      Nouns.write(
        c.id,
        %{"op" => "create", "text" => "garden Jo", "source" => @scene, "kind" => "person"},
        c.actor
      )

    {:ok, 1} = Ethos.plant_seed(c.id, "garden", c.actor)

    :ok =
      Ethos.graduate_seed(c.id, 1, "portrait", path, "asked", c.actor, %{
        door: "witness",
        turn: "origin"
      })

    assert [%{state: "graduated", graduated_to_id: ^path}] = Ethos.seeds(c.id)
    doc = Enum.find(build(c, cite(c, [path])).common, &(&1.target == path))
    assert %{origin: "authored", target: @scene, path: []} in doc.origins
    assert %{origin: "people", person: "Jo", source: @scene, path: []} in doc.origins
    {:ok, _} = Nouns.write(c.id, %{"op" => "retire", "noun" => path}, c.actor)
    refute path in targets(build(c, cite(c, [path])))
  end

  test "positive 11 structured people survive as provenance without a prose inference", c do
    index = build(c)

    assert Enum.any?(
             Enum.find(index.common, &(&1.target == @scene)).origins,
             &match?(%{origin: "people", person: "Jo"}, &1)
           )

    {:ok, _} = Seshat.write(c.id, @path, "garden Jo", c.actor)
    doc = Enum.find(build(c).common, &(&1.target == "wiki/garden"))
    refute Enum.any?(doc.origins, &(&1.origin == "people"))
  end

  test "positive 19 shorthand 5 and typed fifth records count independently", c do
    for n <- 2..5 do
      {:ok, ^n} =
        Kumbukumbu.add_bookmark(
          c.id,
          %{session_key: c.key, anchor_ref: "origin", line: "item #{n}", summary: "item"},
          c.actor
        )
    end

    for n <- 1..5 do
      {:ok, ^n} =
        Ethos.define_habit(
          c.id,
          %{name: "water #{n}", trigger: %{"words" => ["garden"]}, stance: "keep"},
          c.actor
        )
    end

    Scope.resident(c.id, fn ->
      Repo.insert!(%JournalEntry{
        resident_id: c.id,
        day: @day,
        number: 5,
        kind: "note",
        at: Clock.now(),
        text: "five",
        labels: @common
      })
    end)

    call = Jason.encode!(%{used: [5, "#5", "habit/5", "journal/#{@day}/5"]})
    assert Tools.run("memory_feedback", call, %{c.turn | session_key: c.key}) =~ "Noted"
    rows = Kumbukumbu.retrieval({:resident, c.id}, [])

    assert Enum.sort(for %{target: t, used: 1} <- rows, do: t) == [
             "bookmark/5",
             "habit/5",
             "journal/#{@day}/5"
           ]
  end

  test "positive 27 raw carried facts and count rebuild have zero ranked outcomes", c do
    :ok = AgathosDaimon.set_state_line(c.id, "where", "outside", c.actor)
    {:ok, 1} = Ethos.make_commitment(c.id, "witness", "water", c.actor)
    raw = Uses.from_injections(carried(c))
    assert ["carried", "carried"] == Enum.map(raw, & &1.stage)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "carry", raw, c.actor)
    fresh = Kumbukumbu.RetrievalStore.count_uses(Enum.map(raw, &Map.put(&1, :at, Clock.now())))
    live = Kumbukumbu.retrieval({:resident, c.id}, [])
    assert Enum.sort(live) == Enum.sort(fresh)
    assert Enum.all?(live, &match?(%{carried: 1, considered: 0, returned: 0, used: 0}, &1))
  end

  test "positive 34 cited selection and deliberate reads need no semantic leg", c do
    refute build(c).semantic
    assert Tools.run("library_read", Jason.encode!(%{path: @path}), c.turn) =~ "garden flowers"

    assert Tools.run("library_read", Jason.encode!(%{path: "#{c.slug}:#{@row}"}), c.turn) =~
             "garden water"

    assert Tools.run("letter_list", Jason.encode!(%{number: 1}), c.turn) =~ "garden gate"

    assert Tools.run("transcript_read", Jason.encode!(%{session: c.key}), c.turn) =~
             "garden fence"
  end

  test "positive 39 edits refresh projection and archive preserves deliberate history", c do
    {:ok, _} = Seshat.write(c.id, @path, "garden roses", c.actor)
    assert build(c).text =~ "garden roses"
    {:ok, _} = Seshat.archive(c.id, @path, "finished", c.actor)
    refute "wiki/garden" in targets(build(c))
    {:ok, %{content: content}} = Seshat.document(c.id, "archive/" <> @path)
    assert content =~ "garden roses"
    {:ok, _} = Seshat.write(c.id, "scratch/note.md", "garden draft", c.actor)
    {:ok, _} = Seshat.classify(c.id, "scratch/note.md", nil, nil, "common", c.actor)
    assert "scratch/note" in targets(build(c, cite(c, ["scratch/note"])))
    assert :ok = Seshat.remove(c.id, "scratch/note.md", c.actor)
    refute build(c, cite(c, ["scratch/note"])).text =~ "garden draft"
  end

  test "positive 44 workspace alias keeps one source, score and shared measurement", c do
    origin = %{origin: "workspace", target: @row, alias: "snapshot/1", path: []}
    with_alias = build(%{c | turn: Map.put(c.turn, :recall_origins, [origin])})
    assert targets(build(c)) == targets(with_alias)
    {_, [read]} = run(c, "library_read", %{path: "#{c.slug}:#{@row}"})

    :ok =
      Kumbukumbu.record_retrieval(
        c.id,
        c.key,
        c.turn.turn_ref,
        [read | facts(c, with_alias)],
        c.actor
      )

    assert Tools.run("memory_feedback", Jason.encode!(%{used: [@row]}), %{
             c.turn
             | session_key: c.key
           }) =~ "Noted"

    assert [%{returned: 1, read: 1, used: 1}] =
             Kumbukumbu.retrieval({:resident, c.id}, target: @row)

    assert Enum.count(facts(c, with_alias), &(&1.stage == "returned" and &1.target == @row)) == 1

    assert Enum.any?(
             Enum.find(with_alias.common, &(&1.target == @row)).origins,
             &(&1.origin == "workspace")
           )
  end

  test "positive 45 supplied topic reaches only admitted records without a noun", c do
    origins =
      for t <- [@row, "letter/2"],
          do: %{origin: "topic", target: t, score: 0.9, path: [], topic: "orchard"}

    index = build(%{c | turn: Map.put(c.turn, :recall_origins, origins)}, "")
    assert [@row] == targets(index)
    assert [%{origins: [%{topic: "orchard"}]}] = index.common
  end

  test "positive 7 reused path keeps separate counts across turns and the old pin follows its lineage",
       c do
    {:ok, pin} = Repos.head({:resident, c.id})
    cite = "#{c.slug}:wiki/garden"

    record = fn turn, text ->
      :ok = Kumbukumbu.record_retrieval(c.id, c.key, turn, Uses.from_reply(text, c.slug), c.actor)
    end

    record.("first", cite)

    assert [%{target: "lineage:" <> lineage}] =
             CommonRecall.prepare(c.id, c.key, "first", Uses.from_reply(cite, c.slug))

    {:ok, _} = Seshat.move(c.id, @path, "wiki/rose.md", c.actor)
    {:ok, _} = Seshat.classify(c.id, "wiki/rose.md", nil, nil, "common", c.actor)
    {:ok, _} = Seshat.write(c.id, @path, "different plant", c.actor)
    {:ok, _} = Seshat.classify(c.id, @path, nil, nil, "common", c.actor)
    record.("next", "#{cite}@#{pin} #{c.slug}:wiki/rose #{cite}")
    record.("next", "#{cite}@#{pin}")

    assert [%{target: "lineage:" <> ^lineage}] =
             CommonRecall.prepare(c.id, c.key, "next", Uses.from_reply("#{cite}@#{pin}", c.slug))

    counts = Kumbukumbu.retrieval({:resident, c.id}, kind: "wiki")
    assert Map.new(counts, &{&1.target, &1.used}) == %{"wiki/garden" => 1, "wiki/rose" => 2}
    {:ok, view} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "next")
    old = Enum.find(view.facts, &(&1.target == "wiki/rose"))
    assert Enum.any?(old.evidence["routes"], &(&1["evidence"]["pin"] == pin))
    {bytes, [read]} = run(c, "library_read", %{path: "#{cite}@#{pin}", pinned: true})
    assert bytes =~ "garden flowers"
    refute bytes =~ "different plant"
    assert read.evidence.pin == pin
  end

  test "negative 36 narrowing after selection drops nested routes and delivery of stale pieces",
       c do
    index = build(c)
    origin = %{origin: "learned", path: [%{"from" => @row, "to" => "bookmark/1"}]}

    nested = %{
      target: "bookmark/1",
      stage: "returned",
      via: "index",
      evidence: %{origins: [origin]}
    }

    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "nested", [nested], c.actor)

    snapshot = [
      %{label: "index", tokens: 2, reason: "selected", text: "garden water", refs: [@row]}
    ]

    :ok = Kumbukumbu.record_context(c.id, c.key, "nested", snapshot, c.actor)

    assert {:ok, [%{text: "garden water"}]} =
             Conversations.context_of({:account, c.witness}, "nested")

    pieces = Enum.filter(index.pieces, &(&1.ref == @row))
    inputs = Ledger.piece_inputs("index", pieces)
    ledger = Ledger.encode(inputs)
    audience = Kumbukumbu.audience("household", "shared")
    assert [] == Kumbukumbu.ledger_withheld(c.id, ledger, audience)

    Scope.resident(c.id, fn ->
      row = Repo.get_by!(JournalEntry, day: @day, number: 1)

      Repo.update!(
        Ecto.Changeset.change(row, labels: [%{"person" => "owner", "domain" => "narrow"}])
      )
    end)

    assert {:error, %{kind: :kumbukumbu_no_such_context}} =
             Conversations.context_of({:account, c.witness}, "nested")

    assert [] == Kumbukumbu.injections({:account, c.witness}, "nested")
    assert [] == Kumbukumbu.fingerprints({:account, c.witness}, "nested")

    assert {:ok, [%{text: "garden water"}]} =
             Conversations.context_of({:resident, c.id}, "nested")

    assert ["narrow"] == Kumbukumbu.ledger_withheld(c.id, ledger, audience)
    sections = Index.sections(c.turn, %{index: index})

    assert {[], %{common: [], scored: [], near_misses: []}} =
             Assembly.recheck(c.turn, sections, index)

    [piece] = pieces

    carried = %{
      label: "timeline",
      pieces: pieces,
      message: %{content: piece.text},
      injection: %{source_refs: [@row], text: piece.text, tokens: 1}
    }

    miss = Enum.find(index.common, &(&1.target == @row))
    stale = %{index | common: [], draws: [], near_misses: [miss]}

    assert {[%{pieces: [], message: %{content: ""}, injection: %{source_refs: [], text: ""}}],
            %{near_misses: []}} = Assembly.recheck(c.turn, [carried], stale)

    assert {:error, _} = Kumbukumbu.turn_learning({:account, c.witness}, c.id, "nested")
    prepared = CommonRecall.prepare(c.id, c.key, "late", [nested | facts(c, index)])
    refute Enum.any?(prepared, &(&1.target == @row or &1[:evidence][:origins] == [origin]))
  end

  test "positive 45 supplied topic crosses all families and preserves its measurement", c do
    origins =
      for target <- expected(c),
          do: %{target: target, origin: "topic", score: 0.9, topic: "orchard", path: []}

    turn = Map.put(c.turn, :recall_origins, origins)
    index = build(%{c | turn: turn}, "")
    assert Enum.sort(targets(index)) == Enum.sort(expected(c))
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "supplied", facts(c, index), c.actor)
    {:ok, view} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "supplied")
    returned = Enum.filter(view.facts, &(&1.stage == "returned"))
    assert length(returned) == 7

    for fact <- returned,
        do:
          assert(
            Enum.any?(
              fact.evidence["origins"],
              &match?(%{"topic" => "orchard", "path" => []}, &1)
            )
          )
  end

  test "positive 41 historical receipts bind before a path changes hands", c do
    stamp = Clock.now()
    Clock.Fake.advance(5)
    {:ok, _} = Seshat.move(c.id, @path, "wiki/rose.md", c.actor)
    {:ok, _} = Seshat.classify(c.id, "wiki/rose.md", nil, nil, "common", c.actor)
    Clock.Fake.advance(5)
    {:ok, _} = Seshat.write(c.id, @path, "replacement", c.actor)
    {:ok, _} = Seshat.classify(c.id, @path, nil, nil, "common", c.actor)

    facts =
      RecallHistory.facts(c.id, [
        %{target: "wiki/garden", evidence: nil, at: stamp},
        %{target: "wiki/garden", evidence: nil, at: Clock.now()}
      ])

    assert ["wiki/rose", "wiki/garden"] == Enum.map(facts, &CommonRecall.display(c.id, &1.target))
  end

  test "positive 46 dates and counters carry once while predictions stay deliberate", c do
    {:ok, 1} =
      Sunna.set_date(
        c.id,
        nil,
        %{title: "garden party", on: ~U[2026-11-05 14:00:00Z], kind: "deadline"},
        c.actor
      )

    :ok =
      HuginnMuninn.define_counter(
        c.id,
        "flowers",
        "Garden flowers",
        Actor.new(:witness, c.witness)
      )

    :ok = HuginnMuninn.increment(c.id, "flowers", 2, "today", Actor.new(:witness, c.witness))
    {:ok, 1} = Eunomia.log_prediction(c.id, "garden rain", ~U[2026-11-01 00:00:00Z], %{}, c.actor)
    names = ~w(date/1 figure/flowers prediction/1)

    injections =
      for plugin <- [Plugins.Dates, Plugins.Figures],
          s <- plugin.sections(c.turn, %{}),
          do: Map.put(s.injection, :label, s.label)

    carried = Uses.from_injections(injections)
    denied = %{c | turn: Map.put(c.turn, :audience, Kumbukumbu.audience("publication", "denied"))}

    reads =
      for name <- names do
        path = "#{c.slug}:#{name}"
        refute name in targets(build(c, cite(c, [name])))

        assert {_, [%{stage: "read", target: ^name} = read]} =
                 run(c, "library_read", %{path: path})

        # Her deliberate read is whole whatever the turn's audience.
        assert {_, [%{stage: "read", target: ^name}]} = run(denied, "library_read", %{path: path})
        read
      end

    :ok = Kumbukumbu.record_retrieval(c.id, c.key, c.turn.turn_ref, carried ++ reads, c.actor)

    reply =
      Tools.run("memory_feedback", Jason.encode!(%{used: names}), %{c.turn | session_key: c.key})

    refute reply =~ "Refused"

    for name <- names do
      assert [%{read: 1, used: 1, considered: 0, returned: 0, carried: n}] =
               Kumbukumbu.retrieval({:resident, c.id}, target: name)

      assert n == if(name == "prediction/1", do: 0, else: 1)
    end
  end

  test "positive 40 deployed inventory counts every registered kind including excluded sources",
       c do
    {:ok, "portraits"} =
      Seshat.define_kind(c.id, %{"kind" => "portraits"}, nil, Actor.new(:witness, c.witness))

    before = RecallInventory.resident(c.id)
    at = Clock.now()

    Scope.resident(c.id, fn ->
      for kind <- before.registered do
        Repo.insert!(%Document{
          resident_id: c.id,
          kind: kind,
          origin: "import",
          path: "#{kind}/fixture.md",
          registered_at: at,
          written_at: at,
          classified_at: at,
          written_by_kind: "resident",
          lineage: Ecto.UUID.generate()
        })
      end
    end)

    after_copy = RecallInventory.resident(c.id)
    assert before.registered == after_copy.registered
    assert "portraits" in before.registered

    for kind <- before.registered do
      class =
        cond do
          kind in ~w(journal scenes) -> :rendered
          kind in ~w(mail feeds external correspondence) -> :deliberate
          kind == "archive" -> :historical
          true -> :common
        end

      assert after_copy.sources[{kind, class}] == Map.get(before.sources, {kind, class}, 0) + 1
    end

    assert after_copy == RecallInventory.resident(c.id)
  end
end
