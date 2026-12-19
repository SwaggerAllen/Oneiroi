defmodule Oneiroi.Brain.WholeRecordTest do
  use Oneiroi.DataCase, async: true
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Recall
  alias Oneiroi.Brain.RecallInventory
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.Store.HouseLetter
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Store.{JournalEntry, Scene, SceneDay}
  alias Oneiroi.SimaQian.Repos

  @day "2020-02-01"
  @row "journal/2020-02-01/1"
  @scene "scenes/2020-02-01/1"
  @common [%{"kind" => "common_room"}]
  @path "wiki/garden.md"

  setup do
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

  defp build(c, text \\ "garden") do
    base = Kumbukumbu.ranked_index(c.id, c.turn.session_key, nil)
    Recall.build(c.turn, c.slug, text, base, [])
  end

  defp run(c, name, args) do
    {text, turn} =
      Tools.execute(name, Jason.encode!(args), Map.put(c.turn, :uses, []), uses: :collect)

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
    refute Enum.any?(facts(c, build(c)), &(&1.target == today))
  end

  test "negative 33 a direct row open also checks current audience", c do
    args = %{"path" => "#{c.slug}:journal/#{@day}/2"}
    assert {text, []} = run(c, "library_read", args)
    assert text =~ "Not done"
    refute text =~ "hidden-row"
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
    refute "scenes/#{day}/1" in targets(build(c))

    corrected =
      Map.merge(args, %{"corrects" => 1, "summary" => "garden windows", "note" => "detail"})

    assert {:ok, %{number: 2}} = Seshat.scene_write(c.id, corrected, c.actor)

    assert [%{scenes: [%{summary: "Garden fence!"}, %{corrects: 1}]}] =
             Seshat.scenes(c.id, day, day)

    assert "scenes/#{day}/2" in targets(build(c, "windows"))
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

    rows = targets(build(c))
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
    refute "wiki/gate" in targets(build(c))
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
    assert [%{target: "wiki/garden", used: 1}] = Kumbukumbu.retrieval({:resident, c.id}, [])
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
    refute "self_letter/1" in targets(build(c))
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

  test "positive 1 a hit beyond the first passage returns the relevant transcript words", c do
    at = Clock.now()
    words = String.duplicate("fève ", 110) <> "nasturtiums in bloom"
    message = %{role: :assistant, content: words, sent_at: at, actor: c.actor}
    :ok = Kumbukumbu.capture(c.id, c.key, "long", at, [message], c.actor)
    index = build(c, "nasturtiums")
    assert targets(index) == ["transcript/#{c.key}/long"]
    assert index.text =~ "nasturtiums in bloom"
    assert index.tokens <= CommonRecall.limits().ranked.tokens
  end

  test "negative 12 cited and lexical evidence have a single canonical return", c do
    index = build(c, "garden #{c.slug}:bookmark/1")
    assert [%{origins: origins}] = Enum.filter(index.common, &(&1.target == "bookmark/1"))
    assert Enum.sort(Enum.map(origins, & &1.origin)) == ["cited", "similarity"]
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
    after_ = build(c)
    assert before.included == [1]
    assert Enum.sort(Enum.take(targets(after_), 8)) == Enum.sort(expected(c))
    assert after_.tokens <= CommonRecall.limits().ranked.tokens

    IO.puts(
      "garden baseline #{length(before.included)} hits #{before.tokens} tokens, common #{length(after_.common)} hits #{after_.tokens} tokens"
    )
  end

  test "negative 30 sealed sources leave no near miss, count or route", c do
    index = build(c)
    refute Jason.encode!(index.common ++ index.near_misses) =~ "letter/2"
    refute index.text =~ "hidden-letter"
  end

  test "negative 33 mixed journal rows retain independent labels", c do
    index = build(c)
    assert index.text =~ "garden water"
    refute index.text =~ "hidden-row"
    refute Jason.encode!(facts(c, index)) =~ "journal/#{@day}/2"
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
      :ok = Kumbukumbu.Store.put_vectors([row])
      assert [%{number: 1}] = Kumbukumbu.Store.admitted_vectors(vector, [1], model, 1)
      assert [] = Kumbukumbu.Store.admitted_vectors(vector, [], model, 1)
      assert [] = Kumbukumbu.Store.admitted_vectors(vector, [1], "different", 1)
      :ok = Kumbukumbu.Store.put_vectors([%{row | text: "old words"}])
      assert [] = Kumbukumbu.Store.admitted_vectors(vector, [1], model, 1)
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
    refute "journal/#{@day}/2" in targets(build(c))
  end

  test "negative 37 denied metadata stays out of serialized evidence and counts", c do
    uses = facts(c, build(c))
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
    denied = Map.put(c.turn, :audience, Kumbukumbu.audience("publication", "ungranted"))
    index = build(%{c | turn: denied})
    assert index.common == []
    assert index.near_misses == []
    assert index.scored == []

    for target <- all do
      assert {:ok, _} = Seshat.follow(c.actor, "#{c.slug}:#{target}", [])
    end

    listed = Enum.map_join(all, " ", &"#{c.slug}:#{&1}")
    used = Uses.from_reply(listed, c.slug)
    assert MapSet.new(used, & &1.target) == all

    :ok =
      Kumbukumbu.record_retrieval(
        c.id,
        c.key,
        c.turn.turn_ref,
        facts(c, build(c)) ++ used,
        c.actor
      )

    call = Jason.encode!(%{used: MapSet.to_list(all)})
    answer = Tools.run("memory_feedback", call, %{c.turn | session_key: c.key})
    assert answer =~ "Noted"
    refute answer =~ "Refused"
    counts = Kumbukumbu.retrieval({:resident, c.id}, [])
    assert MapSet.new(counts, & &1.target) == all
    assert Enum.all?(counts, &(&1.returned == 1 and &1.used == 1))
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
    refute "habit/1" in targets(build(c))
    refute "seed/1" in targets(build(c))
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
    {:ok, "portraits"} =
      Seshat.define_kind(c.id, %{"kind" => "portraits"}, nil, Actor.new(:witness, c.witness))

    path = "portraits/jo.md"
    {:ok, 1} = Ethos.plant_seed(c.id, "garden", c.actor)

    :ok =
      Ethos.graduate_seed(c.id, 1, "portrait", path, "asked", c.actor, %{
        door: "witness",
        turn: "origin"
      })

    assert [%{state: "graduated", graduated_to_id: ^path}] = Ethos.seeds(c.id)
    {:ok, _} = Seshat.write(c.id, path, "garden Jo #{c.slug}:#{@scene}", c.actor)
    {:ok, _} = Seshat.classify(c.id, path, nil, nil, "common", c.actor)
    doc = Enum.find(build(c).common, &(&1.target == "portraits/jo"))
    assert %{origin: "authored", target: @scene, path: []} in doc.origins
    assert %{origin: "people", person: "Jo", source: @scene, path: []} in doc.origins
    {:ok, _} = Seshat.archive(c.id, path, "history", c.actor)
    refute "portraits/jo" in targets(build(c))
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
    fresh = Kumbukumbu.Store.count_uses(Enum.map(raw, &Map.put(&1, :at, Clock.now())))
    live = Kumbukumbu.retrieval({:resident, c.id}, [])
    assert Enum.sort(live) == Enum.sort(fresh)
    assert Enum.all?(live, &match?(%{carried: 1, considered: 0, returned: 0, used: 0}, &1))
  end

  test "positive 34 lexical selection and deliberate reads need no semantic leg", c do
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
    assert "scratch/note" in targets(build(c))
    assert :ok = Seshat.remove(c.id, "scratch/note.md", c.actor)
    refute build(c).text =~ "garden draft"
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
end
