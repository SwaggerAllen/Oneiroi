defmodule Oneiroi.Brain.Plugins.Recall do
  @moduledoc """
  Assemble the common allocation from the owners' current rows. The projection
  lasts one assembly. Each paragraph finds its evidence first, and only the
  records some evidence names are read and admitted (kumbukumbu/retrieval#5):
  every paragraph then ranks the same set of them.
  """

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins.RecallRecords
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Error, as: KumbukumbuError
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Ref
  alias Oneiroi.Seshat

  @no_house %{house: nil, candidates: [], status: :ready, lookup: %{}}
  # The kind a turn reads apart: her transcript turns per paragraph. Her
  # bookmarks, her house's units and her noun parts are read like the
  # records, where evidence names them.
  @apart ~w(transcript/)
  # Past every day: the embedding pass takes today's rows too.
  @far "9999-12-31"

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
    # With every batch degraded there are no anchors: search was
    # unavailable, and nothing is listed in their place
    # (kumbukumbu/retrieval#13).
    fallback = fn -> no_anchors(turn, slug, carried, :search_unavailable) end
    index = retrieve(ctx, batches(turn, queries, ctx), :live, fallback)
    finish(turn, slug, index, queries, carried)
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
  @recall_policy 2

  @doc false
  def batch_key(ctx, part, policy \\ @recall_policy) do
    term =
      {policy, ctx.id, ctx.room, ctx.audience, Config.fetch!(:kumbukumbu, :embedding_model),
       Config.fetch!(:kumbukumbu, :index_considered), Config.fetch!(:kumbukumbu, :passage_pages),
       Config.fetch!(:kumbukumbu, :passage_overfetch),
       Config.fetch!(:kumbukumbu, :recall_chunk_pages), part}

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
          retrieve(ctx, [%{queries: queries, key: nil}], arm, fn ->
            no_anchors(turn, ctx.slug, ctx.carried, :search_unavailable)
          end),
        else: no_anchors(turn, ctx.slug, ctx.carried, :no_embedding)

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
    held = held_batches(ctx, batches)
    started = System.monotonic_time(:millisecond)

    # The task's own part first, then its newest round, so the turn's
    # budget goes where the turn is before it reaches the older rounds.
    # The transcript turns the paragraphs name are read once for the
    # turn and shared: read again for every paragraph, a long work
    # session's own big turns, which every review paragraph names, were
    # held once per paragraph and filled the server (2026-12-24).
    # `known` also holds every record a paragraph's evidence has read and
    # admitted so far, so none is read twice (kumbukumbu/retrieval#5).
    {ranked, known} =
      batches
      |> Enum.with_index()
      |> reading_order()
      |> Enum.map_reduce(ctx.known, fn {batch, i}, known ->
        {result, known} = rank_batch(ctx, batch, mode, held, started, known)
        {{i, result}, known}
      end)

    ranked = ranked |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

    :ok = hold_batches(ctx, ranked)
    merge(ctx, Enum.flat_map(ranked, & &1.entries), mode, fallback, known)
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

  defp rank_batch(ctx, %{queries: queries, key: key} = batch, mode, held, started, turns) do
    bound = Config.fetch!(:kumbukumbu, :recall_batch_ms)
    stored = key && held[key]

    try do
      # A cold report face may embed and wait for its projection outside
      # the read transaction. The filings are read once for the batch.
      vectors = Enum.map(queries, &elem(&1, 1))

      # Words with no vector match no face (kumbukumbu/retrieval#13).
      matches =
        if Enum.all?(vectors, &is_nil/1),
          do: Enum.map(vectors, fn _ -> [] end),
          else:
            Kumbukumbu.face_matches_many(ctx.id, ctx.room, vectors, ctx.audience, ctx.mode, nil)

      # Each paragraph's own reads come before the ranking's transaction,
      # each in one of its own: the passage and transcript scans cost in
      # proportion to her whole history (2026-12-21).
      {reads, read_turns} = batch_reads(ctx, queries, mode, stored, started, bound, turns)

      # The bookmarks' own scores, in the batch's one transaction, each
      # read admitted over her bookmarks in the database, never her
      # bookmarks read whole; the paragraphs' lists are made after every
      # batch, over the records their evidence named
      # (kumbukumbu/retrieval#5).
      bases =
        Oneiroi.Scope.batch(
          fn ->
            for {{_words, vector}, faces} <- Enum.zip(queries, matches) do
              Kumbukumbu.recall_index(ctx.id, ctx.key, vector, ctx.admission, {ctx.room, faces})
            end
          end,
          timeout: bound
        )

      entries =
        for {{words, vector}, base, read} <- Enum.zip([queries, bases, reads]) do
          %{words: words, vector: vector, base: base, read: read, batch: batch[:number]}
        end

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
      {read, turns} = reads_with(ctx, words, &{hits, :read, &1}, bound, turns)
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
    {read, turns} = reads_with(ctx, words, &chunks(ctx, nil, &1), nil, turns)
    {Map.put(read, :budget_exhausted, true), turns}
  end

  # Arm A of the comparison reads no chunks (kumbukumbu#232's arms).
  defp fresh_read(ctx, words, _vector, :a, bound, turns),
    do: reads_with(ctx, words, &chunks(ctx, nil, &1), bound, turns)

  defp fresh_read(ctx, words, vector, _mode, bound, turns),
    do: reads_with(ctx, words, &chunks(ctx, vector, &1), bound, turns)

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

  # The selection across every batch's paragraphs: the paragraphs share
  # the room in rounds (kumbukumbu#46), over the records their evidence
  # named, read first; the selection itself holds no connection. With
  # every batch degraded the index is by recency, as with no vector.
  defp merge(ctx, entries, mode, fallback, known) do
    if Enum.all?(entries, &Map.has_key?(&1.read, :degraded)) do
      index = fallback.()
      put_in(index.retrieval_run[:paragraphs], record_paragraphs(index, entries))
    else
      {ctx, entries} = evidenced(ctx, entries, known)
      rank_queries(ctx, entries, Enum.reject(entries, &Map.has_key?(&1.read, :degraded)), mode)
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

    # A sample of her admitted bookmarks, as many as the exploration
    # could place with headroom for those the ranking takes and the
    # budget turns away (kumbukumbu/retrieval#5); never the whole list
    # shuffled.
    # The draw is default context's alone (kumbukumbu/retrieval#11).
    draw =
      if mode == :live and is_nil(ctx.splat), do: draw(ctx, elem(hd(live).list, 1)), else: []

    limits = splat_limits(ctx)

    plain = fn lists ->
      Kumbukumbu.common_recall_select_many(lists, draw, MapSet.new(), limits)
    end

    # A named audience decides each candidate before it can anchor
    # (kumbukumbu/retrieval#15): the withheld never anchor, and the ones
    # that would have are named on the withheld line.
    {select, withheld} = for_audience(ctx, plain, lists)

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
    index = Kumbukumbu.append_doors(index, Kumbukumbu.bookmarks_numbered(ctx.id, doors), doors)

    index
    |> with_holds(ctx.alternatives, fn docs ->
      result = select.(for query <- prepared, do: query.(docs))
      build_index(base, result, slug, seeds, bases)
    end)
    |> Map.put(:withheld, withheld)
  end

  # K, her own when the tool names one (brain/bookmarks#2).
  defp splat_limits(%{splat: %{k: k}}) when is_integer(k),
    do: put_in(Kumbukumbu.common_recall_limits(), [:ranked, :lines], k)

  defp splat_limits(_ctx), do: Kumbukumbu.common_recall_limits()

  defp for_audience(%{audience: %{kind: _} = audience} = ctx, plain, lists) do
    rows = lists |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq_by(& &1.citation)

    {allowed, withheld} =
      Kumbukumbu.splat_decide(ctx.id, Enum.map(rows, &{&1.citation, &1.labels}), audience)

    keep = fn lists ->
      for {words, rows} <- lists,
          do: {words, Enum.filter(rows, &MapSet.member?(allowed, &1.citation))}
    end

    would = for e <- plain.(lists).ranked, into: MapSet.new(), do: e.candidate.citation
    named = Enum.filter(withheld, &MapSet.member?(would, &1["citation"]))
    {&plain.(keep.(&1)), named}
  end

  defp for_audience(_ctx, plain, _lists), do: {plain, []}

  # The draw's sample, made in the query by the turn's seed; a drawn
  # bookmark the first paragraph's list holds is that list's entry, as
  # the selection named it.
  defp draw(ctx, list) do
    listed = Map.new(list, &{&1.citation, &1})

    sample =
      Kumbukumbu.common_recall_bookmark_draw(
        ctx.id,
        MapSet.to_list(ctx.locked),
        ctx.admission,
        ctx.seed,
        draws()
      )

    for b <- sample do
      c = bookmark_candidate(b)
      name = ctx.slug <> ":" <> c.citation
      Map.get(listed, name, %{c | citation: name})
    end
  end

  defp draws do
    limits = Kumbukumbu.common_recall_limits()
    limits.explored.lines * 3 + limits.ranked.lines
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
    {read, known} = reads_with(ctx, text, &chunks(ctx, nil, &1), nil, ctx.known)

    {ctx, [%{prepared: prepared}]} =
      evidenced(ctx, [%{words: text, base: base, read: read}], known)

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
  # the database: her tree, the noun book's history and her household's
  # units. Her documents' words are read later, for the documents some
  # evidence named alone (kumbukumbu/retrieval#5). Each database read
  # among them is its own short transaction; none is open across a
  # round trip.
  @doc false
  def repository_reads(turn, slug) do
    id = turn.resident_id
    # The audience her answer goes to, else none (her dyad): in her dyad her
    # own promoted snapshot is represented by its source, past it by the
    # house's copy. Nothing is cut for it (kumbukumbu/domains#16).
    audience = Map.get(turn, :audience)

    # One tree read for both: the noun book now, the named documents'
    # words later, each by its blobs' shas, through the caches keyed by
    # them (apsu#79).
    files = Seshat.repository_files(id)

    %{
      house: house(turn, slug, audience),
      files: files,
      book: Seshat.noun_book_unrecorded(turn.resident_id, files)
    }
  end

  defp snapshot(turn, slug, carried, held) do
    id = turn.resident_id
    room = room(turn)
    today = AgathosDaimon.local_day(AgathosDaimon.local_zone(id), Clock.now())
    # The audience a composition is made for on purpose, else none: an
    # ordinary turn recalls whole (kumbukumbu/domains#16).
    audience = Map.get(turn, :composed_for)
    locked = Kumbukumbu.memory_locked_sessions(id)
    origins = Map.get(turn, :recall_origins, [])
    house = Map.get(held, :house, @no_house)
    units = house.candidates

    # What a document needs to be one recall may admit, read once: her
    # registered kinds and her identity files' paths.
    {identity, kinds} =
      Oneiroi.Scope.batch(fn -> {AgathosDaimon.identity_context(id), Seshat.kinds(id)} end)

    reading = %{
      id: id,
      room: room,
      today: today,
      locked: locked,
      carried: carried,
      admission:
        Map.put(
          Kumbukumbu.common_recall_admission(id, room, carried),
          :locked,
          MapSet.to_list(locked)
        ),
      # The exploration's draw is made in the query by this seed
      # (kumbukumbu/retrieval#5); a turn may name its own, so a test
      # holds the draw.
      seed: Map.get(turn, :recall_seed) || Base.encode16(:crypto.strong_rand_bytes(8)),
      files: Map.get(held, :files),
      registry: %{
        prefix: Enum.map(identity, &elem(&1, 0)),
        registered: Enum.map(kinds, & &1.kind),
        separate: Kumbukumbu.common_recall_separate_folders()
      },
      dropped: MapSet.new(),
      details: %{}
    }

    # A unit's source document is read with the units, so which of the
    # two represents them (seshat#192) is decided as before; every other
    # document waits for evidence to name it.
    sources = named_documents(reading, for(%{pair: {target, _, _}} <- units, do: target), [])

    # Her own promoted snapshots are admitted here with their sources,
    # read admitted in their statement; every other unit, and her
    # bookmarks, are read admitted where evidence names them.
    admitted =
      Kumbukumbu.common_recall_admit(
        id,
        units,
        room,
        Seshat.house_metadata(house, Enum.map(units, & &1.citation))
      )
      |> Kernel.++(sources)
      |> representatives()
      |> Enum.reject(&(&1.citation in carried))

    named = MapSet.new(sources, & &1.citation)
    {kept, rows} = Enum.split_with(admitted, &MapSet.member?(named, &1.citation))
    kept_names = MapSet.new(kept, & &1.citation)

    reading = %{
      reading
      | dropped: MapSet.difference(named, kept_names),
        details: for(%{detail: d} = k <- kept, is_binary(d), into: %{}, do: {k.citation, d})
    }

    # Her noun history as her holds name it (seshat/library#2); the parts some
    # evidence names are read with what they depend on as the evidence
    # comes in.
    reach =
      Seshat.noun_book_reach(
        id,
        reading.admission,
        room,
        Seshat.annotation_room(turn),
        held.files,
        Map.get(held, :book)
      )

    # Rows that are not the repository's history are mended off the turn,
    # never from a turn that is not a real one.
    if reach.stale and Map.get(turn, :mode) not in [:preview, :trial, :oracle],
      do: Seshat.noun_book_queue_import(id)

    {docs, alternatives} = Seshat.noun_book_docs(reach)
    {shown, extra} = chunked(docs, alternatives, slug, carried)
    shown = Map.new(shown, &{&1.ref, &1.digest})

    # A snapshot represented by its source, or carried, is never read
    # again, nor any the turn holds already (seshat#192).
    held_units = for %{citation: c} <- units, do: c
    held_rows = MapSet.new(rows, & &1.citation)

    house_excluded =
      Enum.uniq(for(c <- held_units, not MapSet.member?(held_rows, c), do: c) ++ carried)

    known =
      Enum.reduce(kept, Map.new(held_units, &{{:record, &1}, nil}), fn k, known ->
        known |> Map.put({:record, k.citation}, k) |> Map.put({:hash, k.citation}, k.revision)
      end)

    recent =
      Kumbukumbu.latest_messages(
        id,
        turn.session_key,
        Config.fetch!(:brain, :transcript_messages)
      )
      |> MapSet.new(& &1.turn_ref)

    Map.merge(reading, %{
      key: turn.session_key,
      mode: Map.get(turn, :mode),
      slug: slug,
      rows: rows,
      house: house,
      house_status: house.status,
      house_excluded: house_excluded,
      docs: docs,
      alternatives: alternatives,
      shown: shown,
      extra_records: extra,
      origins: origins,
      audience: audience,
      # The splat tool's own call (brain/bookmarks#2): K, the expression
      # and the room's limits; nil for default context.
      splat: Map.get(turn, :splat),
      recent: recent,
      corrections: Seshat.transcript_corrections(turn) |> Enum.group_by(&{&1.key, &1.ref}),
      known:
        known
        |> Map.put(:nouns, reach)
        |> Map.put(:noun_docs, {docs, alternatives})
        |> Map.put(:noun_shown, shown)
    })
  end

  # The noun parts the selection shows, each at the digest of its current
  # words, and apart from them the noun parts only a hold's alternative
  # shows, so a held part never takes a place among the nearest the
  # selection itself considers.
  defp chunked(docs, alternatives, slug, carried) do
    parts = fn docs -> Enum.reject(nouns(docs, slug), &(&1.citation in carried)) end
    shown = parts.(docs)
    present = MapSet.new(shown, & &1.citation)

    extra =
      alternatives
      |> Enum.flat_map(fn {_, other} -> parts.(other) end)
      |> Enum.reject(&MapSet.member?(present, &1.citation))
      |> Enum.uniq_by(& &1.citation)

    {chunk_keys(shown), chunk_keys(extra)}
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
  embedding provider is no audience (kumbukumbu/domains#5); nothing
  sealed or private, and nothing from a private session. Each turn still
  admits every record by its room and holds before a chunk can count.
  """
  def embeddable(id) do
    locked = Kumbukumbu.memory_locked_sessions(id)

    rows =
      RecallRecords.journal(id, @far, locked, :all) ++
        RecallRecords.scenes(id, @far, :all) ++
        RecallRecords.positions(id, :all) ++
        RecallRecords.letters(id, locked, :all) ++ nouns(Seshat.noun_book_embeddable(id), "")

    for r <- rows,
        Kumbukumbu.common_recall_embeddable?(r.labels),
        do: %{ref: r.citation, kind: r.kind, words: r.words}
  end

  # A paragraph's reads with its hits found by `find`: read now, or
  # taken from the store (kumbukumbu#252); in a transaction bounded by
  # its batch's (kumbukumbu#251), or by the pool's own. The routes its
  # citations name are read first and outside any transaction, since a
  # citation resolves through the library, which may read the
  # repository over HTTP. `turns` holds the transcript turns and the
  # records earlier paragraphs of the turn already read, answered with
  # the ones this paragraph adds.
  defp reads_with(ctx, words, find, bound, turns) do
    routes = citations(words, ctx)
    opts = if bound, do: [timeout: bound], else: []

    Oneiroi.Scope.batch(
      fn ->
        {hits, read, turns} = find.(turns)
        requested = Enum.map(ctx.origins ++ hits, & &1.target) ++ Enum.map(routes, &elem(&1, 0))
        {rows, turns} = transcripts(ctx, requested, turns)

        {%{words: words, routes: routes, hits: hits, passages: read, turns: rows}, turns}
      end,
      opts
    )
  end

  # A paragraph's list: her bookmarks and units, every record some
  # paragraph's evidence named (kumbukumbu/retrieval#5), its own
  # transcript turns and the noun parts, with its hits and the learned
  # connections the turn read for every paragraph at once.
  defp query(ctx, records, %{words: words, routes: routes, hits: hits, turns: turns}, base, edges) do
    # Her units first, in unit order, as her house lists them.
    {units, records} = Enum.split_with(records, &String.starts_with?(&1.citation, "house/"))
    units = Enum.sort_by(ctx.rows ++ units, &unit_order/1)
    scored = Enum.map(units ++ records ++ turns, &bookmark_score(&1, base))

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

      {Seshat.citation_strip(words), connect(rows, ctx.slug, routes, base, edges)}
    end
  end

  # A unit's name in its citation, `house/<slug>:<unit>@<revision>`.
  defp unit_order(%{citation: "house/" <> rest}) do
    [_slug, unit] = String.split(rest, ":", parts: 2)
    unit |> String.split("@") |> Enum.drop(-1) |> Enum.join("@")
  end

  defp unit_order(row), do: row.citation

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

  defp chunks(_, nil, known), do: {[], :read, known}

  defp chunks(ctx, vector, known) do
    limit = Config.fetch!(:kumbukumbu, :index_considered)
    {passages, read} = passages(ctx, vector, limit)
    {records, known} = record_hits(ctx, vector, limit, known)
    {documents, known} = document_hits(ctx, vector, limit, known)
    house = house_hits(ctx, vector, limit)

    nearest =
      (house ++ passages ++ documents ++ records)
      |> Enum.filter(&is_number(&1.distance))
      |> Enum.sort_by(&{&1.distance, &1.chunk, &1.target})
      |> Enum.take(limit)

    # Read apart, for the holds' alternatives alone (with_chunks keeps
    # each selection to its own records).
    {nearest ++ Kumbukumbu.record_chunks_nearest(ctx.id, vector, ctx.extra_records, limit), read,
     known}
  end

  # A paragraph's nearest record chunks (kumbukumbu/retrieval#6): her
  # chunks a page at a time, the records each page names read and
  # admitted, a chunk counted only at its record's current digest, until
  # the paragraph has as many as it considers.
  defp record_hits(ctx, vector, limit, known) do
    paged(limit, known, &Kumbukumbu.record_chunks_page(ctx.id, vector, &1, &2), fn page, known ->
      targets = for %{target: t} <- page, chunked?(t) or noun_part?(t), do: t
      known = load(ctx, targets, known)
      counted = for hit <- page, current?(ctx, known, hit), do: hit

      {for(hit <- Kumbukumbu.record_chunks_texts(ctx.id, counted), do: Map.delete(hit, :digest)),
       known}
    end)
  end

  defp current?(ctx, known, %{target: target, digest: digest}) do
    case known[{:record, target}] do
      %{words: words} when is_binary(words) -> Kumbukumbu.record_chunks_digest(words) == digest
      _ -> Map.get(Map.get(known, :noun_shown, ctx.shown), target) == digest
    end
  end

  # The kinds common recall admits are memory's one rule (kumbukumbu#217):
  # the records with chunks of their own (kumbukumbu/retrieval#6), read
  # only where some evidence names them; noun parts are the rest, read
  # from the noun book; days already have row owners, and the folders
  # kept to their deliberate surfaces are named there.
  defp chunked?(citation), do: kind(citation) in Kumbukumbu.common_recall_chunked_kinds()

  defp noun_part?(citation),
    do:
      String.starts_with?(
        citation,
        Enum.map(Kumbukumbu.common_recall_noun_part_kinds(), &(&1 <> "/"))
      )

  # The noun parts `names` name read with what they depend on
  # (seshat/library#2), and the docs, alternatives and shown digests over every
  # entry read so far.
  defp noun_load(_ctx, [], known), do: known

  defp noun_load(ctx, names, known) do
    reach = Seshat.noun_book_grow(known.nouns, names)
    {docs, alternatives} = Seshat.noun_book_docs(reach)
    {shown, _extra} = chunked(docs, alternatives, ctx.slug, ctx.carried)

    known
    |> Map.put(:nouns, reach)
    |> Map.put(:noun_docs, {docs, alternatives})
    |> Map.put(:noun_shown, Map.new(shown, &{&1.ref, &1.digest}))
  end

  # The context with the noun docs and alternatives over every entry the
  # turn has read.
  defp with_nouns(ctx, known) do
    {docs, alternatives} = known.noun_docs
    %{ctx | docs: docs, alternatives: alternatives}
  end

  # A paragraph's nearest document chunks, the same way: each page's
  # chunks read with their documents' registrations and admitted in one
  # statement, their words read only once the turn's evidence is in
  # (kumbukumbu/retrieval#5).
  defp document_hits(ctx, vector, limit, known) do
    paged(limit, known, &Seshat.document_chunk_page(ctx.id, vector, &1, &2), fn page, known ->
      pairs = Enum.map(page, &{&1.path, &1.chunk})
      query = Seshat.document_chunks_recall_query(ctx.id, pairs, ctx.registry)
      rows = Kumbukumbu.common_recall_admitted(ctx.id, :own, query, ctx.admission)
      {stubs, known} = documents_known(ctx, rows, known)
      by_pair = Map.new(rows, &{{&1.path, &1.chunk}, &1})

      hits =
        for %{path: path, chunk: chunk} = hit <- page,
            stub = stubs[path],
            row = by_pair[{path, chunk}] do
          %{
            target: stub.citation,
            chunk: chunk,
            text: row.text,
            distance: hit.distance,
            version: %{
              lineage: row.lineage,
              path: row.indexed_path,
              commit: row.indexed_commit,
              digest: row.paragraph_digest
            }
          }
        end

      {hits, known}
    end)
  end

  # Pages of `read`, each `KUMBUKUMBU_PASSAGE_OVERFETCH` times `limit`,
  # at most `KUMBUKUMBU_RECALL_CHUNK_PAGES` of them, `keep` choosing
  # what counts of each, until `limit` count.
  defp paged(limit, known, read, keep) do
    fetch = limit * Config.fetch!(:kumbukumbu, :passage_overfetch)

    pages(
      read,
      keep,
      fetch,
      limit,
      nil,
      Config.fetch!(:kumbukumbu, :recall_chunk_pages),
      [],
      known
    )
  end

  defp pages(_read, _keep, _fetch, limit, _cursor, 0, kept, known),
    do: {Enum.take(kept, limit), known}

  defp pages(read, keep, fetch, limit, cursor, left, kept, known) do
    {page, next} = read.(fetch, cursor)
    {more, known} = keep.(page, known)
    kept = kept ++ more

    if is_nil(next) or length(kept) >= limit,
      do: {Enum.take(kept, limit), known},
      else: pages(read, keep, fetch, limit, next, left - 1, kept, known)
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

    case Kumbukumbu.common_recall_passage_page(
           ctx.id,
           vector,
           size,
           cursor,
           nil,
           {ctx.admission, ctx.recent}
         ) do
      {:error, _} = error -> error
      {page, next} -> passage_hits(ctx, vector, limit, page, next, pages)
    end
  end

  # The page's passages are of turns the doors and the admission let in,
  # in the statement that read them (kumbukumbu/retrieval#5).
  defp passage_hits(ctx, vector, limit, page, next, pages) do
    hits =
      for p <- page, is_number(p.distance), target = "transcript/#{p.session}/#{p.ref}" do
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
      &(&1.ref == f.subject or noun_part?(&1.ref))
    )
  end

  defp nouns(docs, slug) do
    # His statement and a live quoted candidate are offered as her
    # observations are, each naming its kind of words (kumbukumbu/memory#5, #10).
    for doc <- docs,
        not doc.retired,
        part <-
          doc.names ++
            doc.observations ++
            Map.get(doc, :statement, []) ++
            Enum.filter(Map.get(doc, :candidates, []), &(&1["state"] == "live")) do
      [kind, ref] = String.split(part["id"], "/", parts: 2)
      row = candidate(kind, ref, part["text"], part["labels"], part["recorded"])
      origin = if part["op"] == "state", do: "statement", else: part["op"]
      evidence = [%{origin: origin, target: part["id"], path: []}]
      source = if part["source"], do: " " <> slug <> ":" <> part["source"], else: ""
      %{row | source: part["text"] <> source, evidence: evidence}
    end
  end

  # Her house's head and her own promoted snapshots, read once for the
  # turn (seshat/household#5) outside any transaction; every other unit
  # where evidence names it. Nothing is embedded for house words on the
  # turn's path.
  # The preview reads no house.
  defp house(%{mode: :preview}, _, _), do: @no_house
  defp house(turn, slug, audience), do: Seshat.house_turn(turn.resident_id, slug, audience)

  # A paragraph's nearest admitted house passages, read in its budgeted
  # reads with her own (kumbukumbu#251): the vectors already there.
  defp house_hits(%{house: %{house: nil}}, _vector, _limit), do: []

  defp house_hits(ctx, vector, limit),
    do: Seshat.house_nearest(ctx.house, vector, ctx.house_excluded, limit)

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

  defp authored_row(row, admitted, slug) do
    if authored?(row), do: authored_links(row, admitted, slug), else: row
  end

  # A row whose own words may cite: a document (it has a lineage) or a
  # noun part, by memory's one rule for the noun kinds (kumbukumbu#217).
  defp authored?(%{lineage: nil, kind: kind}),
    do: kind in Kumbukumbu.common_recall_noun_part_kinds()

  defp authored?(_row), do: true

  defp authored_links(row, admitted, slug) do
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

  # The named units of her house her recall reaches, read from their
  # rows (seshat/household#5); none represented by its source, none
  # carried.
  defp house_units(_ctx, []), do: []
  defp house_units(ctx, names), do: Seshat.house_named(ctx.house, names, ctx.house_excluded)

  # The named bookmarks, read admitted in one statement
  # (kumbukumbu/retrieval#5): none pinned, none private, none carried and
  # none the room refuses, each labelled by its anchor turn, else its own.
  defp bookmarks(_ctx, []), do: []

  defp bookmarks(ctx, names) do
    numbers =
      for "bookmark/" <> n <- names, {number, ""} <- [Integer.parse(n)], uniq: true, do: number

    ctx.id
    |> Kumbukumbu.common_recall_bookmarks(numbers, MapSet.to_list(ctx.locked), ctx.admission)
    |> Enum.map(&bookmark_candidate/1)
  end

  # A bookmark read admitted (kumbukumbu/retrieval#5) as a candidate.
  defp bookmark_candidate(b),
    do: candidate("bookmark", b.number, b.line, b.labels, b.weighed_at || b.created_at)

  # A listed document, read admitted, as a candidate before its words are
  # read: its citation, labels and lineage, and its registered hash as
  # its revision until its words say what it is.
  defp document_stub(d) do
    %Candidate{
      kind: d.kind,
      citation: d.citation,
      excerpt: "",
      labels: d.labels,
      revision: d.hash,
      lineage: d.lineage,
      path: d.path
    }
  end

  # The admitted documents among `rows` as stubs, none a unit represents
  # (seshat#192), each with what promoted it.
  defp admitted_documents(ctx, rows) do
    for s <- rows |> Enum.uniq_by(& &1.path) |> Enum.map(&document_stub/1),
        not MapSet.member?(ctx.dropped, s.citation) do
      case ctx.details[s.citation] do
        nil -> s
        detail -> %{s | detail: detail}
      end
    end
  end

  # The documents cited by name or reached by lineage, read by their
  # registrations and admitted in one statement (kumbukumbu/retrieval#5).
  defp named_documents(_ctx, [], []), do: []

  defp named_documents(ctx, citations, lineages) do
    wanted = MapSet.new(citations)
    lines = MapSet.new(lineages)

    query =
      Seshat.documents_recall_query(
        ctx.id,
        Enum.flat_map(citations, &paths/1),
        lineages,
        ctx.registry
      )

    rows = Kumbukumbu.common_recall_admitted(ctx.id, :own, query, ctx.admission)

    for s <- admitted_documents(ctx, rows),
        MapSet.member?(wanted, s.citation) or MapSet.member?(lines, s.lineage),
        do: s
  end

  # Where a document cited `kind/ref` may be registered: under its kind's
  # folder or not, with `.md` or without.
  defp paths(citation) do
    rest = citation |> String.split("/", parts: 2) |> List.last()
    Enum.uniq([citation <> ".md", citation, rest <> ".md", rest])
  end

  # Each page's admitted documents, remembered once for the turn: by
  # path, their stubs, and `known` with every one of them read.
  defp documents_known(ctx, rows, known) do
    known =
      ctx
      |> admitted_documents(rows)
      |> Enum.reduce(known, &remember/2)
      |> then(fn known ->
        Enum.reduce(rows, known, &Map.put_new(&2, {:record, &1.citation}, nil))
      end)

    stubs =
      for r <- Enum.uniq_by(rows, & &1.path),
          %Candidate{} = s <- [known[{:record, r.citation}]],
          into: %{},
          do: {r.path, s}

    {stubs, known}
  end

  defp remember(%Candidate{path: path} = s, known) when is_binary(path) do
    known
    |> Map.put_new({:record, s.citation}, s)
    |> Map.put_new({:hash, s.citation}, s.revision)
  end

  defp remember(%Candidate{} = row, known), do: Map.put_new(known, {:record, row.citation}, row)

  defp kind(citation), do: citation |> String.split("/", parts: 2) |> hd()

  # The records `citations` name that the turn has not read yet, read a
  # kind a statement and admitted in it (kumbukumbu/retrieval#5): journal rows,
  # scenes, positions and letters by their keys, documents by their
  # registrations. What the turn holds already, or reads apart, is not
  # read here; a name that reads nothing admitted is known as none.
  defp load(ctx, citations, known) do
    wanted =
      citations
      |> Enum.uniq()
      |> Enum.reject(&(Map.has_key?(known, {:record, &1}) or String.starts_with?(&1, @apart)))

    if wanted == [] do
      known
    else
      {marks, wanted_rest} = Enum.split_with(wanted, &String.starts_with?(&1, "bookmark/"))
      {houses, wanted_rest} = Enum.split_with(wanted_rest, &String.starts_with?(&1, "house/"))
      {parts, wanted_rest} = Enum.split_with(wanted_rest, &noun_part?/1)
      known = noun_load(ctx, parts, known)
      {records, documents} = Enum.split_with(wanted_rest, &chunked?/1)

      rows =
        RecallRecords.admitted(ctx, Enum.group_by(records, &kind/1)) ++
          bookmarks(ctx, marks) ++ house_units(ctx, houses)

      known = Enum.reduce(rows ++ named_documents(ctx, documents, []), known, &remember/2)
      Enum.reduce(wanted, known, &Map.put_new(&2, {:record, &1}, nil))
    end
  end

  # The named documents' words, read together by blob sha with no
  # transaction open, never a document at a time; a document whose words
  # are not in her tree is known as none.
  defp words(ctx, known) do
    stubs = for {{:record, _}, %Candidate{path: p, words: nil} = s} <- known, is_binary(p), do: s

    texts =
      case {stubs, ctx.files} do
        {[], _} -> %{}
        {_, {:ok, tree}} -> Seshat.document_words(ctx.id, tree, Enum.map(stubs, & &1.path))
        _unread -> %{}
      end

    Enum.reduce(stubs, known, fn s, known ->
      row =
        case Map.get(texts, s.path) do
          words when is_binary(words) ->
            ref = String.replace_prefix(s.citation, s.kind <> "/", "")
            row = candidate(s.kind, ref, words, s.labels, Seshat.document_hash(words))
            %{row | lineage: s.lineage, path: s.path, detail: s.detail}

          _ ->
            nil
        end

      Map.put(known, {:record, s.citation}, row)
    end)
  end

  # What every paragraph ranks (kumbukumbu/retrieval#5): the records its
  # evidence and every other paragraph's named (hits, citations and
  # supplied origins), the destinations of the learned connections out
  # of them, read once for the turn, and the records the named documents
  # and noun parts cite, so an authored link is explained as before. Each
  # paragraph then has its list.
  defp evidenced(ctx, entries, known) do
    live = Enum.reject(entries, &Map.has_key?(&1.read, :degraded))

    named =
      Enum.flat_map(live, fn e ->
        Enum.map(e.read.hits, & &1.target) ++
          Enum.map(e.read.routes, &elem(&1, 0)) ++ bookmark_names(e.base)
      end) ++ Enum.map(ctx.origins, & &1.target)

    known = words(ctx, load(ctx, named, known))
    ctx = with_nouns(ctx, known)
    # Learned connections score no anchor (kumbukumbu/retrieval#12): the
    # splat follows them out of the anchors instead (kumbukumbu/retrieval#11).
    edges = []

    {lineages, destinations} =
      edges
      |> Enum.map(& &1.destination)
      |> Enum.uniq()
      |> Enum.split_with(&String.starts_with?(&1, "lineage:"))

    lineages = Enum.map(lineages, &String.replace_prefix(&1, "lineage:", ""))

    known =
      ctx
      |> named_documents([], lineages)
      |> Enum.reduce(load(ctx, destinations, known), &remember/2)
      |> then(&words(ctx, &1))

    ctx = with_nouns(ctx, known)

    cited =
      Enum.flat_map(loaded(known) ++ noun_parts(ctx) ++ ctx.rows, &authored_names(&1, ctx.slug))

    read = words(ctx, load(ctx, cited, known))
    records = loaded(read)
    ctx = with_nouns(ctx, read)
    hits = current_hits(known)

    entries =
      for e <- entries do
        if Map.has_key?(e.read, :degraded) do
          e
        else
          read = Map.update!(e.read, :hits, &Enum.filter(&1, hits))
          prepared = query(ctx, records, read, e.base, edges)
          Map.merge(e, %{prepared: prepared, list: prepared.(ctx.docs)})
        end
      end

    {ctx, entries}
  end

  # Every noun part the docs and the holds' alternatives show.
  defp noun_parts(ctx),
    do: Enum.flat_map([ctx.docs | Enum.map(ctx.alternatives, &elem(&1, 1))], &nouns(&1, ctx.slug))

  # The bookmarks a paragraph's ranked index scored, reached or drew: the
  # ones its evidence names.
  defp bookmark_names(base) do
    numbers =
      Map.keys(Map.get(base, :similarities, %{})) ++
        Map.keys(Map.get(base, :rank_scores, %{})) ++
        Map.get(base, :explored, []) ++ Map.get(base, :seeds, [])

    Enum.map(numbers, &"bookmark/#{&1}") ++ Map.keys(Map.get(base, :paths, %{}))
  end

  defp loaded(known) do
    for({{:record, _}, %Candidate{words: words} = row} <- known, is_binary(words), do: row)
    |> Enum.sort_by(& &1.citation)
  end

  # A document's chunk counts only while its registered hash is the hash
  # of its words now, as when admission was read with its words.
  defp current_hits(known) do
    fn hit ->
      case {hit.version, known[{:hash, hit.target}], known[{:record, hit.target}]} do
        {%{lineage: _}, hash, %Candidate{revision: revision}} when is_binary(hash) ->
          hash == revision

        _ ->
          true
      end
    end
  end

  # The records a document's or a noun part's words cite, as `authored/2`
  # links them.
  defp authored_names(row, slug) do
    for true <- [authored?(row)],
        c <- Seshat.citation_extract(row.source || row.excerpt),
        c.slug == slug,
        is_nil(c[:malformed]),
        name = Toolkit.uses_target(c.kind, Ref.anchored(c)),
        do: name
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

  # The turns named, read admitted in one statement, a row a turn
  # (kumbukumbu/retrieval#5): none of a private session, none the context
  # already shows, none carried and none the room refuses.
  defp read_transcripts(ctx, targets) do
    query = Kumbukumbu.common_recall_turns_query(ctx.id, targets, MapSet.to_list(ctx.recent))

    read =
      for t <- Kumbukumbu.common_recall_admitted(ctx.id, :turn, query, ctx.admission) do
        notes =
          for note <- Map.get(ctx.corrections, {t.session_key, t.turn_ref}, []),
              Enum.any?(t.messages, &(&1["role"] == note.role and &1["hash"] == note.hash)),
              do: note

        row =
          candidate(
            "transcript",
            "#{t.session_key}/#{t.turn_ref}",
            t.words,
            t.labels,
            Seshat.document_hash(t.words)
          )

        {{t.session_key, t.turn_ref}, %{row | corrections: notes}}
      end

    # A target that opened no turn (none of hers, ineligible, refused, or
    # another kind) is known as none, and read no more.
    for {pair, row} <- read,
        into: Map.new(targets, &{&1, nil}),
        do: {row.citation, %{pair: pair, row: row}}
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

  defp connect(rows, slug, routes, base, edges) do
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

    Kumbukumbu.common_recall_connect_read(slug, rows, targets, edges)
  end

  # ---- the splat (kumbukumbu/retrieval#11) ----

  @no_anchors %{
    nothing_to_compare: "there was nothing to compare",
    no_embedding: "no embedding came back for the words",
    search_unavailable: "search was unavailable",
    nothing_close: "nothing was close enough"
  }

  @doc """
  Default context with no anchors (kumbukumbu/retrieval#11): `reason` is
  `:nothing_to_compare` (no recall text, blank words), `:no_embedding`,
  `:search_unavailable` or `:nothing_close`. The draw still builds (but
  in a preview, which draws nothing); no traversal runs, and nothing is
  listed by recency in the anchors' place.
  """
  @spec no_anchors(map(), String.t(), [String.t()], atom()) :: map()
  def no_anchors(turn, slug, carried, reason) do
    id = turn.resident_id
    room = room(turn)
    locked = Kumbukumbu.memory_locked_sessions(id)

    ctx = %{
      id: id,
      slug: slug,
      locked: locked,
      admission:
        id
        |> Kumbukumbu.common_recall_admission(room, carried)
        |> Map.put(:locked, MapSet.to_list(locked)),
      seed: Map.get(turn, :recall_seed) || Base.encode16(:crypto.strong_rand_bytes(8))
    }

    # The draw is default context's alone, never the tool's
    # (kumbukumbu/retrieval#11).
    draw =
      if Map.get(turn, :mode) == :preview or Map.has_key?(turn, :splat),
        do: [],
        else: draw(ctx, [])

    result =
      Kumbukumbu.common_recall_select_many(
        [],
        draw,
        MapSet.new(),
        Kumbukumbu.common_recall_limits()
      )

    base = %{
      seeds: [],
      explored: [],
      included: [],
      left_out: 0,
      considered: 0,
      paths: %{},
      reports: %{},
      doors: [],
      near_misses: [],
      traversal: nil,
      house_status: :ready
    }

    base
    |> build_index(result, slug, [], [])
    |> Map.merge(%{noun_holds: [], doors: []})
    |> no_anchor_index(reason)
  end

  defp finish(_turn, _slug, %{splat: _} = index, _queries, _carried), do: index

  defp finish(_turn, _slug, %{common: []} = index, queries, _carried) do
    reason =
      if Enum.all?(queries, &is_nil(elem(&1, 1))), do: :no_embedding, else: :nothing_close

    no_anchor_index(index, reason)
  end

  defp finish(turn, slug, index, _queries, carried) do
    full = &full(slug, &1)
    reports = index[:reports] || %{}
    anchors = Enum.map(index.common, &anchor(&1, reports, full))

    result =
      Kumbukumbu.memory_splat(
        turn.resident_id,
        turn.session_key,
        anchors,
        [
          draws: Enum.map(index.draws, &full.(&1.target)),
          carried: Enum.map(carried, full),
          audience: Map.get(turn, :composed_for),
          withheld: Map.get(index, :withheld, []),
          room: room(turn)
        ] ++ expression_opts(turn)
      )

    splatted(turn, slug, index, anchors, result)
  end

  @doc """
  A splat's run taken up again (kumbukumbu/traversal#6): its own
  `anchors` (as `Oneiroi.Kumbukumbu.memory_splat/4` takes them), each
  checked again under her rights now and dropped, never replaced, where
  she can no longer open it; `draws` as citation sources; `carried`
  never shown again; in `room` and for the turn's audience
  (`composed_for`), by the turn's expression and limits (`splat`).
  Answers the run's record with each record's labels, as `assemble/5`'s
  traversal carries it, or `:none` when no anchor or draw is left.
  """
  @spec continue_splat(map(), String.t(), [map()], keyword()) ::
          %{expression: String.t(), record: map()} | :none
  def continue_splat(turn, slug, anchors, opts) do
    result =
      Kumbukumbu.memory_splat(
        turn.resident_id,
        turn.session_key,
        anchors,
        [
          draws: Keyword.get(opts, :draws, []),
          carried: Keyword.get(opts, :carried, []),
          audience: Map.get(turn, :composed_for),
          room: Keyword.fetch!(opts, :room),
          recheck: true
        ] ++ expression_opts(turn)
      )

    s = result.record["splat"]

    if s["anchors"] == [] and s["draws"] == [] do
      :none
    else
      local = &unslug(slug, &1)

      keys =
        Enum.map(s["anchors"] ++ s["placed"] ++ (s["waypoints"] || []), &local.(&1["citation"])) ++
          Enum.map(s["draws"] || [], local)

      metas = splat_metas(turn.resident_id, keys)
      labels = &(get_in(metas, [local.(&1["citation"]), :labels]) || [])

      record =
        result.record
        |> update_in(["splat", "anchors"], fn as ->
          Enum.map(as, &Map.put(&1, "labels", labels.(&1)))
        end)
        |> update_in(["splat", "placed"], fn ps ->
          Enum.map(ps, &Map.put(&1, "labels", labels.(&1)))
        end)
        |> update_in(["splat", "waypoints"], fn ws ->
          Enum.map(ws || [], &Map.put(&1, "labels", labels.(&1)))
        end)
        |> update_in(["splat", "draw_labels"], fn ds ->
          Enum.map(ds || [], &Map.put(&1, "labels", labels.(&1)))
        end)

      %{expression: result.expression, record: record}
    end
  end

  # The expression the splat runs and whose it is (kumbukumbu/retrieval#11):
  # the tool's call's, else her own default from her next turn on, else the
  # platform's; and the tool's limits and audience as she named it.
  defp expression_opts(turn) do
    case Map.get(turn, :splat) do
      %{} = s ->
        Enum.reject(
          [
            branches: s[:branches],
            whose: s[:whose],
            limits: s[:limits],
            audience_name: s[:audience_name]
          ],
          &is_nil(elem(&1, 1))
        )

      nil ->
        case Kumbukumbu.splat_default(turn.resident_id) do
          %{branches: [_ | _] = branches} -> [branches: branches, whose: "hers"]
          _platform -> []
        end
    end
  end

  # The room the turn's recall is read in (kumbukumbu/retrieval#14):
  # default context's, the conversation's current domain and the common
  # room; the splat tool's, every domain of hers (`recall_room: :all`),
  # as a traversal she writes reads.
  defp room(%{recall_room: :all}), do: :all
  defp room(turn), do: Kumbukumbu.domain_now(turn.resident_id, turn.session_key)

  defp full(_slug, "house/" <> _ = target), do: target
  defp full(slug, target), do: slug <> ":" <> target

  defp unslug(slug, citation), do: String.replace_prefix(citation, slug <> ":", "")

  # An anchor's why (kumbukumbu/retrieval#11): cited in the turn's words,
  # brought by a report's face, or its similarity.
  defp anchor(e, reports, full) do
    why =
      cond do
        Enum.any?(e.origins, &(&1[:origin] == "cited")) -> "cited"
        Map.has_key?(reports, e.target) -> "report"
        true -> "similar"
      end

    similarity =
      e.pairs
      |> Enum.map(& &1[:similarity])
      |> Enum.filter(&is_number/1)
      |> Enum.max(fn -> nil end)

    %{
      citation: full.(e.target),
      why: why,
      similarity: similarity || (why == "similar" && e.score) || nil,
      paragraph: e.paragraph,
      filing: filing(reports[e.target])
    }
  end

  defp filing(n) when is_integer(n), do: n
  defp filing(%{"filing" => n}), do: n
  defp filing([%{"filing" => n} | _]), do: n
  defp filing(_), do: nil

  defp anchor_why(%{why: "cited"}), do: "cited in this turn"
  defp anchor_why(%{why: "report", filing: nil}), do: "brought by a report"
  defp anchor_why(%{why: "report", filing: n}), do: "brought by report #{n}"

  defp anchor_why(%{similarity: s}) when is_number(s),
    do: "similar #{:erlang.float_to_binary(s * 1.0, decimals: 2)}"

  defp anchor_why(_anchor), do: "similar"

  defp reached_piece(p, target, metas),
    do: %{
      ref: target,
      lineage: nil,
      decision: nil,
      labels: get_in(metas, [target, :labels]) || [],
      text: p.line <> " — " <> p.why
    }

  # A reached record's return (kumbukumbu#159): every route it came by.
  defp reached_entry(p, target, metas, reached),
    do: %{
      target: target,
      origins: reached.(p.routes),
      revision: get_in(metas, [target, :revision]),
      labels: get_in(metas, [target, :labels]) || [],
      score: p.rating,
      budget: %{outcome: :reached},
      lineage: nil,
      deduplicated: length(p.routes) > 1,
      paragraph: nil,
      pairs: [],
      projection: "common-2"
    }

  # The index as the splat leaves it: the anchors with their why-lines,
  # then the reached room, its cut line, the doors and the footer; each
  # placed record one return of the turn with every route it came by
  # (kumbukumbu#159, kumbukumbu/edges#3); the run on the turn
  # (kumbukumbu/traversal#6).
  defp splatted(turn, slug, index, anchors, result) do
    local = &unslug(slug, &1)
    keys = Enum.map(result.placed, &local.(&1.citation))
    waypoints = Enum.map(Map.get(result, :waypoints, []), local)
    metas = splat_metas(turn.resident_id, keys ++ waypoints)

    routes_of = fn citation -> Map.get(result.routes, citation, []) end

    reached = fn routes ->
      for r <- routes, r.steps != [], do: %{origin: "reached", path: wire(r, local)}
    end

    common =
      Enum.map(index.common, fn e ->
        %{e | origins: Enum.uniq(e.origins ++ reached.(routes_of.(full(slug, e.target))))}
      end) ++ Enum.map(result.placed, &reached_entry(&1, local.(&1.citation), metas, reached))

    draws =
      Enum.map(index.draws, fn e ->
        %{e | origins: Enum.uniq(e.origins ++ reached.(routes_of.(full(slug, e.target))))}
      end)

    whys = Map.new(anchors, &{local.(&1.citation), anchor_why(&1)})

    anchor_pieces =
      Enum.map(index.pieces, &%{&1 | text: &1.text <> " — " <> (whys[&1.ref] || "similar")})

    reached_pieces = Enum.map(result.placed, &reached_piece(&1, local.(&1.citation), metas))
    # A waypoint a route names joins under its own labels, beside the
    # line that names it (kumbukumbu/domains#17).
    waypoint_pieces = Enum.flat_map(result.placed, &waypoint_pieces(&1, local, metas))

    {_head, tail} = split_footer(index.text)
    room = if result.placed == [], do: [result.text], else: ["Reached from them:", result.text]
    text = Enum.join(Enum.map(anchor_pieces, & &1.text) ++ room, "\n") <> "\n\n" <> tail
    reached_numbers = for "bookmark/" <> n <- keys, do: String.to_integer(n)

    seeds =
      for %{why: "similar", citation: c} <- anchors,
          "bookmark/" <> n <- [local.(c)],
          do: String.to_integer(n)

    record =
      result.record
      |> put_in(["splat", "doors"], doors(index, slug))
      |> labelled_record(index, local, metas)

    Map.merge(index, %{
      text: text,
      tokens: Kumbukumbu.index_tokens(text),
      pieces: anchor_pieces ++ reached_pieces ++ waypoint_pieces,
      common: common,
      draws: draws,
      included: index.included ++ reached_numbers,
      seeds: seeds,
      traversal: [%{expression: result.expression, record: record}],
      splat: %{
        reason: nil,
        time_cut: result.time_cut,
        placed: length(result.placed),
        cut: length(result.cuts)
      }
    })
  end

  # Each anchor and draw with its own labels, as it was returned, and each
  # reached record and waypoint with its own (kumbukumbu/traversal#6).
  defp labelled_record(record, index, local, metas) do
    piece_labels = Map.new(index.pieces, &{&1.ref, &1.labels})
    draw_labels = Map.new(index.draws, &{&1.target, &1.labels || []})
    meta_labels = &(get_in(metas, [local.(&1["citation"]), :labels]) || [])

    record
    |> update_in(["splat", "anchors"], fn anchors ->
      Enum.map(anchors, &Map.put(&1, "labels", piece_labels[local.(&1["citation"])] || []))
    end)
    |> update_in(["splat", "placed"], fn placed ->
      Enum.map(placed, &Map.put(&1, "labels", meta_labels.(&1)))
    end)
    |> update_in(["splat", "waypoints"], fn ws ->
      Enum.map(ws || [], &Map.put(&1, "labels", meta_labels.(&1)))
    end)
    |> update_in(["splat", "draw_labels"], fn ds ->
      Enum.map(ds || [], &Map.put(&1, "labels", draw_labels[local.(&1["citation"])] || []))
    end)
  end

  # The metadata of the reached records and waypoints: hers in one batch,
  # a house unit by name, never the house whole (kumbukumbu/retrieval#7).
  defp splat_metas(_id, []), do: %{}

  defp splat_metas(id, keys) do
    {houses, own} = keys |> Enum.uniq() |> Enum.split_with(&String.starts_with?(&1, "house/"))

    Map.merge(
      if(own == [], do: %{}, else: Kumbukumbu.common_recall_metadata_many(id, own)),
      if(houses == [], do: %{}, else: Seshat.house_metadata_named(id, houses))
    )
  end

  defp waypoint_pieces(p, local, metas) do
    shown = local.(p.citation)

    for r <- p.routes,
        w <- Kumbukumbu.traversal_splat_route_names(r),
        target = local.(w),
        target != shown,
        uniq: true,
        do: %{reached_piece(p, target, metas) | ref: target}
  end

  defp wire(route, local) do
    Enum.map(route.steps, fn s ->
      %{"from" => local.(s.from), "to" => local.(s.to), "type" => s.type, "label" => s.label}
    end)
  end

  # The doors the anchors met, by number and domain (kumbukumbu/retrieval#14).
  defp doors(index, slug) do
    line =
      index.text
      |> String.split("\n")
      |> Enum.find("", &String.starts_with?(&1, "Nearby in another domain:"))

    named =
      Map.new(Regex.scan(~r/#(\d+) \(([^)]*)\)/, line), fn [_, n, d] ->
        {String.to_integer(n), d}
      end)

    for n <- index[:doors] || [],
        do: %{"citation" => full(slug, "bookmark/#{n}"), "domain" => named[n]}
  end

  defp split_footer(text) do
    case String.split(text, "\n\n", parts: 2) do
      [head, tail] -> {head, tail}
      [only] -> {"", String.trim_leading(only, "\n")}
    end
  end

  # No anchors (kumbukumbu/retrieval#11): the reason in the room's one
  # line, the draw kept, no traversal and no list in their place.
  defp no_anchor_index(index, reason) do
    {_head, tail} = split_footer(index.text)
    tail = String.replace_prefix(tail, "0 more not shown; ", "")
    text = "No anchors: #{@no_anchors[reason]}.\n\n" <> tail

    Map.merge(index, %{
      text: text,
      tokens: Kumbukumbu.index_tokens(text),
      pieces: [],
      seeds: [],
      traversal: [],
      splat: %{reason: reason, time_cut: false, placed: 0, cut: 0}
    })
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
