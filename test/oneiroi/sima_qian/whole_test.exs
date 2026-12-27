defmodule Oneiroi.SimaQian.WholeTest do
  @moduledoc """
  A rebuild restores the whole resident (sima-qian#20): every stream
  that is the resident's is exported, merged in the order it was
  written, and replayed into a new resident in that order, so the copy
  re-exports line for line and reads back the same transcripts,
  bookmarks, judgement, journal, figures and spend. Rebuilding beside
  the source in one store leaves the source's own export untouched,
  which is the guard on every projector writing only its own resident's
  rows (sima-qian#21).
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.RecallInventory
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.HuginnMuninn
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Rebuild
  alias Oneiroi.Sunna

  setup do
    a = Fixtures.account!()
    b = Fixtures.account!()
    r = Fixtures.resident!(a)
    actor = Actor.new(:witness, a.id)
    brain = Actor.new(:resident, r.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", actor)
    Model.clear()
    bare = Path.join(System.tmp_dir!(), "oneiroi-whole-#{System.unique_integer([:positive])}")
    out = Path.join(System.tmp_dir!(), "oneiroi-whole-out-#{System.unique_integer([:positive])}")
    src = Path.join(System.tmp_dir!(), "oneiroi-whole-src-#{System.unique_integer([:positive])}")
    :ok = Git.init_bare(bare)
    on_exit(fn -> Enum.each([Backup.dir(r.id), bare, out, src], &File.rm_rf!/1) end)
    on_exit(fn -> Model.clear(for: r.id) end)
    {:ok, a: a, b: b, r: r, actor: actor, brain: brain, bare: bare, out: out, src: src}
  end

  defp lines(dir) do
    [dir, "records", "events", "*.jsonl"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.flat_map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
  end

  # A life across the streams: a turn (the conversation and the
  # ledger), a bookmark and a tag (memory), a position and a prediction
  # (judgement), a journal entry (the journal and the schedule's day), a
  # check-in (the schedule), a counter (the audits) and a document (the
  # library).
  defp live!(ctx) do
    id = ctx.r.id
    {:ok, key} = Kumbukumbu.main_session(id, ctx.a.id, ctx.actor)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, key, "shall we bake?", ctx.actor)

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        id,
        %{session_key: key, anchor_ref: ref, line: "the first bake", summary: "We baked."},
        ctx.brain
      )

    :ok = Kumbukumbu.create_tag(id, "bread", ctx.actor)
    :ok = Kumbukumbu.apply_tag(id, "bread", "bookmark", n, ctx.actor)
    {:ok, _} = Eunomia.take_position(id, "Rye first.", %{session_key: key}, ctx.brain)

    {:ok, _} =
      Eunomia.log_prediction(id, "It rises.", ~U[2026-11-01 00:00:00Z], %{}, ctx.brain)

    {:ok, _} = Seshat.journal_add(id, nil, "note", "Baked rye.", ctx.brain)
    {:ok, _} = Sunna.set_checkin(id, "morning", "morning", "09:00", ctx.actor)
    :ok = HuginnMuninn.define_counter(id, "loaves", "Loaves", ctx.actor)
    :ok = HuginnMuninn.increment(id, "loaves", 2, "two", ctx.actor)
    {:ok, _} = Seshat.write(id, "writing/rye.md", "# Rye\n\nSlow.", ctx.brain)
    key
  end

  test "every stream comes back: the copy re-exports line for line and reads back the same life, and the source is untouched",
       ctx do
    key = live!(ctx)
    id = ctx.r.id

    # And a regression run whose card keeps a trace (eunomia#31): the
    # trial calls a read and a write with words unique to it. The stream
    # is sealed (eunomia#9), so none of it may come back.
    unique = "sandpiper-" <> Integer.to_string(System.unique_integer([:positive]))
    test_texts = %{prompt: "Say #{unique}.", passes_if: "says it", fails_if: "does not"}
    {:ok, 1} = Eunomia.write_test(id, test_texts, ctx.actor)

    Oneiroi.ToolCallFixture.calls(
      [
        %{name: "transcript_search", arguments: %{q: "bake"}},
        %{name: "bookmark_add", arguments: %{line: unique, summary: unique}}
      ],
      "I say #{unique}.",
      for: id
    )

    {:ok, run} = Eunomia.run(id, ["m1"], :all, ctx.actor)

    drain(:eunomia_regression)

    assert {:ok, _, [%{trace: [%{"kind" => "read"}, %{"kind" => "mocked"} = write]}], _} =
             Eunomia.run_detail(id, run)

    assert write["arguments"] =~ unique

    :ok = SimaQian.set_remote(id, ctx.bare, nil, ctx.actor)
    Clock.Fake.advance(120)
    {:ok, _} = SimaQian.backup(id, ctx.actor)
    source = lines(Backup.dir(id))

    names = source |> Enum.map(&Jason.decode!(&1)["stream"]) |> Enum.uniq()

    # In the order written, across streams: the resident before anything
    # of hers, the turn before the bookmark on it.
    types = Enum.map(source, &Jason.decode!(&1)["type"])
    assert hd(types) == "Oneiroi.AgathosDaimon.Events.ResidentCreated"

    assert Enum.find_index(types, &(&1 == "Oneiroi.Kumbukumbu.Events.TurnCaptured")) <
             Enum.find_index(types, &String.ends_with?(&1, "BookmarkAdded"))

    for name <- ~w(resident conversation memory judgement journal schedule audits library ledger) do
      assert Enum.any?(names, &(Export.prefix(&1) == name)),
             "no #{name} line in #{inspect(names)}"
    end

    assert ("conversation-" <> key) in names
    refute Enum.any?(names, &(Export.prefix(&1) in ["honcho", "regression", "account"]))
    refute Enum.any?(source, &(&1 =~ id))
    refute Enum.any?(source, &(&1 =~ unique))
    refute Enum.any?(source, &(&1 =~ "AnswerRecorded"))

    importer = Actor.new(:witness, ctx.b.id)
    assert {:ok, %{id: copy}} = SimaQian.rebuild(ctx.bare, ctx.b.id, importer)
    on_exit(fn -> File.rm_rf!(Backup.dir(copy)) end)

    # The source, exported again after the copy replayed beside it, is
    # what it was: no replayed event wrote the source's rows.
    Clock.Fake.advance(120)
    {:ok, _} = Export.write(id, ctx.src)
    assert lines(ctx.src) == source

    # The copy re-exports the source's lines, then its own.
    {:ok, _} = Export.write(copy, ctx.out)
    rebuilt = lines(ctx.out)
    assert Enum.take(rebuilt, length(source)) == source

    assert rebuilt |> Enum.drop(length(source)) |> Enum.map(&Jason.decode!(&1)["type"]) == [
             "Oneiroi.AgathosDaimon.Events.Imported",
             "Oneiroi.AgathosDaimon.Events.CustodyTransferred"
           ]

    # And renders the same reading copies (sima-qian#41): they come from
    # the lines alone, and the copy's lines are the source's.
    copies = fn dir ->
      for path <-
            Path.wildcard(Path.join(dir, "records/conversations/*.md")) ++
              Path.wildcard(Path.join(dir, "records/bookmarks.md")),
          into: %{},
          do: {Path.relative_to(path, dir), File.read!(path)}
    end

    assert Map.keys(copies.(ctx.src)) == [
             "records/bookmarks.md",
             "records/conversations/2026-10-26.md"
           ]

    assert copies.(ctx.out) == copies.(ctx.src)

    # And reads back the same life.
    said = fn rid -> {:ok, _, _ms} = Kumbukumbu.transcript({:resident, rid}, key) end

    assert Enum.map(said.(copy) |> elem(2), & &1.content) ==
             Enum.map(said.(id) |> elem(2), & &1.content)

    assert [%{line: "the first bake", tags: ["bread"]}] = Kumbukumbu.bookmarks(copy)
    assert [%{statement: "Rye first."}] = Eunomia.positions(copy)
    assert %{open: [%{statement: "It rises."}]} = Eunomia.predictions(copy)
    assert %{entries: [%{text: "Baked rye."}]} = Seshat.journal_day(copy, Sunna.today(id).day)

    assert [%{key: "loaves", value: 2}] =
             HuginnMuninn.figures(copy) |> Enum.filter(&(&1.key == "loaves"))

    assert Enum.any?(Seshat.documents(copy), &(&1.path == "writing/rye.md"))

    # The run, its cards and their traces stayed behind, and so did its
    # bill: regression spend is the witness's view alone (nisaba#4), so
    # a rebuild restores everything else of the spend and none of that.
    assert [] = Eunomia.runs(copy)
    assert [] = Eunomia.tests(copy)

    spend = fn rid ->
      rid
      |> Oneiroi.Nisaba.spend(:witness, :purpose, ~U[2026-01-01 00:00:00Z])
      |> Enum.reject(&(&1.key == "regression"))
    end

    assert spend.(copy) == spend.(id)
  end

  test "a line naming a stream the export never carries is refused before anything is written" do
    id = Ecto.UUID.generate()

    line = %{
      "sequence" => 1,
      "stream" => "account",
      "type" => "Oneiroi.Gaia.Events.AccountCreated",
      "version" => 1,
      "at" => "2026-10-26T12:00:00Z",
      "actor" => %{"kind" => "platform", "id" => nil, "model" => nil},
      "data" => %{"id" => "$self"}
    }

    assert {:error, %Error{kind: :sima_qian_stream_refused, details: [stream: "account"]}} =
             Rebuild.append(id, [line])

    assert {:error, :stream_not_found} = Oneiroi.EventStore.read_stream_forward("account-" <> id)
  end

  test "every router's stream is exported or excluded with its reason, and neither list names a stream no router writes" do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)

    prefixes =
      for m <- modules,
          Code.ensure_loaded?(m) and function_exported?(m, :__stream_prefix__, 0),
          into: MapSet.new(),
          do: String.trim_trailing(m.__stream_prefix__(), "-")

    exported = MapSet.new(Export.streams())
    excluded = MapSet.new(Map.keys(Export.not_exported()))

    assert MapSet.disjoint?(exported, excluded)
    assert MapSet.union(exported, excluded) == prefixes

    # The sealed streams stay on the excluded side by name: the regression
    # stream carries every card and its trace (eunomia#9, #31), and its
    # events' own `export: false` must not be the only thing keeping them.
    assert "regression" in excluded
  end

  # kumbukumbu#258: a sealed turn that failed has no message to carry
  # its seal; its failure does, and a rebuild keeps it.
  test "a failed sealed turn stays sealed to the witness after a rebuild", ctx do
    id = ctx.r.id
    {:ok, key} = Kumbukumbu.main_session(id, ctx.a.id, ctx.actor)
    Model.script(fn _request -> {:error, {:transport, :closed}} end)

    {:error, _} =
      Turn.Run.run(id, key, "a sealed letter's wake", Actor.platform(),
        as: :note,
        sealed: ["resident:#{id}"],
        turn_ref: "t-sealed-failed"
      )

    sealed = %{state: :sealed, message: "This turn is sealed."}
    assert {:ok, ^sealed} = Brain.tool_calls({:account, ctx.a.id}, id, "t-sealed-failed")

    :ok = SimaQian.set_remote(id, ctx.bare, nil, ctx.actor)
    Clock.Fake.advance(120)
    {:ok, _} = SimaQian.backup(id, ctx.actor)

    assert {:ok, %{id: copy}} =
             SimaQian.rebuild(ctx.bare, ctx.b.id, Actor.new(:witness, ctx.b.id))

    on_exit(fn -> File.rm_rf!(Backup.dir(copy)) end)

    # Read by the copy's own witness, whoever the rebuild keyed it to.
    [%{account_id: witness}] = Kumbukumbu.failures({:resident, copy})

    assert {:ok, ^sealed} =
             Brain.tool_calls({:account, witness}, copy, "t-sealed-failed")

    assert {:ok, %{state: :open}} =
             Brain.tool_calls({:resident, copy}, copy, "t-sealed-failed")
  end

  @tag :export_recall
  test "positive 40 fresh custody rebuild preserves mixed facts, counts and source histories",
       ctx do
    # Seven records cited, in the room they had before the splat set its
    # anchors to six (kumbukumbu/retrieval#12): this rebuild measures the
    # facts, not K.
    configure(%{
      {:kumbukumbu, :common_memory_lines} => 8,
      {:kumbukumbu, :common_memory_tokens} => 1500
    })

    id = ctx.r.id
    {:ok, key} = Kumbukumbu.main_session(id, ctx.a.id, ctx.actor)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        "origin",
        at,
        [%{role: :user, content: "garden water", sent_at: at, actor: ctx.actor}],
        ctx.brain
      )

    origin = %{session_key: key, anchor_ref: "origin", turn_ref: "origin"}
    {:ok, _} = Oneiroi.AgathosDaimon.write_self_letter(id, "tomorrow", ctx.brain)

    {:ok, _} =
      Eunomia.log_prediction(id, "it will rain", ~U[2026-11-01 00:00:00Z], origin, ctx.brain)

    {:ok, _} =
      Sunna.set_date(
        id,
        nil,
        %{title: "autumn", on: ~U[2026-11-05 14:00:00Z], kind: "deadline"},
        ctx.actor
      )

    :ok = HuginnMuninn.define_counter(id, "flowers", "Flowers", ctx.actor)
    :ok = HuginnMuninn.increment(id, "flowers", 2, "today", ctx.brain)

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        id,
        Map.merge(origin, %{line: "garden soil", summary: "garden soil"}),
        ctx.brain
      )

    {:ok, 1} = Eunomia.take_position(id, "garden beds", origin, ctx.brain)
    {:ok, 2} = Eunomia.replace_position(id, 1, "garden plots", origin, ctx.brain)
    day = "2020-01-02"
    {:ok, _} = Seshat.journal_add(id, day, "note", "garden lights", ctx.brain)

    {:ok, _} =
      Seshat.scene_write(
        id,
        %{
          "day" => day,
          "title" => "garden",
          "from_turn" => "origin",
          "to_turn" => "origin",
          "summary" => "garden path"
        },
        ctx.brain
      )

    {:ok, _} = Kumbukumbu.letter_to_session(id, key, "garden gate", Actor.platform())
    {:ok, _} = Seshat.write(id, "wiki/start.md", "garden rose", ctx.brain)
    {:ok, _} = Seshat.move(id, "wiki/start.md", "wiki/rose.md", ctx.brain)
    {:ok, _} = Seshat.classify(id, "wiki/rose.md", nil, nil, "common", ctx.brain)
    :ok = Oneiroi.AgathosDaimon.set_state_line(id, "where", "garden", ctx.brain)
    :ok = Oneiroi.AgathosDaimon.clear_state_line(id, "where", ctx.brain)
    :ok = Oneiroi.AgathosDaimon.set_state_line(id, "now", "outside", ctx.brain)
    {:ok, 1} = Ethos.make_commitment(id, "witness", "water", ctx.brain)
    :ok = Ethos.keep_commitment(id, 1, "done", ctx.brain)
    attrs = %{name: "watering", trigger: %{"words" => ["garden"]}, stance: "keep"}
    {:ok, 1} = Ethos.define_habit(id, attrs, ctx.brain)
    {:ok, _} = Ethos.revise_habit(id, 1, %{name: "watering daily"}, ctx.brain)
    {:ok, 1} = Ethos.plant_seed(id, "garden", ctx.brain)
    :ok = Ethos.wilt_seed(id, 1, ctx.brain)
    {:ok, 2} = Ethos.plant_seed(id, "portrait", ctx.brain)
    {:ok, "portraits"} = Seshat.define_kind(id, %{"kind" => "portraits"}, nil, ctx.actor)

    {:ok, _} = Seshat.write(id, "portraits/rose.md", "Rose", ctx.brain)
    {[rose], _} = NounBook.read(id, :resident)
    :ok = Ethos.graduate_seed(id, 2, "portrait", rose.noun, "asked", ctx.brain)
    {:ok, _} = Seshat.journal_add(id, day, "todo", "water", ctx.brain)
    :ok = Seshat.journal_done(id, day, 2, ctx.brain)
    {:ok, _} = Seshat.write(id, "scratch/draft.md", "garden draft", ctx.brain)
    :ok = Seshat.remove(id, "scratch/draft.md", ctx.brain)
    {:ok, _} = Seshat.write(id, "wiki/old.md", "garden old", ctx.brain)
    {:ok, _} = Seshat.archive(id, "wiki/old.md", "finished", ctx.brain)
    turn = %{resident_id: id, session_key: "receiving", slug: ctx.r.slug}
    [%{number: letter}] = Kumbukumbu.letters(id)
    words = cited(ctx.r.slug, key, day, letter)
    index = Recall.assemble(turn, ctx.r.slug, words, nil, [])
    assert length(index.common) == 7
    [section] = Index.sections(turn, %{index: index})
    uses = Uses.from_injections([Map.put(section.injection, :label, "index")])
    :ok = Kumbukumbu.record_retrieval(id, key, "origin", uses, ctx.brain)
    :ok = Kumbukumbu.record_retrieval(id, key, "origin", uses, ctx.brain)
    before = inventory(id, key, day)

    for kind <-
          ~w(bookmark journal scenes position letter self_letter wiki portraits state commitment habit seed prediction date figure) do
      assert Enum.any?(before.inventory.sources, fn {{name, _}, count} ->
               name == kind and count > 0
             end),
             kind
    end

    :ok = SimaQian.set_remote(id, ctx.bare, nil, ctx.actor)
    Clock.Fake.advance(120)
    {:ok, _} = SimaQian.backup(id, ctx.actor)

    if dir = System.get_env("ONEIROI_TEST_HANDOFF") do
      File.cp_r!(ctx.bare, Path.join(dir, "source"))

      manifest =
        {key, day, ctx.r.slug, Map.new(before, fn {k, v} -> {k, signature(v)} end),
         signature(index.common), words}

      File.write!(Path.join(dir, "manifest"), Jason.encode!(manifest |> Tuple.to_list()))
    end

    assert {:ok, %{id: copy}} =
             SimaQian.rebuild(ctx.bare, ctx.b.id, Actor.new(:witness, ctx.b.id))

    on_exit(fn -> File.rm_rf!(Backup.dir(copy)) end)
    # Rebuild replays the log. Restore the companion repository from the
    # same local backup, without carrying any library index or vector.
    :ok = Git.clone(ctx.bare, Path.expand(Backup.dir(copy)))
    assert {[^rose], []} = NounBook.read(copy, :resident)
    after_copy = inventory(copy, key, day)
    for {name, bytes} <- before, do: assert(Map.fetch!(after_copy, name) == bytes)

    restored =
      Recall.assemble(%{turn | resident_id: copy}, ctx.r.slug, words, nil, [])

    assert restored.common == index.common
    assert inventory(id, key, day) == before
  end

  # Each mix test invocation creates a new database. Only the bare backup
  # and digests cross the process boundary (test/whole_record_handoff.sh).
  if System.get_env("ONEIROI_TEST_HANDOFF") do
    @tag :import_recall
    test "positive 40 independent installation imports without the source store", ctx do
      dir = System.fetch_env!("ONEIROI_TEST_HANDOFF")

      [key, day, slug, expected, selection, words] =
        Path.join(dir, "manifest") |> File.read!() |> Jason.decode!()

      url = "file://" <> Path.join(dir, "source")
      assert {:ok, %{id: id}} = SimaQian.import_resident(url, %{}, ctx.a.id, ctx.actor)
      on_exit(fn -> File.rm_rf!(Backup.dir(id)) end)

      for _ <- 1..2 do
        actual = inventory(id, key, day)

        for {name, value} <- actual,
            do: assert(signature(value) == expected[to_string(name)], "changed #{name}")

        turn = %{resident_id: id, session_key: "receiving", slug: slug}
        assert signature(Recall.assemble(turn, slug, words, nil, []).common) == selection
      end
    end
  end

  # Default context matches no words (kumbukumbu#236): the turn cites
  # one record of each of the seven common families.
  defp cited(slug, key, day, letter) do
    ~w(bookmark/1 position/2 journal/#{day}/1 scenes/#{day}/1 letter/#{letter} wiki/rose transcript/#{key}/origin)
    |> Enum.map_join(" ", &"#{slug}:#{&1}")
  end

  defp signature(value),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic])) |> Base.encode16()

  defp inventory(id, key, day) do
    {:ok, _, messages} = Kumbukumbu.transcript({:resident, id}, key)
    {:ok, view} = Kumbukumbu.turn_learning({:resident, id}, id, "origin")

    %{
      inventory: RecallInventory.resident(id),
      facts: Enum.sort(view.facts),
      counts: Enum.sort(Kumbukumbu.retrieval({:resident, id}, [])),
      turns: Enum.map(messages, & &1.content),
      bookmarks: Enum.map(Kumbukumbu.bookmarks(id), & &1.line),
      letters: Enum.map(Kumbukumbu.letters(id), & &1.text),
      state: Enum.map(Oneiroi.AgathosDaimon.state_lines(id), & &1.text),
      positions: Enum.map(Eunomia.positions(id), &{&1.statement, &1.replaced_by}),
      commitments: Enum.map(Ethos.commitments(id), &{&1.number, &1.state, &1.note}),
      habits: Enum.map(Ethos.habits(id), &{&1.name, &1.stance, &1.revisions}),
      seeds: Enum.map(Ethos.seeds(id), &{&1.state, &1.graduated_to_id}),
      journal: Enum.map(Seshat.journal_day(id, day).entries, &{&1.text, &1.done_at}),
      scenes: for(d <- Seshat.scenes(id, day, day), s <- d.scenes, do: s.summary),
      documents:
        for d <- Seshat.documents(id), is_nil(d.missing_at) do
          {:ok, %{content: bytes}} = Seshat.document(id, d.path)
          {d.path, bytes, d.lineage}
        end
    }
  end
end
