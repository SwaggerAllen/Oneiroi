defmodule Oneiroi.Brain.Plugins.Recall do
  @moduledoc """
  Assemble the common allocation from the owners' current rows. The projection
  lasts one assembly. Each paragraph queries the same admitted corpus.
  """

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Config
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Error, as: KumbukumbuError
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Ref
  alias Oneiroi.Seshat

  @common [%{"kind" => "common_room"}]
  @no_house %{house: nil, candidates: [], status: :ready, lookup: %{}}
  @epoch ~U[1970-01-01 00:00:00Z]
  # The kinds with record chunks of their own (kumbukumbu/retrieval#4); noun
  # parts are the rest, read from the noun book.
  @chunked ~w(journal scenes position letter)
  # Past every day: the embedding pass takes today's rows too.
  @far "9999-12-31"

  def recency(turn, carried) do
    id = turn.resident_id
    marks = bookmark_rows(id, Map.get(turn, :bookmark_rows) || Kumbukumbu.turn_bookmarks(id))
    room = Kumbukumbu.domain_now(id, turn.session_key)
    # The audience a composition is made for on purpose, else her dyad's:
    # an ordinary turn recalls whole (kumbukumbu/audience#10).
    audience = Map.get(turn, :composed_for) || Kumbukumbu.audience("dyad", id)

    allowed =
      Kumbukumbu.common_recall_admit(id, bookmarks(marks), room, audience)
      |> MapSet.new(& &1.citation)

    rows =
      for b <- marks.rows,
          not b.private,
          ref = "bookmark/#{b.number}",
          ref not in carried,
          ref in allowed or (b.domain_key != nil and b.domain_key != room),
          do: b

    index = Kumbukumbu.memory_ranked_index(id, turn.session_key, nil, rows)
    lines = for n <- index.included, do: %{target: "bookmark/#{n}", paragraph: nil, pairs: []}

    Map.put(index, :retrieval_run, %{
      query_count: 0,
      fallback: true,
      paragraphs: [],
      candidates: [],
      placed: lines,
      unplaced: []
    })
  end

  # The vectorless selection used by the whole-record fixtures: only
  # direct citations, supplied origins and learned connections reach it.
  def assemble(turn, slug, text, nil, carried) do
    build(
      turn,
      slug,
      text,
      Kumbukumbu.memory_ranked_index(turn.resident_id, turn.session_key, nil),
      carried
    )
  end

  def assemble(turn, slug, text, vector, carried) when is_list(vector),
    do: assemble(turn, slug, text, %{queries: [{text, vector}]}, carried)

  def assemble(turn, slug, _text, %{queries: queries}, carried) do
    # The repository's reads (Gitea, over HTTP) come first, outside the
    # batch: a transaction held open across them held a pooled
    # connection for every round trip, and a long one outlived the
    # pool's checkout and failed the turn's start (2026-12-21).
    held = repository_reads(turn, slug)
    ctx = Oneiroi.Scope.batch(fn -> snapshot(turn, slug, carried, held) end)
    retrieve(ctx, batches(turn, queries, ctx), :live, fn -> recency(turn, carried) end)
  end

  # The batches a turn's paragraphs are read in (kumbukumbu#251): one for
  # each part of a recall text given in parts, held by key
  # (kumbukumbu#252); one, never held, for a recall text given whole, or
  # where the parts' paragraphs do not count out to the opening's, or for
  # a turn that is not a real one (a preview, a trial).
  defp batches(%{recall: [_ | _] = parts} = turn, queries, ctx) do
    sizes = Enum.map(parts, &length(Kumbukumbu.paragraphs_split(&1)))

    if Enum.sum(sizes) == length(queries) and
         Map.get(turn, :mode) not in [:preview, :trial, :oracle] do
      {groups, []} = Enum.map_reduce(sizes, queries, fn size, rest -> Enum.split(rest, size) end)

      for {{part, group}, n} <- parts |> Enum.zip(groups) |> Enum.with_index(1), group != [] do
        %{queries: group, key: batch_key(ctx, part), number: n}
      end
    else
      [%{queries: queries, key: nil}]
    end
  end

  defp batches(_turn, queries, _ctx), do: [%{queries: queries, key: nil}]

  # A held batch's key (kumbukumbu#252): its words and everything its
  # reads depend on but her records: who she is, the room and audience
  # it was read for, the embedding model, the reads' own bounds and this
  # policy's version. A change in any of them reads the batch afresh.
  @recall_policy 1

  @doc false
  def batch_key(ctx, part, policy \\ @recall_policy) do
    term =
      {policy, ctx.id, ctx.room, ctx.audience, Config.fetch!(:kumbukumbu, :embedding_model),
       Config.fetch!(:kumbukumbu, :index_considered), Config.fetch!(:kumbukumbu, :passage_pages),
       Config.fetch!(:kumbukumbu, :passage_overfetch), part}

    :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic]))
    |> Base.encode16(case: :lower)
  end

  @doc false
  def compare(turn, fixtures, carried, held \\ nil) do
    # Comparison holds a read-only snapshot and can only use cached faces.
    turn = Map.put(turn, :mode, :preview)
    ctx = snapshot(turn, turn.slug, carried, held || repository_reads(turn, turn.slug))

    for %{text: text, opening: opening} = fixture <- fixtures do
      whole = [{text, opening.whole}]

      arms =
        for {arm, queries} <- [a: whole, b: whole, c: opening.queries], into: %{} do
          {arm, comparison_arm(ctx, turn, queries, arm)}
        end

      fixture |> Map.delete(:opening) |> Map.put(:arms, arms)
    end
  end

  defp comparison_arm(ctx, turn, queries, arm) do
    index =
      if Enum.any?(queries, &elem(&1, 1)),
        do:
          retrieve(ctx, [%{queries: queries, key: nil}], arm, fn -> recency(turn, ctx.carried) end),
        else: recency(turn, ctx.carried)

    lines =
      if index[:pieces],
        do: Enum.map(index.pieces, & &1.text),
        else: Enum.take(String.split(index.text, "\n"), length(index.included))

    %{lines: lines, doors: index.doors, run: index.retrieval_run}
  end

  # The paragraphs read and ranked a batch at a time (kumbukumbu#251):
  # one batch for a recall text given whole, one for each part of a
  # recall text given in parts. Every transaction a batch opens holds its
  # connection for `KUMBUKUMBU_RECALL_BATCH_MS` at most, and a batch that
  # runs past it, or loses its connection, degrades alone. A batch whose
  # reads are held (kumbukumbu#252) reads none of them again. The
  # selection across every paragraph is then made once, as before.
  defp retrieve(ctx, batches, mode, fallback) do
    numbers = for %{citation: "bookmark/" <> n} <- ctx.rows, do: String.to_integer(n)
    held = held_batches(ctx, batches)
    started = System.monotonic_time(:millisecond)

    # The task's own part first, then its newest round, so the turn's
    # budget goes where the turn is before it reaches the older rounds.
    # The transcript turns the paragraphs name are read once for the
    # turn and shared: read again for every paragraph, a long work
    # session's own big turns, which every review paragraph names, were
    # held once per paragraph and filled the server (2026-12-24).
    {ranked, _turns} =
      batches
      |> Enum.with_index()
      |> reading_order()
      |> Enum.map_reduce(%{}, fn {batch, i}, turns ->
        {result, turns} = rank_batch(ctx, batch, numbers, mode, held, started, turns)
        {{i, result}, turns}
      end)

    ranked = ranked |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

    :ok = hold_batches(ctx, ranked)
    merge(ctx, Enum.flat_map(ranked, & &1.entries), mode, fallback)
  end

  defp reading_order([first | rest]), do: [first | Enum.reverse(rest)]
  defp reading_order([]), do: []

  # The held reads of the turn's batches, in one statement; none for a
  # recall text given whole, which is never held.
  defp held_batches(ctx, batches) do
    case for(%{key: key} <- batches, is_binary(key), do: key) do
      [] -> %{}
      keys -> Kumbukumbu.recall_batches_fetch(ctx.id, keys)
    end
  end

  defp rank_batch(ctx, %{queries: queries, key: key} = batch, numbers, mode, held, started, turns) do
    bound = Config.fetch!(:kumbukumbu, :recall_batch_ms)
    stored = key && held[key]

    try do
      # A cold report face may embed and wait for its projection outside
      # the read transaction. The filings are read once for the batch.
      matches =
        Kumbukumbu.face_matches_many(
          ctx.id,
          ctx.room,
          Enum.map(queries, &elem(&1, 1)),
          ctx.audience,
          ctx.mode,
          numbers
        )

      # Each paragraph's own reads come before the ranking's transaction,
      # each in one of its own: the passage and transcript scans cost in
      # proportion to her whole history (2026-12-21).
      {reads, read_turns} = batch_reads(ctx, queries, mode, stored, started, bound, turns)

      entries =
        Oneiroi.Scope.batch(
          fn ->
            for {{words, vector}, faces, read} <- Enum.zip([queries, matches, reads]) do
              base =
                Kumbukumbu.common_index(
                  ctx.id,
                  ctx.key,
                  vector,
                  numbers,
                  ctx.marks.rows,
                  {ctx.room, faces}
                )

              prepared = query(ctx, read, base)

              %{
                words: words,
                vector: vector,
                base: base,
                prepared: prepared,
                list: prepared.(ctx.docs),
                read: read,
                batch: batch[:number]
              }
            end
          end,
          timeout: bound
        )

      {%{key: key, fresh: is_nil(stored), entries: entries}, read_turns}
    rescue
      error in [DBConnection.ConnectionError, Postgrex.Error] ->
        failure =
          KumbukumbuError.caught(
            :kumbukumbu_recall_batch_failed,
            :kumbukumbu_recall_batch_connection,
            error,
            paragraphs: length(batch.queries)
          )

        {degraded(ctx, batch, failure), turns}

      error in RuntimeError ->
        # The scope's own words for a transaction that would not commit,
        # as one whose connection was dropped under it ends.
        if String.starts_with?(error.message, "scoped transaction failed"),
          do:
            {degraded(
               ctx,
               batch,
               KumbukumbuError.caught(
                 :kumbukumbu_recall_batch_failed,
                 :kumbukumbu_recall_batch_rolled_back,
                 error,
                 paragraphs: length(batch.queries)
               )
             ), turns},
          else: reraise(error, __STACKTRACE__)
    end
  end

  # A batch whose transaction ran past its bound or lost its connection
  # (kumbukumbu#251): its paragraphs place nothing and say so in the
  # turn's retrieval record; every other batch and the turn go on.
  defp degraded(ctx, %{queries: queries} = batch, failure) do
    Logger.warning(
      "brain: a recall batch (Oneiroi.Brain.Plugins.Recall.rank_batch/6) failed on its connection; its paragraphs recall nothing this turn",
      [resident_id: ctx.id] ++ Oneiroi.Error.metadata(failure)
    )

    entries =
      for {words, vector} <- queries do
        %{
          words: words,
          vector: vector,
          base: nil,
          prepared: fn _docs -> {Seshat.citation_strip(words), []} end,
          list: {Seshat.citation_strip(words), []},
          read: %{passages: :read, degraded: true},
          batch: batch[:number]
        }
      end

    %{key: nil, fresh: false, entries: entries}
  end

  # A held batch's paragraphs take their hits from the store, read as of
  # when they were held (kumbukumbu#252); the turns those hits name are
  # read now, under her room and audience now. A batch read fresh spends
  # the turn's budget (kumbukumbu#251, after kumbukumbu#249).
  defp batch_reads(ctx, queries, _mode, %{paragraphs: paragraphs, at: at}, _started, bound, turns)
       when length(paragraphs) == length(queries) do
    Enum.map_reduce(Enum.zip(queries, paragraphs), turns, fn {{words, _vector}, %{hits: hits}},
                                                             turns ->
      {read, turns} = reads_with(ctx, words, fn -> {hits, :read} end, bound, turns)
      {Map.put(read, :held_at, at), turns}
    end)
  end

  defp batch_reads(ctx, queries, mode, _stored, started, bound, turns) do
    budget = Config.fetch!(:kumbukumbu, :recall_budget_ms)

    Enum.map_reduce(queries, turns, fn {words, vector}, turns ->
      if System.monotonic_time(:millisecond) - started < budget,
        do: fresh_read(ctx, words, vector, mode, bound, turns),
        else: unqueried(ctx, words, turns)
    end)
  end

  # Past the recall budget: no hits, only what the words cite.
  defp unqueried(ctx, words, turns) do
    {read, turns} = reads_with(ctx, words, fn -> chunks(ctx, nil) end, nil, turns)
    {Map.put(read, :budget_exhausted, true), turns}
  end

  # Arm A of the comparison reads no chunks (kumbukumbu#232's arms).
  defp fresh_read(ctx, words, _vector, :a, bound, turns),
    do: reads_with(ctx, words, fn -> chunks(ctx, nil) end, bound, turns)

  defp fresh_read(ctx, words, vector, _mode, bound, turns),
    do: reads_with(ctx, words, fn -> chunks(ctx, vector) end, bound, turns)

  # A batch read whole and fresh is held for the turns after it: every
  # paragraph with its vector, its transcript passages read, nothing cut
  # by the budget (kumbukumbu#252). A held write that fails is logged and
  # the turn goes on, since the next turn reads the batch afresh.
  defp hold_batches(ctx, ranked) do
    for %{key: key, fresh: true, entries: entries} <- ranked,
        is_binary(key),
        Enum.all?(entries, &whole?/1) do
      Kumbukumbu.recall_batches_put(ctx.id, key, Enum.map(entries, &%{hits: &1.read.hits}))
    end

    :ok
  end

  defp whole?(%{vector: vector, read: read}),
    do:
      is_list(vector) and read.passages == :read and not Map.has_key?(read, :budget_exhausted) and
        not Map.has_key?(read, :degraded)

  # The selection across every batch's paragraphs, in one transaction of
  # its own: the paragraphs share the room in rounds (kumbukumbu#46).
  # With every batch degraded the index is by recency, as with no vector.
  defp merge(ctx, entries, mode, fallback) do
    live = Enum.reject(entries, &Map.has_key?(&1.read, :degraded))

    if live == [] do
      index = fallback.()
      put_in(index.retrieval_run[:paragraphs], record_paragraphs(index, entries))
    else
      Oneiroi.Scope.batch(fn -> rank_queries(ctx, entries, live, mode) end)
    end
  end

  defp record_paragraphs(_index, entries) do
    for {e, n} <- Enum.with_index(entries, 1),
        do: %{paragraph: n, text: e.words, placed: 0, degraded: true}
  end

  defp rank_queries(ctx, entries, live, mode) do
    slug = ctx.slug
    bases = Enum.map(entries, & &1.base)
    prepared = Enum.map(entries, & &1.prepared)
    lists = Enum.map(entries, & &1.list)
    seeds = live |> Enum.flat_map(& &1.base.seeds) |> Enum.uniq()
    runs = for %{base: %{traversal: run}} <- live, run, do: run

    base =
      Map.merge(hd(live).base, %{
        traversal: runs,
        house_status: ctx.house_status,
        house_turn: ctx.house
      })

    draw =
      if mode == :live,
        do: Enum.shuffle(Enum.filter(elem(hd(live).list, 1), &(&1.kind == "bookmark"))),
        else: []

    select = fn lists ->
      Kumbukumbu.common_recall_select_many(
        lists,
        draw,
        MapSet.new(),
        Kumbukumbu.common_recall_limits()
      )
    end

    result = select.(lists)

    # A paragraph whose passage read timed out says so in the record
    # (kumbukumbu#247), one the recall budget left unqueried says that
    # (kumbukumbu#249), one of a degraded batch that, and one read from
    # the store when it was read (kumbukumbu#251, kumbukumbu#252).
    paragraphs =
      Enum.zip_with(result.run.paragraphs, entries, fn p, e -> record_paragraph(p, e) end)

    result = put_in(result.run.paragraphs, paragraphs)
    index = build_index(base, result, slug, seeds, bases)
    doors = live |> Enum.flat_map(& &1.base.doors) |> Enum.uniq()
    index = Kumbukumbu.append_doors(index, ctx.marks.rows, doors)

    with_holds(index, ctx.alternatives, fn docs ->
      result = select.(for query <- prepared, do: query.(docs))
      build_index(base, result, slug, seeds, bases)
    end)
  end

  defp record_paragraph(p, %{words: words, read: read} = e) do
    p = %{p | text: words}
    p = if read.passages == :timed_out, do: Map.put(p, :passages, "timed_out"), else: p
    p = if read[:budget_exhausted], do: Map.put(p, :budget_exhausted, true), else: p
    p = if read[:degraded], do: Map.put(p, :degraded, true), else: p
    p = if read[:held_at], do: Map.put(p, :held_at, DateTime.to_iso8601(read.held_at)), else: p
    if e.batch, do: Map.put(p, :batch, e.batch), else: p
  end

  def build(turn, slug, text, base, carried) do
    ctx = snapshot(turn, slug, carried, repository_reads(turn, slug))
    base = Map.merge(base, %{house_status: ctx.house_status, house_turn: ctx.house})
    prepared = query(ctx, reads(ctx, text, nil), base)

    select = fn docs ->
      {words, rows} = prepared.(docs)
      by_target = Map.new(rows, &{&1.citation, &1})
      draw = for n <- base.explored, c = by_target["#{slug}:bookmark/#{n}"], do: c

      result =
        Kumbukumbu.common_recall_select(
          words,
          rows,
          draw,
          MapSet.new(),
          Kumbukumbu.common_recall_limits()
        )

      build_index(base, result, slug, base.seeds, [base])
    end

    with_holds(select.(ctx.docs), ctx.alternatives, select)
  end

  defp with_holds(index, alternatives, select) do
    holds =
      for {f, other} <- alternatives,
          changed?(index, select.(other), f),
          do: Toolkit.uses_report(f.number, f.subject, "held")

    Map.put(index, :noun_holds, holds)
  end

  # What the snapshot reads from the resident's repository rather than
  # the database: her registered documents' words, the noun book's
  # history and her household's units. Each database read among them is
  # its own short transaction; none is open across a round trip.
  @doc false
  def repository_reads(turn, slug) do
    id = turn.resident_id
    # The audience her answer goes to, else her dyad's: in her dyad her own
    # promoted snapshot is represented by its source, past it by the house's
    # copy. Nothing is cut for it (kumbukumbu/audience#10).
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)

    # One tree read for both: her documents' words and the noun book are
    # read by their blobs' shas, through the caches keyed by them (apsu#79).
    files = Seshat.repository_files(id)

    %{
      house: house(turn, slug, audience),
      documents: documents(id, files),
      book: Seshat.noun_book_at(id, files)
    }
  end

  defp snapshot(turn, slug, carried, held) do
    id = turn.resident_id
    room = Kumbukumbu.domain_now(id, turn.session_key)
    today = AgathosDaimon.local_day(AgathosDaimon.local_zone(id), Clock.now())
    # The audience a composition is made for on purpose, else her dyad's:
    # an ordinary turn recalls whole (kumbukumbu/audience#10).
    audience = Map.get(turn, :composed_for) || Kumbukumbu.audience("dyad", id)
    locked = Kumbukumbu.memory_locked_sessions(id)
    marks = bookmark_rows(id, Map.get(turn, :bookmark_rows) || Kumbukumbu.turn_bookmarks(id))
    origins = Map.get(turn, :recall_origins, [])
    house = Map.get(held, :house, @no_house)
    units = house.candidates

    sources =
      bookmarks(marks) ++
        journal(id, today, locked) ++
        scenes(id, today) ++ positions(id) ++ letters(id, locked) ++ held.documents

    rows =
      Kumbukumbu.common_recall_admit(
        id,
        sources ++ units,
        room,
        audience,
        Seshat.house_metadata(house, Enum.map(units, & &1.citation))
      )
      |> representatives()
      |> Enum.reject(&(&1.citation in carried))

    {docs, alternatives} =
      Seshat.noun_book_ambient(id, audience, room, Seshat.annotation_room(turn), held.book)

    {records, extra} = chunked(rows, docs, alternatives, slug, carried)

    recent =
      Kumbukumbu.latest_messages(
        id,
        turn.session_key,
        Config.fetch!(:brain, :transcript_messages)
      )
      |> MapSet.new(& &1.turn_ref)

    %{
      id: id,
      key: turn.session_key,
      mode: Map.get(turn, :mode),
      slug: slug,
      rows: rows,
      house: house,
      house_status: house.status,
      docs: docs,
      alternatives: alternatives,
      records: records,
      extra_records: extra,
      marks: marks,
      origins: origins,
      audience: audience,
      room: room,
      locked: locked,
      recent: recent,
      corrections: Seshat.transcript_corrections(turn) |> Enum.group_by(&{&1.key, &1.ref}),
      carried: carried
    }
  end

  # The admitted records with chunks of their own, each at the digest of
  # its current words, and apart from them the noun parts only a hold's
  # alternative shows, so a held part never takes a place among the
  # nearest the selection itself considers.
  defp chunked(rows, docs, alternatives, slug, carried) do
    parts = fn docs -> Enum.reject(nouns(docs, slug), &(&1.citation in carried)) end
    shown = parts.(docs)
    present = MapSet.new(shown, & &1.citation)

    extra =
      alternatives
      |> Enum.flat_map(fn {_, other} -> parts.(other) end)
      |> Enum.reject(&MapSet.member?(present, &1.citation))
      |> Enum.uniq_by(& &1.citation)

    {chunk_keys(Enum.filter(rows, &(&1.kind in @chunked)) ++ shown), chunk_keys(extra)}
  end

  defp chunk_keys(rows) do
    for r <- rows,
        is_binary(r.words),
        do: %{ref: r.citation, digest: Kumbukumbu.record_chunks_digest(r.words)}
  end

  @doc """
  The records whose words recall by meaning may embed
  (kumbukumbu/retrieval#4), for the record-chunk worker, off the turn:
  every journal row, scene, position and open letter the selection could
  admit, today's journal included, and every noun part the noun book
  projects with no hold, each with the words the selection scores, so its
  chunks' digest is the candidate's. Classified or not, since the
  embedding provider is no audience (kumbukumbu/audience#5); nothing
  sealed or private, and nothing from a private session. Each turn still
  admits every record by its room and holds before a chunk can count.
  """
  def embeddable(id) do
    locked = Kumbukumbu.memory_locked_sessions(id)

    rows =
      journal(id, @far, locked) ++
        scenes(id, @far) ++
        positions(id) ++
        letters(id, locked) ++ nouns(Seshat.noun_book_embeddable(id), "")

    for r <- rows,
        Kumbukumbu.common_recall_embeddable?(r.labels),
        do: %{ref: r.citation, kind: r.kind, words: r.words}
  end

  # What a paragraph reads for itself, before its ranking: the routes
  # its citations name, read first and outside any transaction since a
  # citation resolves through the library, which may read the
  # repository over HTTP; then its passage and chunk hits and the
  # transcript turns those name, sharing one (apsu#69).
  defp reads(ctx, words, vector) do
    {read, _turns} = reads_with(ctx, words, fn -> chunks(ctx, vector) end, nil, %{})
    read
  end

  # A paragraph's reads with its hits found by `hits`: read now, or
  # taken from the store (kumbukumbu#252); in a transaction bounded by
  # its batch's (kumbukumbu#251), or by the pool's own. `turns` holds
  # the transcript turns earlier paragraphs of the turn already read,
  # answered with the ones this paragraph adds.
  defp reads_with(ctx, words, find, bound, turns) do
    routes = citations(words, ctx)
    opts = if bound, do: [timeout: bound], else: []

    Oneiroi.Scope.batch(
      fn ->
        {hits, read} = find.()
        requested = Enum.map(ctx.origins ++ hits, & &1.target) ++ Enum.map(routes, &elem(&1, 0))
        {rows, turns} = transcripts(ctx, requested, turns)

        {%{words: words, routes: routes, hits: hits, passages: read, turns: rows}, turns}
      end,
      opts
    )
  end

  defp query(ctx, %{words: words, routes: routes, hits: hits, turns: turns}, base) do
    scored = Enum.map(ctx.rows ++ turns, &bookmark_score(&1, base))

    # Reuse the paragraph hits and scores when checking what each hold suppressed.
    fn docs ->
      parts = Enum.reject(nouns(docs, ctx.slug), &(&1.citation in ctx.carried))

      rows =
        (scored ++ parts)
        |> authored(ctx.slug)
        |> Kumbukumbu.common_recall_supplied(ctx.origins)
        |> Kumbukumbu.common_recall_with_chunks(
          hits,
          Config.fetch!(:kumbukumbu, :index_considered)
        )

      {Seshat.citation_strip(words), connect(rows, ctx.slug, routes, base, ctx.id)}
    end
  end

  defp bookmark_score(%{citation: "bookmark/" <> n} = row, base) do
    number = String.to_integer(n)
    similarity = Map.get(base, :similarities, %{})[number]

    hits =
      if similarity, do: [%{chunk: nil, version: row.revision, similarity: similarity}], else: []

    paths =
      for path <- Map.get(base.paths, row.citation, []), do: %{origin: "reached", path: path}

    score = Map.get(base, :rank_scores, %{})[number]
    floor = Config.fetch!(:kumbukumbu, :index_min_similarity_percent) / 100

    %{
      row
      | semantic: if(is_number(score) and score >= floor, do: score),
        hits: hits,
        evidence: paths
    }
  end

  defp bookmark_score(row, _), do: row

  defp chunks(_, nil), do: {[], :read}

  defp chunks(ctx, vector) do
    limit = Config.fetch!(:kumbukumbu, :index_considered)
    docs = Enum.filter(ctx.rows, & &1.path)
    {passages, read} = passages(ctx, vector, limit)

    records = Kumbukumbu.record_chunks_nearest(ctx.id, vector, ctx.records, limit)
    house = house_hits(ctx, vector, limit)

    nearest =
      (house ++
         passages ++ Seshat.admitted_chunks(ctx.id, vector, docs, limit) ++ records)
      |> Enum.filter(&is_number(&1.distance))
      |> Enum.sort_by(&{&1.distance, &1.chunk, &1.target})
      |> Enum.take(limit)

    # Read apart, for the holds' alternatives alone (with_chunks keeps
    # each selection to its own records).
    {nearest ++ Kumbukumbu.record_chunks_nearest(ctx.id, vector, ctx.extra_records, limit), read}
  end

  # A paragraph's transcript passages, bounded (kumbukumbu#247): at most
  # `KUMBUKUMBU_PASSAGE_PAGES` pages, each statement under the passage
  # timeout. A read past it gives the paragraph no passages, logged and
  # recorded, and the turn goes on with every other kind of evidence.
  defp passages(ctx, vector, limit) do
    pages = Config.fetch!(:kumbukumbu, :passage_pages)
    size = Config.fetch!(:kumbukumbu, :index_considered)

    case Kumbukumbu.common_recall_bounded_passages(ctx.id, size, fn ->
           passage_pages(ctx, vector, limit, nil, pages)
         end) do
      {:ok, hits} ->
        {hits, :read}

      {:error, error} ->
        Logger.warning(
          "brain: recall's passage read (Oneiroi.Brain.Plugins.Recall.passages/3) ran past its statement timeout; the turn recalls without transcript passages",
          Oneiroi.Error.metadata(error)
        )

        {[], :timed_out}
    end
  end

  defp passage_pages(_ctx, _vector, _limit, _cursor, 0), do: {:ok, []}

  defp passage_pages(ctx, vector, limit, cursor, pages) do
    size = Config.fetch!(:kumbukumbu, :index_considered)

    case Kumbukumbu.common_recall_passage_page(ctx.id, vector, size, cursor) do
      {:error, _} = error -> error
      {page, next} -> passage_hits(ctx, vector, limit, page, next, pages)
    end
  end

  defp passage_hits(ctx, vector, limit, page, next, pages) do
    labels = Kumbukumbu.common_recall_labels(ctx.id, Enum.map(page, & &1.ref))

    rows =
      for p <- page,
          is_number(p.distance),
          eligible_turn?(ctx, p.session, p.ref),
          do: %{citation: "transcript/#{p.session}/#{p.ref}", labels: labels[p.ref], passage: p}

    allowed = Kumbukumbu.common_recall_admit(ctx.id, rows, ctx.room, ctx.audience)

    hits =
      for %{citation: target, passage: p} <- allowed do
        %{
          target: target,
          text: p.text,
          distance: p.distance,
          chunk: p.ordinal,
          version: %{turn: target, digest: p.hash}
        }
      end

    if is_nil(next) or length(hits) >= limit do
      {:ok, Enum.take(hits, limit)}
    else
      with {:ok, more} <- passage_pages(ctx, vector, limit - length(hits), next, pages - 1),
           do: {:ok, hits ++ more}
    end
  end

  defp changed?(index, before, f) do
    Enum.any?(
      before.pieces -- index.pieces,
      &(&1.ref == f.subject or String.starts_with?(&1.ref, ~w(noun/ observation/ alias/)))
    )
  end

  defp nouns(docs, slug) do
    for doc <- docs, not doc.retired, part <- doc.names ++ doc.observations do
      [kind, ref] = String.split(part["id"], "/", parts: 2)
      row = candidate(kind, ref, part["text"], part["labels"], part["recorded"])
      evidence = [%{origin: part["op"], target: part["id"], path: []}]
      %{row | source: part["text"] <> " " <> slug <> ":" <> part["source"], evidence: evidence}
    end
  end

  # Her house's units, loaded once for the turn (seshat/household#4), outside any
  # transaction; nothing is embedded for house words on the turn's path.
  # The preview reads no house.
  defp house(%{mode: :preview}, _, _), do: @no_house
  defp house(turn, slug, audience), do: Seshat.house_turn(turn.resident_id, slug, audience)

  # A paragraph's nearest admitted house passages, read in its budgeted
  # reads with her own (kumbukumbu#251): the vectors already there.
  defp house_hits(%{house: %{house: nil}}, _vector, _limit), do: []

  defp house_hits(ctx, vector, limit) do
    admitted = for %{citation: "house/" <> _ = c} <- ctx.rows, into: MapSet.new(), do: c

    if MapSet.size(admitted) == 0,
      do: [],
      else: Seshat.house_nearest(ctx.house, vector, admitted, limit)
  end

  # Her private source and its house snapshot are one candidate: the
  # receiving context keeps the copy it may see (seshat#192).
  def representatives(rows) do
    Enum.reduce(rows, rows, &representative/2)
  end

  defp representative(%{pair: {target, private, source}} = copy, acc) do
    if private and Enum.any?(acc, &(&1.citation == target)) do
      for r <- acc, r != copy, do: promoted(r, target, source, copy)
    else
      Enum.reject(acc, &(&1.citation == target))
    end
  end

  defp representative(_, acc), do: acc

  defp promoted(%{citation: target} = r, target, source, copy),
    do: %{r | detail: "#{source} promoted as #{copy.citation}"}

  defp promoted(r, _, _, _), do: r

  # Explain existing authored links only between admitted endpoints.
  # This never follows a citation to add a candidate or increase its score.
  defp authored(rows, slug) do
    admitted = Map.new(rows, &{&1.citation, &1})

    Enum.map(rows, &authored_row(&1, admitted, slug))
  end

  defp authored_row(%{lineage: nil, kind: kind} = row, _, _)
       when kind not in ~w(noun observation alias), do: row

  defp authored_row(row, admitted, slug) do
    links =
      for c <- Seshat.citation_extract(row.source || row.excerpt),
          c.slug == slug,
          is_nil(c[:malformed]),
          name = Toolkit.uses_target(c.kind, Ref.anchored(c)),
          source = admitted[name],
          do: source

    %{row | evidence: Enum.uniq(row.evidence ++ Enum.flat_map(links, &authored_link/1))}
  end

  defp authored_link(source) do
    people =
      for %{origin: "people"} = p <- source.evidence, do: Map.put(p, :source, source.citation)

    [%{origin: "authored", target: source.citation, path: []} | people]
  end

  # The turn's one read of every bookmark (kumbukumbu#198) as the witness
  # reads it, when the turn holds it.
  defp bookmark_rows(id, held) do
    rows = if held, do: Kumbukumbu.for_witness(id, held), else: Kumbukumbu.witness_bookmarks(id)
    anchors = Kumbukumbu.common_recall_labels(id, Enum.map(rows, & &1.anchor_ref))

    # A bookmark's own kept labels only where its anchor turn says nothing.
    labels =
      Kumbukumbu.bookmark_labels(
        id,
        for(b <- rows, is_nil(anchors[b.anchor_ref]), do: b.number)
      )

    %{rows: rows, labels: labels, anchors: anchors}
  end

  defp bookmarks(%{rows: rows, labels: labels, anchors: anchors}) do
    for b <- rows, not b.private, is_nil(b.pinned_at) do
      source = Map.get(anchors, b.anchor_ref, labels[b.number])
      candidate("bookmark", b.number, b.line, source, b.weighed_at || b.created_at)
    end
  end

  defp journal(id, today, locked) do
    rows =
      Kumbukumbu.memory_with_derived(
        id,
        "journal",
        Seshat.journal_entries_since(id, @epoch),
        &"#{&1.day}/#{&1.number}"
      )

    origins = Kumbukumbu.common_recall_labels(id, Enum.map(rows, & &1.turn_ref))

    for r <- rows,
        r.day < today,
        r.kind in ~w(plan note todo wrap),
        not MapSet.member?(locked, r.session_key) do
      status = if r.done_at, do: "done", else: r.kind

      candidate(
        "journal",
        "#{r.day}/#{r.number}",
        "#{status} — #{r.text}",
        inherited(r.labels, origins[r.turn_ref]),
        r.done_at || r.at
      )
    end
  end

  defp scenes(id, today) do
    scenes = Seshat.scenes(id, "1970-01-01", today) |> Enum.flat_map(& &1.scenes)
    # Each scene's labels and restating check, derived (kumbukumbu#240).
    facts = Kumbukumbu.scene_facts_for_scenes(id, scenes)

    for s <- scenes,
        f = facts[Kumbukumbu.scene_facts_owner(s)],
        [_ | _] = labels <- [f && f.labels],
        adds_information?(s, f) do
      people = Enum.join(s.people || [], ", ")
      text = "#{s.title} #{s.from_turn}–#{s.to_turn} #{people} #{s.mood} #{s.summary}"

      revision =
        Enum.max(Enum.reject([s.mood_corrected_at, s.corrected_at, s.at], &is_nil/1), DateTime)

      row = candidate("scenes", "#{s.day}/#{s.number}", text, labels, revision)
      links = for person <- s.people || [], do: %{origin: "people", person: person, path: []}
      %{row | evidence: links}
    end
  end

  # A structured annotation or a new summary adds information. Repeating a
  # passage verbatim, including with different punctuation, does not: a
  # reordered quotation or a splice across messages adds no new concepts
  # when every term of the summary is a word of the range, which the
  # derived check holds (kumbukumbu#240).
  defp adds_information?(s, facts),
    do: Kumbukumbu.scene_facts_normalize(s.summary) != "" and not facts.restated

  defp positions(id) do
    positions = Eunomia.held_positions(id)
    labels = Kumbukumbu.common_recall_labels(id, Enum.map(positions, & &1.turn_ref))

    for p <- positions,
        do: candidate("position", p.number, p.statement, labels[p.turn_ref], p.taken_at)
  end

  defp letters(id, locked) do
    letters = Kumbukumbu.with_derived(id, "letter", Kumbukumbu.letters(id), & &1.number)
    origins = Kumbukumbu.common_recall_labels(id, Enum.map(letters, & &1.turn_ref))
    kept = for l <- letters, not l.sealed, not MapSet.member?(locked, l.from_session), do: l
    own = Kumbukumbu.letters_labels(id, kept)

    for l <- kept do
      candidate(
        "letter",
        l.number,
        l.text,
        inherited(own[l.number], origins[l.turn_ref]),
        l.sent_at
      )
    end
  end

  defp inherited(nil, _), do: nil
  defp inherited(labels, nil), do: labels
  defp inherited(labels, origins), do: Enum.uniq(labels ++ origins)

  # Days already have row owners. Repository internals, outside copies,
  # feeds and correspondence keep their deliberate-only surfaces. Machine
  # copies without source closure cannot be admitted on a folder label.
  @separate ~w(journal scenes archive mail feeds external correspondence portraits nouns)
  defp documents(id, files) do
    # The registry's reads share one transaction; each document's words
    # are then read from the repository with none open.
    {identity, kinds, documents} =
      Oneiroi.Scope.batch(fn ->
        {Oneiroi.AgathosDaimon.identity_context(id), Seshat.kinds(id), Seshat.documents(id)}
      end)

    prefix = MapSet.new(identity, &elem(&1, 0))
    registered = MapSet.new(kinds, & &1.kind)

    admitted =
      for d <- documents,
          MapSet.member?(registered, d.kind),
          not MapSet.member?(prefix, d.path),
          d.kind not in @separate,
          is_nil(d.missing_at),
          d.status not in ~w(archive archived tombstone),
          d.written_by_kind in ["resident", "witness"],
          is_nil(d.source_repo),
          not is_nil(d.classified_at),
          do: d

    # Their words read together by blob sha, never a document at a time.
    texts =
      case files do
        {:ok, tree} -> Seshat.document_words(id, tree, Enum.map(admitted, & &1.path))
        _unread -> %{}
      end

    for d <- admitted, words = Map.get(texts, d.path), is_binary(words) do
      labels =
        if d.class_domain || d.class_person,
          do: [%{"person" => d.class_person, "domain" => d.class_domain}],
          else: @common

      ref = d.path |> String.replace_prefix(d.kind <> "/", "") |> String.replace_suffix(".md", "")
      row = candidate(d.kind, ref, words, labels, Seshat.document_hash(words))
      %{row | lineage: d.lineage, path: d.path}
    end
  end

  defp eligible_turn?(ctx, key, ref) do
    key not in ctx.locked and ref not in ctx.recent and
      "transcript/#{key}/#{ref}" not in ctx.carried
  end

  # Only turns named outright: a citation in the words, a supplied origin
  # or a chunk hit. Her transcript is never scanned for the turn's words
  # (kumbukumbu#236). Each target is read once for the turn: `known`
  # holds every target an earlier paragraph read, as the turn it opened
  # (admitted or refused) or as none, and its rows are the same terms,
  # so a turn named by every paragraph is held once. The rows come in
  # the order one read of them all would give.
  defp transcripts(ctx, requested, known) do
    wanted = Enum.uniq(requested)
    known = Map.merge(known, read_transcripts(ctx, Enum.reject(wanted, &Map.has_key?(known, &1))))

    rows =
      for target <- wanted, %{pair: pair} = turn <- [known[target]], into: %{}, do: {pair, turn}

    {for({_pair, %{row: row}} <- rows, row, do: row), known}
  end

  defp read_transcripts(_ctx, []), do: %{}

  defp read_transcripts(ctx, targets) do
    hits = Kumbukumbu.common_recall_target_turns(ctx.id, targets)
    labels = Kumbukumbu.common_recall_labels(ctx.id, Enum.map(hits, & &1.turn_ref))

    read =
      for {{key, ref} = pair, messages} <- Enum.group_by(hits, &{&1.session_key, &1.turn_ref}),
          eligible_turn?(ctx, key, ref) do
        words = Enum.map_join(messages, " ", & &1.content)

        notes =
          for note <- Map.get(ctx.corrections, {key, ref}, []),
              Enum.any?(messages, &(&1.role == note.role and &1.hash == note.hash)),
              do: note

        row =
          candidate(
            "transcript",
            "#{key}/#{ref}",
            words,
            labels[ref],
            Seshat.document_hash(words)
          )

        {pair, %{row | corrections: notes}}
      end

    rows = Enum.map(read, &elem(&1, 1))

    admitted =
      MapSet.new(
        Kumbukumbu.common_recall_admit(ctx.id, rows, ctx.room, ctx.audience),
        & &1.citation
      )

    # A target that opened no turn (none of hers, ineligible, or another
    # kind) is known as none, and read no more.
    for {pair, row} <- read,
        into: Map.new(targets, &{&1, nil}),
        do:
          {row.citation, %{pair: pair, row: if(MapSet.member?(admitted, row.citation), do: row)}}
  end

  defp citations(text, %{slug: slug, id: id} = ctx) do
    for c <- Seshat.citation_extract(text),
        c.slug == slug or c.form == :house,
        is_nil(c[:malformed]),
        target = resolved(ctx, id, slug, c),
        is_binary(target) do
      {target, Map.merge(%{origin: "cited", path: []}, Map.take(c, [:anchor, :pin, :target]))}
    end
  end

  defp resolved(ctx, _, _, %{form: :house, target: target}),
    do: Seshat.house_metadata(ctx.house, [target])[target][:target]

  defp resolved(_ctx, id, slug, c) do
    cond do
      c.kind == "transcript" ->
        case Seshat.follow(%{id: id, slug: slug}, c.target, []) do
          {:ok, %{opens: %{session: session, turn: ref}}} -> "transcript/#{session}/#{ref}"
          _ -> nil
        end

      c.kind in Ref.record_kinds() or c.kind in ~w(journal scenes) ->
        Toolkit.uses_target(c.kind, Ref.anchored(c))

      true ->
        case Seshat.follow(%{id: id, slug: slug}, c.target, []) do
          {:ok, %{opens: %{kind: kind, path: path}}} when is_binary(path) ->
            kind <>
              "/" <>
              (path |> String.replace_prefix(kind <> "/", "") |> String.replace_suffix(".md", ""))

          _ ->
            nil
        end
    end
  end

  defp candidate(kind, ref, text, labels, revision) do
    %Candidate{
      kind: kind,
      citation: "#{kind}/#{ref}",
      excerpt: String.slice(text, 0, 480),
      source: text,
      words: text,
      labels: labels,
      revision: to_string(revision)
    }
  end

  defp connect(rows, slug, routes, base, id) do
    routes = Enum.group_by(routes, &elem(&1, 0), &elem(&1, 1))
    cited = MapSet.new(Map.keys(routes))
    allowed = MapSet.new(rows, & &1.citation)
    seeds = for n <- base.seeds, MapSet.member?(allowed, "bookmark/#{n}"), do: n

    targets =
      Enum.map(seeds, &"bookmark/#{&1}") ++ MapSet.to_list(MapSet.intersection(cited, allowed))

    rows =
      Enum.map(rows, fn row ->
        evidence = Map.get(routes, row.citation, []) ++ row.evidence

        %{
          row
          | citation:
              if(String.starts_with?(row.citation, "house/"),
                do: row.citation,
                else: slug <> ":" <> row.citation
              ),
            evidence: evidence
        }
      end)

    Kumbukumbu.common_recall_connect(id, slug, rows, targets)
  end

  defp build_index(base, result, slug, seeds, bases) do
    pieces =
      for e <- result.ranked,
          do: %{
            ref: local(e, slug),
            lineage: e.candidate.lineage,
            decision: Enum.find_value(e.candidate.evidence, & &1[:decision]),
            labels:
              Enum.uniq(
                e.candidate.labels ++ Enum.flat_map(e.candidate.corrections, & &1.domains)
              ),
            text: Kumbukumbu.common_recall_line(e.candidate)
          }

    ranked = for %{ref: "bookmark/" <> n} <- pieces, do: String.to_integer(n)

    explored =
      for e <- result.explored, "bookmark/" <> n = local(e, slug), do: String.to_integer(n)

    # The footer stays under the index: what was left out and the
    # feedback the turn owes.
    in_room = Map.get(base, :left_out, 0) + length(Map.get(base, :included, []))
    left = max(in_room - length(ranked ++ explored), 0)

    # The ranked index's footer asks for feedback; the recency index's
    # (no vector) is its own, as before common recall.
    footer =
      if is_nil(base[:considered]),
        do: Kumbukumbu.retrieval_index_footer(left, 0),
        else: Kumbukumbu.index_footer(left)

    footer =
      if base[:house_status] == :degraded,
        do: footer <> "\nHouse meaning search degraded.",
        else: footer

    lines = Enum.join(Enum.map(pieces, & &1.text) ++ ["", footer], "\n")
    misses = Enum.take(result.near_misses, 40)

    limits = Kumbukumbu.common_recall_limits()
    budget = Map.put(limits.ranked, :spent, result.ranked_tokens)
    exploration = Map.put(limits.explored, :spent, result.explore_tokens)

    Map.merge(base, %{
      retrieval_run: result.run,
      text: lines,
      tokens: Kumbukumbu.index_tokens(lines),
      included: ranked ++ explored,
      explored: explored,
      seeds: seeds,
      exploration:
        Enum.map_join(result.explored, "\n", &Kumbukumbu.common_recall_line(&1.candidate)),
      pieces: pieces,
      reports: placed_reports(result, slug, bases),
      common: Enum.map(result.ranked, &evidence(&1, slug, budget, :returned)),
      draws: Enum.map(result.explored, &evidence(&1, slug, exploration, :explored)),
      considered: length(result.considered),
      semantic: result.semantic?,
      near_misses:
        Enum.map(misses, &Map.put(evidence(&1, slug, budget, &1.reason), :reason, &1.reason)),
      scored: Enum.map(result.near_misses, &evidence(&1, slug, budget, &1.reason))
    })
  end

  defp placed_reports(result, slug, bases) do
    # A direct citation can win independently of the face. Only credit
    # the semantic route when it decided the score.
    by_paragraph = Enum.with_index(bases, 1) |> Map.new(fn {b, n} -> {n, b[:reports] || %{}} end)

    faces =
      for e <- result.ranked,
          e.semantic_won,
          target = local(e, slug),
          report = by_paragraph[e.paragraph][target],
          into: %{},
          do: {target, report}

    beside =
      for e <- result.ranked, e.candidate.corrections != [], into: %{} do
        {local(e, slug),
         Enum.map(
           e.candidate.corrections,
           &Toolkit.uses_report(&1.number, &1.target, "shown beside")
         )}
      end

    Map.merge(faces, beside)
  end

  defp local(entry, slug), do: String.replace_prefix(entry.candidate.citation, slug <> ":", "")

  defp evidence(e, slug, budget, outcome),
    do: %{
      target: local(e, slug),
      origins: e.origins,
      revision: e.candidate.revision,
      labels: e.candidate.labels,
      score: e.score,
      budget: Map.put(budget, :outcome, outcome),
      lineage: e.candidate.lineage,
      deduplicated: length(e.origins) > 1,
      paragraph: e[:paragraph],
      pairs: e[:pairs] || [],
      projection: "common-2"
    }
end
