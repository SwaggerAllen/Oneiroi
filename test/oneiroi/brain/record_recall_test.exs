defmodule Oneiroi.Brain.RecordRecallTest do
  # Journal rows, scenes, positions, open letters and noun parts reached
  # by meaning (kumbukumbu#236, kumbukumbu/retrieval#4).
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]
  import Oneiroi.StatementBudget

  alias Oneiroi.{Actor, Config, Eunomia, Fixtures, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.RecallInventory
  alias Oneiroi.Brain.Plugins.RecordChunkWorker
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.RecordChunk
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay

  @common [%{"kind" => "common_room"}]
  @day "2020-02-01"
  @job Actor.new(:job, "brain_record_chunks")

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    actor = Actor.new(:resident, r.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok, private} =
      Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], actor, private: true)

    for {ref, words} <- [{"start", "hello there"}, {"hush", "quiet words"}] do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, nil, w)
      at = Clock.now()
      message = %{role: :user, content: words, sent_at: at, actor: w}
      :ok = Kumbukumbu.capture(r.id, key, ref, at, [message], actor)
    end

    at = Clock.now()

    Scope.resident(r.id, fn ->
      # A sealed turn: a scene over it inherits the seal (janus/preparation#5).
      Repo.update_all(from(m in Message, where: m.turn_ref == "hush"), set: [sealed: true])

      Repo.insert!(%JournalEntry{
        resident_id: r.id,
        day: @day,
        number: 1,
        kind: "note",
        at: at,
        text: "lanterns over the harbour",
        labels: @common
      })

      Repo.insert!(%JournalEntry{
        resident_id: r.id,
        day: @day,
        number: 2,
        kind: "note",
        at: at,
        text: "whispered confession upstairs",
        session_key: private,
        labels: @common
      })

      Repo.insert!(%SceneDay{resident_id: r.id, day: @day})

      for {n, summary, turn} <- [
            {1, "orchard apples at dusk", "start"},
            {2, "midnight bells ringing", "hush"}
          ] do
        Repo.insert!(%Scene{
          resident_id: r.id,
          day: @day,
          number: n,
          kind: "scene",
          at: at,
          summary: summary,
          from_turn: turn,
          to_turn: turn,
          people: []
        })
      end

      for {n, text, sealed} <- [
            {1, "violin strings snapped", false},
            {2, "glacier expedition plans", true}
          ] do
        Repo.insert!(%HouseLetter{
          resident_id: r.id,
          number: n,
          from_name: "A",
          to_name: "B",
          text: text,
          sealed: sealed,
          labels: @common,
          sent_at: at
        })
      end
    end)

    {:ok, 1} =
      Eunomia.take_position(
        r.id,
        "kindness is a discipline",
        %{session_key: key, turn_ref: "start"},
        actor
      )

    source = "transcript/#{key}/start"

    noun =
      noun!(r.id, actor, %{
        "op" => "create",
        "text" => "Marta",
        "kind" => "person",
        "source" => source
      })

    observation =
      noun!(r.id, actor, %{
        "op" => "observe",
        "noun" => noun,
        "text" => "cello on sundays",
        "source" => source
      })

    alias_ =
      noun!(r.id, actor, %{
        "op" => "alias",
        "noun" => noun,
        "text" => "bluebell meadow",
        "source" => source
      })

    {:ok,
     id: r.id,
     slug: r.slug,
     actor: actor,
     w: w,
     key: key,
     observation: observation,
     alias: alias_,
     turn: %{
       resident_id: r.id,
       slug: r.slug,
       resident: actor,
       session_key: "receiving",
       turn_ref: "now"
     }}
  end

  defp noun!(id, actor, args) do
    assert {:ok, [row | _]} = Nouns.write(id, args, actor)
    row["id"]
  end

  defp refresh(c), do: RecordChunks.refresh(c.id, Recall.embeddable(c.id), @job)

  defp vector(words) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    {:ok, %{vectors: [v]}} = Fake.embed(model, [words], "sk-or-test")
    v
  end

  # A paragraph that shares no word with the record: only its vector, the
  # record's own words embedded, is near it.
  defp assemble(c, words, turn \\ nil),
    do:
      Recall.assemble(turn || c.turn, c.slug, "", %{queries: [{"unrelated", vector(words)}]}, [])

  defp targets(index), do: Enum.map(index.common, & &1.target)

  defp chunked_refs(c) do
    Scope.resident(c.id, fn -> Repo.all(from(r in RecordChunk, distinct: true, select: r.ref)) end)
  end

  defp expected(c),
    do: [
      {"journal/#{@day}/1", "lanterns over the harbour"},
      {"scenes/#{@day}/1", "orchard apples at dusk"},
      {"position/1", "kindness is a discipline"},
      {"letter/1", "violin strings snapped"},
      {c.observation, "cello on sundays"}
    ]

  test "each kind is reached by a paragraph's meaning alone, once its chunks are in", c do
    for {target, words} <- expected(c), do: refute(target in targets(assemble(c, words)))

    assert {:ok, %{records: records, more: false, removed: 0}} = refresh(c)
    assert records == length(Recall.embeddable(c.id))
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    inventory = RecallInventory.resident(c.id).record_chunks
    assert {"letter", model, 1} in inventory and {"journal", model, 1} in inventory

    for {target, words} <- expected(c) do
      index = assemble(c, words)
      assert [%{target: ^target, pairs: [pair | _]}] = index.common
      assert pair.version == %{record: target, digest: pair.version.digest}
      assert pair.similarity > 0.5
      assert index.semantic
      assert index.text =~ words
      refute index.text =~ "chunk"
    end
  end

  test "changed words answer only once their chunks are cut again, never with the old ones", c do
    {:ok, _} = refresh(c)

    Scope.resident(c.id, fn ->
      Repo.update_all(from(l in HouseLetter, where: l.number == 1),
        set: [text: "piano tuning tomorrow"]
      )
    end)

    refute "letter/1" in targets(assemble(c, "violin strings snapped"))
    refute "letter/1" in targets(assemble(c, "piano tuning tomorrow"))
    assert {:ok, %{records: 1, more: false}} = refresh(c)
    assert "letter/1" in targets(assemble(c, "piano tuning tomorrow"))
    refute "letter/1" in targets(assemble(c, "violin strings snapped"))
  end

  test "a vector never admits what the record's admission refuses", c do
    {:ok, _} = refresh(c)
    refs = chunked_refs(c)

    refused = [
      {"letter/2", "glacier expedition plans"},
      {"journal/#{@day}/2", "note — whispered confession upstairs"},
      {"scenes/#{@day}/2", "midnight bells ringing"}
    ]

    # A sealed letter, a private session's row and a scene over a sealed
    # turn are never sent to the provider.
    for {target, _} <- refused, do: refute(target in refs)

    # Chunks forged for them at their words still admit nothing: the
    # query reads only the records admission already let in.
    now = Clock.now()
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    rows =
      for {target, words} <- refused do
        %{
          resident_id: c.id,
          kind: target |> String.split("/") |> hd(),
          ref: target,
          digest: RecordChunks.digest(words),
          ordinal: 0,
          text: words,
          model: model,
          embedding: vector(words),
          at: now
        }
      end

    Scope.resident(c.id, fn -> Repo.insert_all(RecordChunk, rows) end)

    for {target, words} <- refused do
      index = assemble(c, words)
      seen = Jason.encode!(Map.take(index, [:common, :near_misses, :scored, :retrieval_run]))
      refute seen =~ target
      refute index.text =~ words
    end

    # And a sealed record's chunks go at the next refresh.
    assert {:ok, %{removed: 3}} = refresh(c)
    refute Enum.any?(chunked_refs(c), &(&1 in Enum.map(refused, fn {t, _} -> t end)))
  end

  # A record not yet classified has no labels where they are kept (a
  # resident's letter before its classification, a journal row with none
  # of its own, a position whose turn left no messages); it reaches every
  # room, and its candidate carries an empty list, so the index that joins
  # its labels with its corrections' domains builds over it.
  test "an unclassified record is recalled with no labels, and the turn's index builds over it",
       c do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert!(%HouseLetter{
        resident_id: c.id,
        number: 3,
        from_name: "A",
        to_name: "B",
        text: "copper kettle whistling",
        sealed: false,
        labels: nil,
        sent_at: at
      })

      Repo.insert!(%JournalEntry{
        resident_id: c.id,
        day: @day,
        number: 3,
        kind: "note",
        at: at,
        text: "saffron threads drying",
        labels: nil
      })
    end)

    {:ok, 2} =
      Eunomia.take_position(
        c.id,
        "patience outlasts weather",
        %{session_key: c.key, turn_ref: "uncaptured"},
        c.actor
      )

    {:ok, _} = refresh(c)

    for {target, words} <- [
          {"letter/3", "copper kettle whistling"},
          {"journal/#{@day}/3", "saffron threads drying"},
          {"position/2", "patience outlasts weather"}
        ] do
      index = assemble(c, words)
      assert [%{target: ^target, labels: []}] = index.common
      assert [%{ref: ^target, labels: []}] = index.pieces
      assert index.text =~ words
    end
  end

  test "a held noun part is embedded, yet its vector reaches only the hold's report", c do
    turn = %{c.turn | session_key: c.key, turn_ref: "start"}

    report = %{
      "kind" => "handling",
      "reason" => "wrong_alias",
      "subject" => c.alias,
      "account" => "The retrieved identity was incorrect."
    }

    assert {:ok, %{filed: false, preview: p}} = Seshat.memory_report(c.id, report, c.actor, turn)

    assert {:ok, %{filed: true}} =
             Seshat.memory_report(c.id, Map.put(report, "confirm", p.confirm), c.actor, turn)

    {:ok, _} = refresh(c)
    assert c.alias in chunked_refs(c)
    index = assemble(c, "bluebell meadow", turn)
    refute c.alias in targets(index)
    refute index.text =~ "bluebell"
    alias_ = c.alias
    assert [%{"target" => ^alias_}] = index.noun_holds
  end

  test "the refresh calls the provider with no transaction open, and a turn calls none", c do
    # The probe tells a call inside a transaction from one outside it.
    Scope.resident(c.id, fn -> send(self(), {:probe, Repo.in_transaction?()}) end)
    assert_received {:probe, true}

    query = vector("lanterns over the harbour")
    Fake.embed_probe(self())
    assert {:ok, %{records: n}} = refresh(c)
    assert n > 0
    assert_received {:nisaba_fake_embed, false}
    refute_received {:nisaba_fake_embed, true}

    index = Recall.assemble(c.turn, c.slug, "", %{queries: [{"unrelated", query}]}, [])
    assert "journal/#{@day}/1" in targets(index)
    refute_received {:nisaba_fake_embed, _}
  end

  test "the worker backfills in bounded passes, one job each, and is idempotent", c do
    configure(%{{:kumbukumbu, :record_chunk_parts} => 2})
    total = length(Recall.embeddable(c.id))
    assert total > 4

    assert :ok = RecordChunkWorker.run(%{"resident_id" => c.id, "pass" => 0})
    assert length(chunked_refs(c)) == 2
    assert_enqueued(worker: RecordChunkWorker, args: %{"resident_id" => c.id, "pass" => 1})

    drain(:brain_record_chunks, with_recursion: true)
    assert length(chunked_refs(c)) == total

    Fake.embed_probe(self())
    assert {:ok, %{records: 0, chunks: 0, removed: 0, more: false}} = refresh(c)
    refute_received {:nisaba_fake_embed, _}
  end

  test "the tick queues one pass a resident and runs no refresh itself", c do
    assert :ok = RecordChunkWorker.run(%{})
    assert_enqueued(worker: RecordChunkWorker, args: %{"resident_id" => c.id, "pass" => 0})
    assert chunked_refs(c) == []
  end

  test "a pass the provider stops keeps the groups it wrote, and the next takes the rest", c do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      for n <- 10..159 do
        Repo.insert!(%HouseLetter{
          resident_id: c.id,
          number: n,
          from_name: "A",
          to_name: "B",
          text: "word#{n}",
          labels: @common,
          sent_at: at
        })
      end
    end)

    total = length(Recall.embeddable(c.id))
    Fake.embed_fail_after(1, :transport)
    assert {:error, _} = refresh(c)
    written = length(chunked_refs(c))
    assert written == 100
    Fake.clear()
    assert {:ok, %{records: rest, more: false}} = refresh(c)
    assert written + rest == total
  end

  test "the switch off stops the tick and ends a queued pass without reading", c do
    configure(%{{:kumbukumbu, :record_chunks_enabled} => false})
    assert :ok = RecordChunkWorker.run(%{})
    refute_enqueued(worker: RecordChunkWorker)

    {result, n} =
      count_statements(fn -> RecordChunkWorker.run(%{"resident_id" => c.id, "pass" => 0}) end)

    assert {:ok, 0} == {result, n}
    assert chunked_refs(c) == []
  end

  test "a failing pass waits before each retry, and the tick queues no second pass beside it",
       c do
    assert RecordChunkWorker.__opts__()[:max_attempts] == 3
    assert RecordChunkWorker.backoff(%Oban.Job{attempt: 1}) == 600
    assert RecordChunkWorker.backoff(%Oban.Job{attempt: 2}) == 1200

    {:ok, job} = Jobs.enqueue(RecordChunkWorker, %{"resident_id" => c.id, "pass" => 3})

    Scope.platform(fn ->
      Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id), set: [state: "retryable"])
    end)

    assert :ok = RecordChunkWorker.run(%{})
    refute_enqueued(worker: RecordChunkWorker, args: %{"resident_id" => c.id, "pass" => 0})
  end

  test "a pass reads a long history's scenes a bounded batch a statement", c do
    turns =
      for n <- 1..30 do
        ref = "long-#{n}"
        at = Clock.now()
        message = %{role: :user, content: "stone river #{n}", sent_at: at, actor: c.actor}
        :ok = Kumbukumbu.capture(c.id, c.key, ref, at, [message], c.actor)
        ref
      end

    pairs = for {a, i} <- Enum.with_index(turns), b <- Enum.drop(turns, i), do: {a, b}
    pairs = Enum.take(pairs, 300)
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert!(%SceneDay{resident_id: c.id, day: "2020-03-01"})

      for {{a, b}, n} <- Enum.with_index(pairs, 1) do
        Repo.insert!(%Scene{
          resident_id: c.id,
          day: "2020-03-01",
          number: n,
          kind: "scene",
          at: at,
          summary: "a walk by the water #{n}",
          from_turn: a,
          to_turn: b,
          people: []
        })
      end
    end)

    {rows, statements} = statements(fn -> Recall.embeddable(c.id) end)
    assert Enum.count(rows, &(&1.kind == "scenes")) >= 300

    labels = Enum.filter(statements, &(&1 =~ "SELECT DISTINCT r.a, r.b"))
    restated = Enum.filter(statements, &(&1 =~ "WITH wanted AS"))
    # 302 ranges, 250 a statement.
    assert length(labels) == 2
    assert length(restated) == 2
  end

  test "the paragraph passages read are the resident's own, the row policy aside", c do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    other = Fixtures.resident!(a)
    me = Actor.new(:resident, other.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, key} = Kumbukumbu.main_session(other.id, a.id, w)
    at = Clock.now()
    message = %{role: :user, content: "hello there", sent_at: at, actor: w}
    :ok = Kumbukumbu.capture(other.id, key, "theirs", at, [message], me)
    {:ok, _} = Kumbukumbu.refresh_passages(other.id, me)
    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.actor)

    model = Config.fetch!(:kumbukumbu, :embedding_model)
    v = vector("hello there")

    # Under the platform scope the policy lets every row through: only
    # the query's own predicate keeps the other resident's passages out.
    {mine, theirs} =
      Scope.platform(fn ->
        {elem(RetrievalStore.passage_page(c.id, v, model, 50, nil, false), 0),
         elem(RetrievalStore.passage_page(other.id, v, model, 50, nil, false), 0)}
      end)

    assert mine != [] and theirs != []
    assert Enum.all?(mine, &(&1.session == c.key))
    assert Enum.all?(theirs, &(&1.session == key))
  end

  # ---- #485: his statement parts and quoted candidates by meaning ----

  # A goal whose name, aliases and observations share no word with what
  # he said of it: only the part's own words can bring it back.
  defp goal!(c, name),
    do:
      noun!(c.id, c.actor, %{
        "op" => "create",
        "text" => name,
        "kind" => "goal",
        "source" => "transcript/#{c.key}/start"
      })

  defp his_words!(c, ref, words) do
    :ok = Kumbukumbu.tag_domain(c.id, c.key, ref, nil, nil, c.w)
    at = Clock.now()
    message = %{role: :user, content: words, sent_at: at, actor: c.w}
    :ok = Kumbukumbu.capture(c.id, c.key, ref, at, [message], c.actor)
    "transcript/#{c.key}/#{ref}"
  end

  test "his statement part and a live quoted candidate come back by their own words, a dismissed one does not",
       c do
    haven = goal!(c, "Haven")

    assert {:ok, [part]} =
             Nouns.write(
               c.id,
               %{
                 "op" => "state",
                 "noun" => haven,
                 "part" => "done",
                 "text" => "neighbours govern the shared garden"
               },
               c.w
             )

    source = his_words!(c, "said", "The river stays clean every summer.")

    assert {:ok, rows} =
             Nouns.write(
               c.id,
               %{
                 "op" => "create",
                 "text" => "Rivers",
                 "kind" => "goal",
                 "source" => source,
                 "quote" => "The river stays clean every summer."
               },
               c.actor
             )

    cand = Enum.find(rows, &(&1["op"] == "candidate"))
    gone_source = his_words!(c, "gone", "Paint the barn crimson by autumn.")

    assert {:ok, gone_rows} =
             Nouns.write(
               c.id,
               %{
                 "op" => "create",
                 "text" => "Barn",
                 "kind" => "goal",
                 "source" => gone_source,
                 "quote" => "Paint the barn crimson by autumn."
               },
               c.actor
             )

    gone = Enum.find(gone_rows, &(&1["op"] == "candidate"))

    assert {:ok, _} =
             Nouns.write(
               c.id,
               %{"op" => "dismiss", "noun" => gone["noun"], "part" => gone["id"]},
               c.w
             )

    # Her history's rows recorded, as every resident's are once imported:
    # a turn reads the parts some evidence names, never the book whole
    # (seshat/library#2).
    assert :ok = NounBook.import_history(c.id)
    {:ok, _} = refresh(c)
    # Each paragraph considers its nearest chunk alone, so no name of the
    # goal is a hit beside the part and nothing else loads its document.
    configure(%{{:kumbukumbu, :index_considered} => 1})

    for {target, words, origin} <- [
          {part["id"], "neighbours govern the shared garden", "statement"},
          {cand["id"], "The river stays clean every summer.", "candidate"}
        ] do
      index = assemble(c, words)
      assert [%{target: ^target} = row] = index.common
      assert index.text =~ words

      assert Enum.any?(row.origins, &(&1.origin == origin and &1.target == target))
    end

    index = assemble(c, "Paint the barn crimson by autumn.")
    refute gone["id"] in targets(index)
    refute index.text =~ "crimson"
  end
end
