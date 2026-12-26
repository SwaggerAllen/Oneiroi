defmodule Oneiroi.Brain.RecallEvidenceTest do
  # Evidence-first recall (kumbukumbu/retrieval#5, #6): the records some
  # evidence names are the only ones read, and the selection over them is
  # the selection the whole admitted corpus gave. The expected selection,
  # test/fixtures/recall_evidence/selection.json, was captured from the
  # whole-corpus path before it was removed.
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.{Actor, Config, Eunomia, Fixtures, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Kumbukumbu.RetrievalStore.RecordEdge
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.Chunk
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay

  @common [%{"kind" => "common_room"}]
  @elsewhere [%{"person" => "someone", "domain" => "elsewhere"}]
  @day "2020-02-01"
  @job Actor.new(:job, "brain_record_chunks")

  @selection "test/fixtures/recall_evidence/selection.json"

  setup do
    {:ok, world!(1)}
  end

  # A resident with the mixed corpus, `n` copies of its unreached volume.
  defp world!(n) do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    # A slug of one length in every run, so every line costs the same.
    unique = System.unique_integer([:positive]) |> rem(100_000_000) |> Integer.to_string()
    r = Fixtures.resident!(a, "lily-" <> String.pad_leading(unique, 8, "0"))
    actor = Actor.new(:resident, r.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok, private} =
      Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], actor, private: true)

    c = %{id: r.id, slug: r.slug, actor: actor, witness: w, key: key, private: private}
    Map.merge(c, seed!(c, n))
  end

  # The mixed corpus: `n` is how many copies of the unreached records
  # it holds, so the bound test can grow it with the same evidence.
  defp seed!(c, n) do
    turns = [
      {"start", "hello there lanterns"},
      {"hush", "quiet words"},
      {"garden", "garden flowers and bees"}
    ]

    for {ref, words} <- turns do
      at = Clock.now()
      message = %{role: :user, content: words, sent_at: at, actor: c.witness}
      :ok = Kumbukumbu.capture(c.id, c.key, ref, at, [message], c.actor)
    end

    at = Clock.now()
    message = %{role: :user, content: "secret garden words", sent_at: at, actor: c.witness}
    :ok = Kumbukumbu.capture(c.id, c.private, "alone", at, [message], c.actor)

    for {line, anchor} <- [
          {"orchard lanterns", "start"},
          {"harbour bells", "start"},
          {"pinned compass", "start"},
          {"alone in the garden", "alone"}
        ] do
      session = if anchor == "alone", do: c.private, else: c.key

      {:ok, _} =
        Kumbukumbu.add_bookmark(
          c.id,
          %{session_key: session, anchor_ref: anchor, line: line, summary: line},
          c.actor
        )
    end

    :ok = Kumbukumbu.pin_bookmark(c.id, 3, c.actor)

    Scope.resident(c.id, fn ->
      Repo.update_all(from(m in Message, where: m.turn_ref == "hush"), set: [sealed: true])

      rows = [
        {1, "lanterns over the harbour", nil, @common},
        {2, "whispered confession upstairs", c.private, @common},
        {3, "lanterns in another room", nil, @elsewhere},
        {4, "garden notes for spring", nil, @common}
      ]

      for {number, text, session, labels} <- rows do
        Repo.insert!(%JournalEntry{
          resident_id: c.id,
          day: @day,
          number: number,
          kind: "note",
          at: Clock.now(),
          text: text,
          session_key: session,
          labels: labels
        })
      end

      Repo.insert!(%SceneDay{resident_id: c.id, day: @day})

      for {number, summary, turn, people} <- [
            {1, "orchard apples at dusk", "start", ["Jo"]},
            {2, "midnight bells ringing", "hush", []}
          ] do
        Repo.insert!(%Scene{
          resident_id: c.id,
          day: @day,
          number: number,
          kind: "scene",
          at: Clock.now(),
          summary: summary,
          from_turn: turn,
          to_turn: turn,
          people: people
        })
      end

      for {number, text, sealed} <- [
            {1, "violin strings snapped", false},
            {2, "glacier expedition plans", true},
            {3, "garden gate letter", false}
          ] do
        Repo.insert!(%HouseLetter{
          resident_id: c.id,
          number: number,
          from_name: "A",
          to_name: "B",
          text: text,
          sealed: sealed,
          labels: @common,
          sent_at: Clock.now()
        })
      end
    end)

    {:ok, 1} =
      Eunomia.take_position(
        c.id,
        "kindness is a discipline",
        %{session_key: c.key, turn_ref: "start"},
        c.actor
      )

    documents = [
      {"wiki/garden.md", "garden flowers in the sun", :common},
      {"wiki/cites.md", "see #{c.slug}:journal/#{@day}/4 and #{c.slug}:letter/3", :common},
      {"wiki/unclassified.md", "garden flowers unclassified", :none}
    ]

    for {path, words, class} <- documents do
      {:ok, _} = Seshat.write(c.id, path, words, c.actor)

      if class == :common,
        do: {:ok, _} = Seshat.classify(c.id, path, nil, nil, "common", c.actor)
    end

    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.actor)
    {:ok, _} = RecordChunks.refresh(c.id, Recall.embeddable(c.id), @job)

    # A noun and its observation, after the chunks: reached only where a
    # paragraph cites the observation.
    source = "transcript/#{c.key}/start"

    noun =
      noun!(c, %{"op" => "create", "text" => "Marta", "kind" => "person", "source" => source})

    observation =
      noun!(c, %{
        "op" => "observe",
        "noun" => noun,
        "text" => "cello on sundays",
        "source" => source
      })

    volume!(c, n)
    %{observation: observation, lineage: edges!(c)}
  end

  # The unreached volume, written after the chunks were cut so no
  # paragraph's evidence names it: rows, scenes, letters and documents
  # admission lets in that nothing reaches.
  defp volume!(c, n) do
    Scope.resident(c.id, fn ->
      Repo.insert!(%SceneDay{resident_id: c.id, day: "2019-01-01"})

      for k <- 1..(20 * n) do
        Repo.insert!(%JournalEntry{
          resident_id: c.id,
          day: "2019-01-01",
          number: k,
          kind: "note",
          at: Clock.now(),
          text: "unreached row #{k}",
          labels: @common
        })

        Repo.insert!(%HouseLetter{
          resident_id: c.id,
          number: 100 + k,
          from_name: "A",
          to_name: "B",
          text: "unreached letter #{k}",
          labels: @common,
          sent_at: Clock.now()
        })

        Repo.insert!(%Scene{
          resident_id: c.id,
          day: "2019-01-01",
          number: k,
          kind: "scene",
          at: Clock.now(),
          summary: "unreached scene #{k}",
          from_turn: "start",
          to_turn: "start",
          people: ["Jo"]
        })
      end
    end)

    for k <- 1..(5 * n) do
      path = "wiki/unreached-#{k}.md"
      {:ok, _} = Seshat.write(c.id, path, "unreached page #{k}", c.actor)
      {:ok, _} = Seshat.classify(c.id, path, nil, nil, "common", c.actor)
    end

    Scope.resident(c.id, fn ->
      Repo.delete_all(from(x in Chunk, where: like(x.path, "wiki/unreached-%")))
    end)
  end

  # Learned connections out of a cited bookmark: to a row, a document
  # and a letter nothing else names, so only the pull reaches them.
  defp edges!(c) do
    {:ok, %{document: doc}} = Seshat.document(c.id, "wiki/unreached-1.md")

    Scope.resident(c.id, fn ->
      for {destination, w} <- [
            {"journal/2019-01-01/1", 0.5},
            {"lineage:#{doc.lineage}", 0.6},
            {"letter/3", 0.4}
          ] do
        Repo.insert!(%RecordEdge{
          resident_id: c.id,
          source: "bookmark/1",
          destination: destination,
          w: w,
          touched_at: Clock.now()
        })
      end
    end)

    doc.lineage
  end

  defp noun!(c, args) do
    assert {:ok, [row | _]} = Nouns.write(c.id, args, c.actor)
    row["id"]
  end

  defp vector(words) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    {:ok, %{vectors: [v]}} = Fake.embed(model, [words], "sk-or-test")
    v
  end

  defp turn(c),
    do: %{
      resident_id: c.id,
      slug: c.slug,
      resident: c.actor,
      session_key: "receiving",
      turn_ref: "now",
      recall_origins: [
        %{origin: "topic", target: "scenes/#{@day}/1", score: 0.9, path: []},
        %{origin: "topic", target: "journal/#{@day}/2", score: 0.9, path: []}
      ]
    }

  defp queries(c),
    do: [
      {"lanterns", vector("lanterns over the harbour")},
      {"#{c.slug}:position/1 #{c.slug}:wiki/cites #{c.slug}:letter/2 #{c.slug}:#{c.observation}",
       vector("violin strings")},
      {"hello", vector("hello there lanterns")},
      {"#{c.slug}:bookmark/1 #{c.slug}:bookmark/4", vector("garden flowers in the sun")}
    ]

  defp carried, do: ["letter/1"]

  defp assemble(c) do
    configure(%{
      {:kumbukumbu, :explore_lines} => 20,
      {:kumbukumbu, :explore_tokens} => 4000,
      {:kumbukumbu, :edges_refold} => :swapped
    })

    Recall.assemble(turn(c), c.slug, "", %{queries: queries(c)}, carried())
  end

  # What must not change: the ranked lines, the drawn-from set, the near
  # misses, the considered and the retrieval record, the resident's
  # slug and sessions named alike in every run.
  defp selection(c, index) do
    names = fn term ->
      term
      |> Jason.encode!()
      |> String.replace(c.slug, "SLUG")
      |> String.replace(c.key, "KEY")
      |> String.replace(c.private, "PRIVATE")
      |> String.replace(c.observation, "OBSERVATION")
      |> String.replace(c.lineage, "LINEAGE")
      |> Jason.decode!()
      |> scrub()
    end

    names.(%{
      common: index.common,
      ranked: Enum.map(index.pieces, & &1.ref),
      drawn: index.draws |> Enum.map(& &1.target) |> Enum.sort(),
      near_misses: index.near_misses,
      scored: index.scored,
      considered: index.considered,
      semantic: index.semantic,
      run: index.retrieval_run
    })
  end

  # A version's commit, lineage and digest, and a record's revision, are
  # made fresh by each run's writes (a digest by words naming the slug).
  defp scrub(%{} = map),
    do:
      for(
        {k, v} <- map,
        k not in ~w(commit digest lineage revision),
        into: %{},
        do: {k, scrub(v)}
      )

  defp scrub(list) when is_list(list), do: Enum.map(list, &scrub/1)
  defp scrub(value), do: value

  # The rows the statements `fun` runs answer, summed: what the turn
  # read, whatever its statements are.
  defp rows_read(fun) do
    parent = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:oneiroi, :apsu, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        with true <- Oneiroi.StatementBudget.ours?(parent),
             {:ok, %{num_rows: rows}} when is_integer(rows) <- metadata[:result],
             do: send(parent, {id, rows})
      end,
      nil
    )

    try do
      result = fun.()
      {result, drain_rows(id, 0)}
    after
      :telemetry.detach(id)
    end
  end

  defp drain_rows(id, n) do
    receive do
      {^id, rows} -> drain_rows(id, n + rows)
    after
      0 -> n
    end
  end

  # What one turn's recall costs and gives: its statements, the rows they
  # answered and its selection.
  defp measured(c) do
    {{index, statements}, rows} =
      rows_read(fn -> Oneiroi.StatementBudget.count_statements(fn -> assemble(c) end) end)

    %{statements: statements, rows: rows, selection: selection(c, index)}
  end

  test "the records some evidence names give the selection the whole corpus gave", c do
    assert measured(c).selection == @selection |> File.read!() |> Jason.decode!()
  end

  test "a corpus ten times larger with the same evidence reads the same rows", c do
    # The nearest reads check their indexes' state once and keep it
    # (apsu#83): a first turn reads that state whatever the corpus, so
    # one turn is run before either measure.
    measured(c)
    small = measured(c)
    large = measured(world!(10))

    assert large.selection == small.selection
    assert large.statements == small.statements
    assert large.rows == small.rows
  end
end
