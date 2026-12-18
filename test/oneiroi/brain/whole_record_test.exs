defmodule Oneiroi.Brain.WholeRecordTest do
  use Oneiroi.DataCase, async: true
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Recall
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
  end

  test "positive 3 rendered day reads delivered row alone and today carries", c do
    assert [%{target: @row, stage: "read"}] =
             Uses.from_call(
               "library_read",
               %{"path" => "journal/#{@day}.md"},
               "- (1) garden water",
               c.slug
             )

    assert [%{stage: "carried"}] =
             Uses.from_injections([%{label: "journal", source_refs: [@row]}])
  end

  test "negative 33 a direct row open also checks current audience", c do
    args = %{"path" => "#{c.slug}:journal/#{@day}/2"}
    text = Tools.run("library_read", Jason.encode!(args), c.turn)
    assert text =~ "Not done"
    refute text =~ "hidden-row"
    assert Uses.from_call("library_read", args, text, c.slug) == []
  end

  test "positive 4 opening a scene does not read the covered turn", c do
    assert build(c).text =~ "origin–origin"
    args = %{"path" => "#{c.slug}:#{@scene}"}
    text = Tools.run("library_read", Jason.encode!(args), c.turn)
    assert text =~ "garden light"
    assert [%{stage: "read", target: @scene}] = Uses.from_call("library_read", args, text, c.slug)

    assert [%{stage: "read", target: "transcript/s/origin"}] =
             Uses.from_call(
               "transcript_read",
               %{"session" => "s"},
               "[origin] user, today: garden",
               c.slug
             )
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
  end

  test "positive 7 a move keeps the document lineage and follows the current path", c do
    {:ok, %{document: doc}} = Seshat.document(c.id, @path)
    {:ok, _} = Seshat.move(c.id, @path, "wiki/gate.md", c.actor)
    {:ok, %{document: moved}} = Seshat.document(c.id, "wiki/gate.md")
    assert moved.lineage == doc.lineage
    refute "wiki/garden" in targets(build(c))
  end

  test "positive 8 letter body opens separately from a waiting notice", c do
    assert "letter/1" in targets(build(c))

    assert [%{target: "letter/1", stage: "read"}] =
             Uses.from_call("letter_list", %{"number" => 1}, "#1 from A:\ngarden gate", c.slug)

    assert [] == Uses.from_injections([%{label: "letters", source_refs: ["letter/1"]}])
  end

  test "negative 12 cited and lexical evidence have a single canonical return", c do
    index = build(c, "garden #{c.slug}:bookmark/1")
    assert [%{origins: origins}] = Enum.filter(index.common, &(&1.target == "bookmark/1"))
    assert Enum.sort(Enum.map(origins, & &1.origin)) == ["cited", "similarity"]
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

  test "negative 36 classification changes invalidate prior candidates immediately", c do
    assert @row in targets(build(c))

    Scope.resident(c.id, fn ->
      row = Repo.get_by!(JournalEntry, day: @day, number: 1)

      Repo.update!(
        Ecto.Changeset.change(row, labels: [%{"person" => "person", "domain" => "other"}])
      )
    end)

    refute @row in targets(build(c))
  end

  test "negative 37 denied metadata stays out of serialized evidence and counts", c do
    uses = facts(c, build(c))
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "check", uses, c.actor)
    rows = Kumbukumbu.retrieval({:account, c.witness}, [])
    refute Jason.encode!(rows) =~ "letter/2"
    assert Enum.any?(rows, &(&1.target == "letter/1"))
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

    uses =
      Uses.from_injections([%{label: "character", source_refs: ["habit/1", "seed/1", "habit/1"]}])

    assert for(%{stage: "returned", target: t} <- uses, do: t) == ["habit/1", "seed/1"]
    refute "habit/1" in targets(build(c))
    refute "seed/1" in targets(build(c))
    assert :ok = Ethos.wilt_seed(c.id, 1, c.actor)
    assert [%{stance: "keep"}] = Ethos.habits(c.id)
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
    assert :ok = Seshat.remove(c.id, "scratch/note.md", c.actor)
    refute build(c).text =~ "garden draft"
  end

  test "positive 44 workspace alias keeps one source, score and shared measurement", c do
    origin = %{origin: "workspace", target: @row, alias: "snapshot/1", path: []}
    with_alias = build(%{c | turn: Map.put(c.turn, :recall_origins, [origin])})
    assert targets(build(c)) == targets(with_alias)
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
