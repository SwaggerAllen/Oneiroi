defmodule Oneiroi.Kumbukumbu.RetrievalStore.Queries do
  @moduledoc """
  The retrieval tables' queries behind the retrieval store's facade,
  `Oneiroi.Kumbukumbu.RetrievalStore`.
  """

  import Ecto.Query, only: [from: 2, dynamic: 1, dynamic: 2, subquery: 1, with_cte: 3]

  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  require Logger

  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Apsu.Nearest.Order
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Error
  require Order

  alias Oneiroi.Kumbukumbu.ConversationStore.{
    Message,
    Session
  }

  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables

  alias Oneiroi.Kumbukumbu.RetrievalStore.{
    Admission,
    CitationEdge,
    Edge,
    Passage,
    RecordChunk,
    RetrievalCount,
    RetrievalUse,
    Vector
  }

  alias Oneiroi.Repo
  @doc "The turns that actually returned a filing's record, newest first (seshat#187)."
  def report_acts(id, number) do
    rows =
      Repo.all(
        from(u in Oneiroi.Kumbukumbu.RetrievalStore.ReportAct,
          where: u.resident_id == ^id and u.filing == ^number,
          order_by: [desc: u.at, desc: u.turn_ref],
          select: {u.turn_ref, u.record}
        )
      )

    for {ref, r} <- rows do
      record = %{
        target: r["target"],
        how: r["how"],
        origin: "report",
        filing: number,
        paths: []
      }

      %{turn_ref: ref, records: [record]}
    end
  end

  @doc """
  Each target retrieval has touched, with how many times it was
  considered, returned and used, and when it was last returned and last
  used; `kind` narrows to targets of one kind (`bookmark`), `target` to
  one. Counted across sessions under the scope, so the resident's read is
  everything and a witness's is the sessions they are party to. Read
  from the running counts (kumbukumbu#123), a row per resident, party
  and target, summed by target as the uses were counted.
  """
  @carried ~w(promised)

  @spec retrieval_counts(keyword()) :: [map()]
  def retrieval_counts(opts \\ []) do
    query =
      from(c in RetrievalCount,
        where: ^tenant(:both),
        group_by: c.target,
        select: %{
          target: c.target,
          considered: type(sum(c.considered), :integer),
          returned: type(sum(c.returned), :integer),
          carried: type(sum(c.carried), :integer),
          used: type(sum(c.used), :integer),
          read: type(sum(c.read), :integer),
          last_read_at: max(c.last_read_at),
          last_returned_at: max(c.last_returned_at),
          last_used_at: max(c.last_used_at)
        }
      )

    query =
      case opts[:resident_id] do
        nil -> query
        id -> from(c in query, where: c.resident_id == ^id)
      end

    query =
      case opts[:kind] do
        nil -> query
        kind -> from(c in query, where: like(c.target, ^"#{kind}/%"))
      end

    query =
      case opts[:target] do
        nil -> query
        target -> from(c in query, where: c.target == ^target)
      end

    rows = Repo.all(query)
    if opts[:last_turn], do: last_turn(rows, opts[:resident_id]), else: rows
  end

  defp last_turn(rows, id) do
    names = Enum.map(rows, & &1.target)

    query =
      from(u in RetrievalUse,
        where: ^tenant(:both),
        where: u.target in ^names and u.stage != "feedback",
        distinct: u.target,
        order_by: [asc: u.target, desc: u.at, desc: u.turn_ref],
        select: {u.target, u.turn_ref}
      )

    scoped = if id, do: from(u in query, where: u.resident_id == ^id), else: query
    latest = Map.new(Repo.all(scoped))
    Enum.map(rows, &Map.put(&1, :last_turn_ref, latest[&1.target]))
  end

  @doc """
  The counts a set of new uses adds, one entry per target (kumbukumbu#123):
  what the fold adds to `kumbukumbu_retrieval_count`. A section loaded
  whole on every turn (`promised`, every open commitment) was never
  chosen, so it is carried, not considered or returned (kumbukumbu#52).
  The backfill migration (`20261201000300`) is this in SQL.
  """
  @spec count_uses([%{target: String.t(), stage: String.t(), via: String.t(), at: DateTime.t()}]) ::
          [map()]
  def count_uses(uses) do
    uses
    |> Enum.reject(&(&1.stage == "feedback"))
    |> Enum.group_by(& &1.target)
    |> Enum.map(fn {target, rows} ->
      %{
        target: target,
        considered: Enum.count(rows, &(&1.stage == "considered" and &1.via not in @carried)),
        returned: Enum.count(rows, &(&1.stage == "returned" and &1.via not in @carried)),
        carried:
          Enum.count(
            rows,
            &(&1.stage == "carried" or (&1.stage == "returned" and &1.via in @carried))
          ),
        used: Enum.count(rows, &(&1.stage == "used")),
        read: Enum.count(rows, &(&1.stage == "read")),
        last_read_at: latest(rows, "read"),
        last_returned_at: latest(rows, "returned"),
        last_used_at: latest(rows, "used")
      }
    end)
  end

  defp latest(rows, stage) do
    case for(r <- rows, r.stage == stage, do: r.at) do
      [] -> nil
      ats -> Enum.max(ats, DateTime)
    end
  end

  def historical_receipts(id, targets) do
    Repo.all(
      from(u in RetrievalUse,
        where: u.resident_id == ^id and u.target in ^targets and u.stage != "feedback",
        order_by: [u.at, u.turn_ref, u.position],
        select: map(u, [:session_key, :turn_ref, :target, :stage, :via, :at, :evidence])
      )
    )
  end

  def retrieval_residents do
    Repo.all(
      from(c in RetrievalCount, where: ^tenant(:both), distinct: true, select: c.resident_id)
    )
  end

  @doc "Retrieval facts visible to the current scope for one turn."
  def retrieval_evidence(id, turn_ref) do
    Repo.all(
      from(u in RetrievalUse,
        where: u.resident_id == ^id and u.turn_ref == ^turn_ref and u.stage != "feedback",
        order_by: [u.at, u.position],
        select: map(u, [:target, :stage, :via, :at, :evidence])
      )
    )
  end

  # ---- memory ----

  @doc "The learned edges out of `froms`, as stored, which is their weight (kumbukumbu#160: no decay on read), from the table the readers read (kumbukumbu#129, #162)."
  @spec edges_from([pos_integer()]) :: [map()]
  def edges_from([]), do: []

  def edges_from(froms) do
    tables = EdgeTables.read()

    Repo.all(
      from(e in {tables.edge, Edge},
        where: ^tenant(),
        where: e.from_number in ^froms,
        select: %{from_number: e.from_number, to_number: e.to_number, w: e.w}
      )
    )
  end

  @doc "One turn's learning record, from the refold's generation (kumbukumbu#161, #162), or nil."
  @spec turn_learning(String.t()) :: Oneiroi.Kumbukumbu.RetrievalStore.TurnLearning.t() | nil
  def turn_learning(turn_ref) do
    tables = EdgeTables.of(4)

    Repo.one(
      from(t in {tables.turn, Oneiroi.Kumbukumbu.RetrievalStore.TurnLearning},
        where: ^tenant(),
        where: t.turn_ref == ^turn_ref
      )
    )
  end

  @doc "What a turn cited as used (kumbukumbu#157), `%{target, source}` in target order, from the refold's generation."
  @spec use_citations(String.t(), String.t()) :: [map()]
  def use_citations(session_key, turn_ref) do
    tables = EdgeTables.of(4)

    Repo.all(
      from(c in {tables.use_citation, Oneiroi.Kumbukumbu.RetrievalStore.UseCitation},
        where: ^tenant(),
        where: c.session_key == ^session_key and c.turn_ref == ^turn_ref,
        order_by: c.target,
        select: %{target: c.target, source: c.source}
      )
    )
  end

  @doc "The completed feedback record of a turn, under the current resident scope."
  @spec settled_feedback(String.t(), String.t() | nil) :: struct() | nil
  def settled_feedback(turn_ref, session_key \\ nil) do
    query =
      from(f in Oneiroi.Kumbukumbu.RetrievalStore.TurnFeedback,
        where: ^tenant(),
        where: f.turn_ref == ^turn_ref
      )

    query =
      if session_key, do: from(f in query, where: f.session_key == ^session_key), else: query

    Repo.one(from(f in query, limit: 1))
  end

  @doc """
  The settled feedback of `resident_id`'s turns among `turn_refs`, in
  one read (a letter page's citations): every row, ordered by turn and
  conversation, for the caller to pick from as `settled_feedback/2` does.
  """
  @spec settled_feedbacks(String.t(), [String.t()]) :: [struct()]
  def settled_feedbacks(_resident_id, []), do: []

  def settled_feedbacks(resident_id, turn_refs),
    do:
      Repo.all(
        from(f in Oneiroi.Kumbukumbu.RetrievalStore.TurnFeedback,
          where: f.resident_id == ^resident_id and f.turn_ref in ^turn_refs,
          order_by: [f.turn_ref, f.session_key]
        )
      )

  @doc "How many use-citations (`:use_citation`) or turn connections (`:turn_edge`) the refold's generation holds (kumbukumbu#162)."
  @spec count_generation_4(:use_citation | :turn_edge) :: non_neg_integer()
  def count_generation_4(table) do
    source = Map.fetch!(EdgeTables.of(4), table)
    Repo.one(from(r in source, select: count()))
  end

  @doc "Every turn's learning record of the refold's generation (kumbukumbu#162), oldest first."
  def turn_learnings do
    tables = EdgeTables.of(4)

    Repo.all(
      from(t in {tables.turn, Oneiroi.Kumbukumbu.RetrievalStore.TurnLearning},
        where: ^tenant(),
        order_by: [t.at, t.turn_ref]
      )
    )
  end

  @doc "Every learned edge of a generation's table, as stored: `{from, to, w}`."
  def learned_edges(generation) do
    tables = EdgeTables.of(generation)

    Repo.all(
      from(e in {tables.edge, Edge},
        where: ^tenant(),
        order_by: [e.from_number, e.to_number],
        select: {e.from_number, e.to_number, e.w}
      )
    )
  end

  @doc "The citations' contributions out of these bookmarks, summed by edge (kumbukumbu#53), from the generation the readers read (kumbukumbu#129)."
  def citation_edges_from([]), do: []

  def citation_edges_from(froms) do
    tables = EdgeTables.read()

    Repo.all(
      from(c in {tables.citation, CitationEdge},
        where: ^tenant(),
        where: c.from_number in ^froms,
        group_by: [c.from_number, c.to_number],
        select: %{from_number: c.from_number, to_number: c.to_number, w: sum(c.w)}
      )
    )
  end

  @doc "Which of these messages of the resident's already have passages (their first part), as `{session_key, sent_at, hash}`."
  @spec passaged(String.t(), [Message.t()]) :: MapSet.t()
  def passaged(_resident_id, []), do: MapSet.new()

  def passaged(resident_id, messages) do
    {keys, sents, hashes} = keyed(messages)

    from(p in Passage,
      join:
        k in fragment(
          "SELECT * FROM unnest(?::text[], ?, ?::text[]) AS k(session_key, sent_at, hash)",
          ^keys,
          type(^sents, {:array, :utc_datetime_usec}),
          ^hashes
        ),
      on: p.session_key == k.session_key and p.sent_at == k.sent_at and p.hash == k.hash,
      where: p.resident_id == ^resident_id and p.part == 0 and p.paragraph,
      select: {p.session_key, p.sent_at, p.hash}
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # Messages' keys as three arrays, unnested back into rows in one
  # statement however many there are (`passaged/2`, `mark_embedded/3`).
  defp keyed(messages) do
    {Enum.map(messages, & &1.session_key), Enum.map(messages, & &1.sent_at),
     Enum.map(messages, & &1.hash)}
  end

  def replace_passages(_id, [], _rows), do: :ok

  def replace_passages(id, messages, rows) do
    {keys, sents, hashes} = keyed(messages)

    Repo.delete_all(
      from(p in Passage,
        join:
          k in fragment(
            "SELECT * FROM unnest(?::text[], ?, ?::text[]) AS k(session_key, sent_at, hash)",
            ^keys,
            type(^sents, {:array, :utc_datetime_usec}),
            ^hashes
          ),
        on: p.session_key == k.session_key and p.sent_at == k.sent_at and p.hash == k.hash,
        where: p.resident_id == ^id
      )
    )

    put_passages(rows)
  end

  @doc "Puts passages, a message's parts at once."
  def put_passages([]), do: :ok

  def put_passages(rows) do
    rows
    |> Enum.chunk_every(500)
    |> Enum.each(fn chunk ->
      Repo.insert_all(Passage, chunk,
        on_conflict: {:replace, [:text, :model, :embedding, :at, :paragraph]},
        conflict_target: [:resident_id, :session_key, :sent_at, :hash, :part]
      )
    end)
  end

  @doc """
  The passages of the model nearest a vector within a domain and the
  common room, or across every one (`within/2`), nearest first and then
  by their key; `opts` narrows by `from`/`to`/`role`, and `witness: true`
  leaves a private, unshared session and a sealed turn out (janus#70).

  A deliberate search, so exact (kumbukumbu#245, apsu#83): each round
  ranks her passages by their exact distances on the passage table alone,
  `limit` times `KUMBUKUMBU_PASSAGE_OVERFETCH` of them past the last
  round's, and reads the doors (the domain, the witness's) for those
  candidates' messages alone; a round the doors leave short takes the
  next, twice as many, until `limit` pass or none is left. The rounds
  together are the one ordered list, as the recall's pages are
  (kumbukumbu#247). With `approximate: true` (the search's fallback, run
  inside `Oneiroi.Apsu.Nearest.scanning/2`), each round's candidates are
  her paragraph passages in the passage index's order, put in order again
  by their exact distances.
  """
  def nearest_passages(vector, model, within, limit, opts \\ []) do
    fetch = limit * Oneiroi.Config.fetch!(:kumbukumbu, :passage_overfetch)
    {approximate, opts} = Keyword.pop(opts, :approximate, false)

    search_rounds(
      %{
        vector: vector,
        model: model,
        within: within,
        opts: opts,
        approximate: approximate == true
      },
      limit,
      fetch,
      nil,
      []
    )
  end

  defp search_rounds(q, limit, fetch, cursor, acc) do
    candidates = search_candidates(q, fetch, cursor)
    {taken, next} = passage_edge(candidates, fetch)
    acc = acc ++ search_doors(q, taken)

    cond do
      length(acc) >= limit -> Enum.take(acc, limit)
      is_nil(next) -> acc
      true -> search_rounds(q, limit, fetch * 2, next, acc)
    end
  end

  @doc false
  # Her nearest passages of the model past the cursor, narrowed by what
  # the passage itself carries, from the passage table alone: exactly, or
  # asked for approximate (kumbukumbu#245), her paragraph passages in the
  # passage index's order, put in order again by their exact distances.
  def search_candidates(%{approximate: true} = q, fetch, cursor) do
    nearest =
      from(p in search_base(q, cursor),
        where: p.paragraph,
        order_by: Order.distance(p.embedding, ^q.vector),
        limit: ^fetch
      )

    Repo.all(
      from(c in subquery(nearest),
        order_by: [c.distance, c.session_key, c.sent_at, c.hash, c.part]
      ),
      Nearest.savepoint()
    )
  end

  def search_candidates(q, fetch, cursor) do
    from(p in search_base(q, cursor),
      order_by: [
        # oneiroi:allow vector_index a search she asks for reads exactly within its bound (kumbukumbu#245, apsu#83)
        cosine_distance(p.embedding, ^q.vector),
        p.session_key,
        p.sent_at,
        p.hash,
        p.part
      ],
      limit: ^fetch
    )
    |> Repo.all(Nearest.savepoint())
  end

  defp search_base(q, cursor) do
    from(p in Passage,
      where: ^tenant(),
      where: p.model == ^q.model,
      where: ^passage_after(cursor, q.vector),
      select: %{
        session_key: p.session_key,
        turn_ref: p.turn_ref,
        sent_at: p.sent_at,
        hash: p.hash,
        part: p.part,
        role: p.role,
        text: p.text,
        distance: cosine_distance(p.embedding, ^q.vector)
      }
    )
    |> passage_narrowed(q.opts)
  end

  # The meaning leg narrows as the phrase leg does (kumbukumbu#96): a day
  # range in her zone, whose words (`role`), each on the passage itself.
  defp passage_narrowed(query, opts) do
    Enum.reduce(opts, query, fn
      {:from, %DateTime{} = at}, q -> from(p in q, where: p.sent_at >= ^at)
      {:to, %DateTime{} = at}, q -> from(p in q, where: p.sent_at < ^at)
      {:role, role}, q when role in ["user", "assistant"] -> from(p in q, where: p.role == ^role)
      _other, q -> q
    end)
  end

  # The candidates whose message passes the doors, in their order: the
  # domain, and for a witness (janus#70) no private, unshared session and
  # no sealed turn, as his every search of her (kumbukumbu#28, #95). Read
  # for the candidates' messages alone.
  defp search_doors(_q, []), do: []

  defp search_doors(q, candidates) do
    passed =
      from(m in Message,
        join:
          c in fragment(
            "SELECT * FROM unnest(?::text[], ?::timestamp[], ?::text[]) AS c(session_key, sent_at, hash)",
            ^Enum.map(candidates, & &1.session_key),
            type(^Enum.map(candidates, & &1.sent_at), {:array, :utc_datetime_usec}),
            ^Enum.map(candidates, & &1.hash)
          ),
        on: m.session_key == c.session_key and m.sent_at == c.sent_at and m.hash == c.hash,
        where: ^tenant(),
        where: ^passage_within(q.within),
        select: {m.session_key, m.sent_at, m.hash}
      )
      |> witnessed(Keyword.get(q.opts, :witness) == true)
      |> Repo.all(Nearest.savepoint())
      |> MapSet.new()

    for c <- candidates,
        MapSet.member?(passed, {c.session_key, c.sent_at, c.hash}),
        do: Map.drop(c, [:part])
  end

  defp witnessed(query, false), do: query

  defp witnessed(query, true),
    do:
      from(m in query,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: (s.private == false or s.shared == true) and m.sealed == false
      )

  defp passage_within(:any), do: dynamic(true)
  defp passage_within({:domain, nil}), do: dynamic([m], is_nil(m.domain))

  defp passage_within({:domain, %{person: person, domain: domain}}),
    do:
      dynamic(
        [m],
        is_nil(m.domain) or (m.domain_person == ^person and m.domain == ^domain)
      )

  @doc "The madeleine's rows, by kind and number."
  @spec vectors() :: [Vector.t()]
  def vectors, do: Repo.all(from(v in Vector, where: ^tenant(), order_by: [v.kind, v.number]))

  @doc "Each row of the madeleine's index without its embedding: what a refresh compares (kind, number, hash, model)."
  def vector_keys,
    do:
      Repo.all(
        from(v in Vector,
          where: ^tenant(),
          order_by: [v.kind, v.number],
          select: %{kind: v.kind, number: v.number, hash: v.hash, model: v.model}
        )
      )

  # ---- record chunks (kumbukumbu/retrieval#4) ----

  @doc "Each chunked record's digest and model, read off its first chunk: no words, no vectors."
  def record_chunk_versions(id) do
    Repo.all(
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.ordinal == 0,
        select: %{ref: c.ref, digest: c.digest, model: c.model}
      )
    )
  end

  @doc "Replaces the chunks of the records `refs` with `rows`: one delete, then the inserts."
  def replace_record_chunks(id, refs, rows) do
    delete_record_chunks(id, refs)

    # A second writer that got here first already put the same words.
    rows
    |> Enum.chunk_every(500)
    |> Enum.each(&Repo.insert_all(RecordChunk, &1, on_conflict: :nothing))

    :ok
  end

  @doc "Drops every chunk of the records `refs`."
  def delete_record_chunks(_id, []), do: :ok

  def delete_record_chunks(id, refs) do
    refs
    |> Enum.chunk_every(1000)
    |> Enum.each(
      &Repo.delete_all(from(c in RecordChunk, where: c.resident_id == ^id and c.ref in ^&1))
    )

    :ok
  end

  @doc """
  The chunks nearest `vector` among the records named, each at the
  digest of its current words, so a record's old words never answer for
  its new ones; nearest first, then by chunk and citation.
  """
  def nearest_record_chunks(id, vector, model, refs, digests, limit) do
    Nearest.nearest(
      "kumbukumbu_record_chunk_hnsw",
      limit,
      &record_chunks(id, vector, model, {refs, digests}, limit, &1),
      set: length(refs)
    )
  end

  # Her chunks of the model among the records named, from the chunk table
  # alone (apsu#83); the digests are matched after, on the candidates.
  @doc false
  def record_chunks(id, vector, model, {refs, digests}, limit, approximate) do
    candidates =
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.model == ^model and c.ref in ^refs,
        select: %{
          ref: c.ref,
          digest: c.digest,
          ordinal: c.ordinal,
          text: c.text,
          distance: cosine_distance(c.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates),
        join:
          a in fragment(
            "SELECT * FROM unnest(?::text[], ?::text[]) AS a(ref, digest)",
            ^refs,
            ^digests
          ),
        on: c.ref == a.ref and c.digest == a.digest,
        order_by: [c.distance, c.ordinal, c.ref],
        limit: ^limit,
        select: %{
          target: c.ref,
          chunk: c.ordinal,
          text: c.text,
          digest: c.digest,
          distance: c.distance
        }
      ),
      Nearest.savepoint()
    )
  end

  @doc """
  A page of her chunks of the model nearest `vector`, whatever record
  they are of (kumbukumbu/retrieval#6): at most `fetch`, past `cursor`
  (the last page's last `{distance, ordinal, ref}`, or nil for the
  first), nearest first, then by chunk and record, each its record's
  name, digest, ordinal and distance and none of its words. The caller
  admits the records they name in the query that reads them, and reads
  the words of the chunks it let in (`record_chunk_texts/3`).
  """
  def record_chunk_page(id, vector, model, fetch, cursor) do
    Nearest.nearest(
      "kumbukumbu_record_chunk_hnsw",
      fetch,
      &record_page(id, vector, model, fetch, cursor, &1)
    )
  end

  defp record_page(id, vector, model, fetch, cursor, approximate) do
    candidates =
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.model == ^model,
        select: %{
          ref: c.ref,
          digest: c.digest,
          ordinal: c.ordinal,
          distance: cosine_distance(c.embedding, ^vector)
        }
      )
      |> record_after(vector, cursor)
      |> Nearest.candidates(vector, fetch, approximate)

    Repo.all(
      from(c in subquery(candidates),
        order_by: [c.distance, c.ordinal, c.ref],
        limit: ^fetch,
        select: %{
          target: c.ref,
          chunk: c.ordinal,
          digest: c.digest,
          distance: c.distance
        }
      ),
      Nearest.savepoint()
    )
  end

  @doc """
  The words of her chunks of the model at the `{ref, digest, ordinal}`
  triples, by the triple: read for the chunks of records recall's
  admission let in, after it (kumbukumbu/retrieval#6), never before.
  """
  def record_chunk_texts(_id, _model, []), do: %{}

  def record_chunk_texts(id, model, triples) do
    {refs, digests, ordinals} = unzip3(triples)

    Repo.all(
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.model == ^model,
        where:
          fragment(
            "(?, ?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[], ?::integer[]))",
            c.ref,
            c.digest,
            c.ordinal,
            ^refs,
            ^digests,
            ^ordinals
          ),
        select: {{c.ref, c.digest, c.ordinal}, c.text}
      )
    )
    |> Map.new()
  end

  defp unzip3(triples) do
    {as, bs, cs} =
      Enum.reduce(triples, {[], [], []}, fn {a, b, c}, {as, bs, cs} ->
        {[a | as], [b | bs], [c | cs]}
      end)

    {Enum.reverse(as), Enum.reverse(bs), Enum.reverse(cs)}
  end

  defp record_after(query, _vector, nil), do: query

  defp record_after(query, vector, {distance, ordinal, ref}),
    do:
      from(c in query,
        where:
          fragment(
            "(?, ?, ?) > (?::float8, ?::integer, ?::text)",
            cosine_distance(c.embedding, ^vector),
            c.ordinal,
            c.ref,
            ^distance,
            ^ordinal,
            ^ref
          )
      )

  @doc """
  The bookmarks whose vector at `model` does not hold their words as
  they stand, newest first, each with its words (her line and summary)
  (kumbukumbu/retrieval#7): what a refresh embeds, compared in the
  statement by the words' digest, never read whole.
  """
  def bookmark_vectors_stale(model) do
    # Her current vectors' keys, read once and hashed, each bookmark's own
    # checked against them (kumbukumbu/retrieval#9): as a correlated
    # NOT EXISTS, a planner that guessed her bookmarks at one row probed
    # every vector of hers for every bookmark, and 6,000 took seconds.
    current =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == "bookmark" and v.model == ^model,
        select: fragment("? || ':' || ?", v.number, v.hash)
      )

    Repo.all(
      from(b in Bookmark,
        where: ^tenant(),
        where:
          fragment(
            "? || ':' || encode(sha256(convert_to(concat_ws(' ', nullif(?, ''), nullif(?, '')), 'UTF8')), 'hex')",
            b.number,
            b.line,
            b.summary
          ) not in subquery(current),
        order_by: [desc: b.number],
        select: %{
          number: b.number,
          text: fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", b.line, b.summary)
        }
      )
    )
  end

  @doc """
  The madeleine's rows no bookmark or limits wants any more, by kind and
  number: a bookmark's gone, the limits' where `keep_limits` is false,
  and any other kind.
  """
  def vectors_gone(keep_limits) do
    # Her bookmarks' numbers, read once and hashed (kumbukumbu/retrieval#9),
    # as `bookmark_vectors_stale/1` reads her vectors' keys.
    numbers = from(b in Bookmark, where: ^tenant(), select: b.number)

    Repo.all(
      from(v in Vector,
        where: ^tenant(),
        where:
          (v.kind == "bookmark" and v.number not in subquery(numbers)) or
            (v.kind == "limits" and (not (^keep_limits) or v.number != 0)) or
            v.kind not in ["bookmark", "limits"],
        order_by: [v.kind, v.number],
        select: {v.kind, v.number}
      )
    )
  end

  @doc "Whether she has any bookmark, read without loading one."
  def any_bookmark?, do: Repo.exists?(from(b in Bookmark, where: ^tenant()))

  @doc "One row of the madeleine's index as a refresh compares it, its hash and model, or nil."
  def vector_key(kind, number),
    do:
      Repo.one(
        from(v in Vector,
          where: ^tenant(),
          where: v.kind == ^kind and v.number == ^number,
          select: %{hash: v.hash, model: v.model}
        )
      )

  @doc "Whether the madeleine's index holds any row of `kind`, read without loading one."
  def any_vector?(kind),
    do: Repo.exists?(from(v in Vector, where: ^tenant(), where: v.kind == ^kind))

  @doc "One row of the madeleine's index."
  def vector(kind, number),
    do:
      Repo.one(
        from(v in Vector, where: ^tenant(), where: v.kind == ^kind and v.number == ^number)
      )

  @doc "Writes rows, replacing any with the same kind and number."
  def put_vectors([]), do: :ok

  def put_vectors(rows) do
    Repo.insert_all(Vector, rows,
      on_conflict: {:replace, [:text, :hash, :model, :embedding, :at]},
      conflict_target: [:resident_id, :kind, :number]
    )

    :ok
  end

  @doc "Drops rows by kind and number."
  def delete_vectors([]), do: :ok

  def delete_vectors(keys) do
    Enum.each(keys, fn {kind, number} ->
      Repo.delete_all(
        from(v in Vector, where: ^tenant(), where: v.kind == ^kind and v.number == ^number)
      )
    end)

    :ok
  end

  @doc "The nearest rows of a kind to a vector, nearest first (then by number), each with its cosine distance and its own embedding."
  def nearest_vectors(vector, kind, limit),
    do: Nearest.nearest("kumbukumbu_vector_hnsw", limit, &vectors(vector, kind, limit, &1))

  # From the vector table alone, through its index or exactly (apsu#83).
  @doc false
  def vectors(vector, kind, limit, approximate) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == ^kind,
        select: %{
          number: v.number,
          text: v.text,
          embedding: v.embedding,
          distance: cosine_distance(v.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates), order_by: [c.distance, c.number], limit: ^limit),
      Nearest.savepoint()
    )
  end

  @doc "The admitted bookmarks' vectors of the model nearest a vector, at their current words, nearest first and then by number."
  def admitted_vectors(vector, numbers, model, limit) do
    Nearest.nearest(
      "kumbukumbu_vector_hnsw",
      limit,
      &admitted(vector, numbers, model, limit, &1),
      set: length(numbers)
    )
  end

  @doc """
  Her bookmarks of the `set` query (`%{number, held}` each) nearest
  `vector` by the model's vectors, at most `limit`, each holding its
  bookmark's current words (apsu#83): `%{number, distance, held}`,
  nearest first. `size`, the set's size when known, says whether the
  index may be read. The set is a query, so no list of her bookmarks is
  read to filter it (kumbukumbu/retrieval#5).
  """
  def bookmark_vectors_in(vector, set, model, limit, size) do
    Nearest.nearest(
      "kumbukumbu_vector_hnsw",
      limit,
      &bookmark_vectors_read(vector, set, model, limit, &1),
      set: size
    )
  end

  @doc false
  def bookmark_vectors_read(vector, set, model, limit, approximate) do
    # The set is read once, before the vectors are joined to it: inlined,
    # its admission ran again for every vector it was joined against, and
    # 720 bookmarks took seconds where 72 took milliseconds. The set
    # carries each bookmark's words, and each of its vectors is a lateral
    # probe by her and its number (kumbukumbu/retrieval#9): joined as
    # plain relations, a planner that guessed the set at one row matched
    # every vector, and every bookmark, against every one of hers.
    Repo.all(
      bookmark_nearest(vector, model, limit, approximate)
      |> with_cte("recall_set", as: ^set, materialized: true),
      Nearest.savepoint()
    )
  end

  # Exactly: each of the set's bookmarks probes its vector.
  defp bookmark_nearest(vector, model, limit, false),
    do:
      from(s in "recall_set",
        as: :set,
        inner_lateral_join:
          v in subquery(
            from(v in Vector,
              where: ^tenant(),
              where:
                v.resident_id == parent_as(:set).resident_id and v.kind == "bookmark" and
                  v.number == parent_as(:set).number and v.model == ^model,
              limit: 1,
              select: %{text: v.text, embedding: v.embedding}
            )
          ),
        on: true,
        where:
          v.text == fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", s.line, s.summary),
        # oneiroi:allow vector_index the exact path, where no index serves (apsu#83)
        order_by: [asc: cosine_distance(v.embedding, ^vector), asc: s.number],
        limit: ^limit,
        select: %{number: s.number, distance: cosine_distance(v.embedding, ^vector), held: s.held}
      )

  # Through the index: her vectors in the index's order, those of the
  # set's numbers kept (the set read once into the array the scan
  # checks), and the candidates' words checked against the set after.
  defp bookmark_nearest(vector, model, limit, true) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == "bookmark" and v.model == ^model,
        where: fragment("? = ANY(ARRAY(SELECT number FROM recall_set))", v.number),
        select: %{
          number: v.number,
          text: v.text,
          distance: cosine_distance(v.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, true)

    from(c in subquery(candidates),
      join: s in "recall_set",
      on: s.number == c.number,
      where:
        c.text == fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", s.line, s.summary),
      order_by: [asc: c.distance, asc: c.number],
      limit: ^limit,
      select: %{number: c.number, distance: c.distance, held: s.held}
    )
  end

  @doc "How many rows `query` answers, counted in the database."
  def count(query), do: Repo.one(from(r in subquery(query), select: count()), Nearest.savepoint())

  @doc """
  The first `n` of the `set` query's bookmarks by weight, then newest:
  the recency index's order (kumbukumbu#20), each `%{number, held}`.
  The set carries each bookmark's weight, so no bookmark is joined back
  to it (kumbukumbu/retrieval#9).
  """
  def top(set, n),
    do:
      Repo.all(
        from(s in subquery(set),
          order_by: [desc: s.weight, desc: s.number],
          limit: ^n,
          select: %{number: s.number, held: s.held}
        ),
        Nearest.savepoint()
      )

  @doc """
  `fun`'s value, a turn's read of her bookmarks (the room's count, the
  index by recency, the draw, the named and the neighbours), under
  `APSU_NEAREST_TIMEOUT_MS` a statement; past it `empty`, logged as a
  warning naming `what` (`kumbukumbu_bookmarks_timed_out`), so the part
  answers without it and the turn goes on (kumbukumbu/retrieval#9). Its
  statements run in savepoints of their own, so the transaction is usable
  after one is cancelled.
  """
  def bounded(fun, empty, what),
    do:
      bounded_as(
        fun,
        empty,
        what,
        &Error.caught(:kumbukumbu_bookmarks_timed_out, :kumbukumbu_bookmark_read_timeout, &1),
        "kumbukumbu/retrieval#9"
      )

  @doc """
  The rows `fun` reads admitted (`Admission.all/3` of `rule`), bounded
  as `bounded/3` is: past the timeout none, logged as a warning
  (`kumbukumbu_recall_admission_timed_out`) naming the rule, so recall
  goes on without those records (kumbukumbu/retrieval#10).
  """
  def admitted_bounded(fun, rule),
    do:
      bounded_as(
        fun,
        [],
        "recall's admitted read of its #{rule} records",
        &Error.caught(
          :kumbukumbu_recall_admission_timed_out,
          :kumbukumbu_recall_admission_timeout,
          &1
        ),
        "kumbukumbu/retrieval#10"
      )

  defp bounded_as(fun, empty, what, error, decision) do
    result =
      Nearest.timed(Config.fetch!(:apsu, :nearest_timeout_ms), fn ->
        Nearest.canceled(fun, error)
      end)

    case result do
      {:ok, value} ->
        value

      {:error, e} ->
        Logger.warning(
          "kumbukumbu: #{what} ran past its statement timeout (APSU_NEAREST_TIMEOUT_MS); the turn goes on without it (#{decision})",
          Oneiroi.Error.metadata(e)
        )

        empty
    end
  end

  @doc """
  The numbers among `numbers` the `set` query answers, in one statement.
  """
  def numbers_in(_set, []), do: []

  def numbers_in(set, numbers),
    do:
      Repo.all(
        from(s in subquery(set), where: s.number in ^numbers, select: s.number),
        Nearest.savepoint()
      )

  @doc """
  The numbers of the `set` query's bookmarks one hop from `seeds` by a
  learned or a cited connection, either way, read in one statement: every
  bookmark a one-hop pull out of the seeds could reach (kumbukumbu#154).
  """
  def neighbours_in(_set, []), do: []

  def neighbours_in(set, seeds) do
    tables = EdgeTables.read()
    learned = {tables.edge, Edge}
    cited = {tables.citation, CitationEdge}

    from(s in subquery(set),
      where:
        s.number in subquery(
          from(e in learned,
            where: ^tenant(),
            where: e.from_number in ^seeds,
            select: e.to_number
          )
        ) or
          s.number in subquery(
            from(e in learned,
              where: ^tenant(),
              where: e.to_number in ^seeds,
              select: e.from_number
            )
          ) or
          s.number in subquery(
            from(c in cited,
              where: ^tenant(),
              where: c.from_number in ^seeds,
              select: c.to_number
            )
          ) or
          s.number in subquery(
            from(c in cited,
              where: ^tenant(),
              where: c.to_number in ^seeds,
              select: c.from_number
            )
          ),
      order_by: s.number,
      select: s.number
    )
    |> Repo.all(Nearest.savepoint())
  end

  @doc """
  A sample of `n` of the `set` query's rows, drawn in the database by
  `seed` (kumbukumbu#54): the same seed draws the same sample, so a
  test can hold it, and no list of her bookmarks is read to shuffle.
  """
  def sample(set, seed, n),
    do:
      Repo.all(
        from(s in subquery(set),
          order_by: [fragment("md5(? || ?::text)", ^seed, s.number), s.number],
          limit: ^n
        ),
        Nearest.savepoint()
      )

  # The admitted numbers' vectors from the vector table alone (apsu#83);
  # whether each holds its bookmark's current words is read after, on
  # the candidates alone.
  @doc false
  def admitted(vector, numbers, model, limit, approximate) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == "bookmark" and v.number in ^numbers and v.model == ^model,
        select: %{
          resident_id: v.resident_id,
          number: v.number,
          text: v.text,
          distance: cosine_distance(v.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(b in Bookmark,
        join: c in subquery(candidates),
        on: c.resident_id == b.resident_id and c.number == b.number,
        where: ^tenant(),
        where:
          c.text == fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", b.line, b.summary),
        order_by: [asc: c.distance, asc: c.number],
        limit: ^limit,
        select: %{number: c.number, distance: c.distance}
      ),
      Nearest.savepoint()
    )
  end

  @doc "Whether a turn has a stored feedback answer."
  @spec feedback_given?(String.t()) :: boolean()
  def feedback_given?(turn_ref) do
    Repo.exists?(
      from(u in RetrievalUse,
        where: ^tenant(:both),
        where:
          u.turn_ref == ^turn_ref and u.via == "feedback" and
            u.stage in ["used", "answered", "feedback"]
      )
    ) or match?(%{reading: reading} when is_binary(reading), settled_feedback(turn_ref))
  end

  @doc "The bookmarks a turn's feedback said it used (kumbukumbu#112): their targets, `bookmark/<n>`."
  def feedback_targets(turn_ref),
    do:
      Repo.all(
        from(u in RetrievalUse,
          where: ^tenant(:both),
          where:
            u.turn_ref == ^turn_ref and
              (u.via == "feedback" or
                 fragment(~S|?->'routes' @> '[{"via":"feedback"}]'::jsonb|, u.evidence)) and
              u.stage in ["used", "feedback"],
          distinct: true,
          select: u.target
        )
      )

  # The nearest transcript passages, read in two bounded statements
  # (kumbukumbu#247). The candidates are her nearest paragraph passages
  # from the passage table alone, `fetch` of them past the cursor; the
  # doors and each one's ordinal within its turn are read after, for the
  # candidates' turns alone. The rows come back in today's order
  # (distance, ordinal, citation) with the cursor the next page starts
  # from, or nil when no passage of hers is left past this page.
  #
  # A page ends at its last distance: the passages tied there may run on
  # past the fetch, so they wait for the next page, which starts at that
  # distance, and the order across pages stays the order of one list. A
  # fetch tied at one distance throughout is taken whole, the next page
  # starting past its last passage.
  #
  # A statement cancelled by the read's timeout answers `{:error, _}`
  # here, never raised: raised through a scope's transaction it would
  # fail the whole turn's.
  def passage_page(id, vector, model, fetch, cursor, approximate, admitted \\ nil) do
    Nearest.path(approximate, fn ->
      passage_read(id, vector, model, fetch, cursor, approximate, admitted)
    end)
  end

  defp passage_read(id, vector, model, fetch, cursor, approximate, admitted) do
    with {:ok, candidates} <-
           canceled(fn -> passage_candidates(id, vector, model, fetch, cursor, approximate) end),
         {taken, next} = passage_edge(candidates, fetch),
         {:ok, rows} <- canceled(fn -> passage_doors(id, model, taken, admitted) end) do
      {rows, next}
    end
  end

  @doc false
  def passage_edge(rows, fetch) when length(rows) < fetch, do: {rows, nil}

  def passage_edge([%{distance: d} | _] = rows, _) do
    case List.last(rows) do
      %{distance: ^d} = last -> {rows, {:after, d, passage_key(last)}}
      %{distance: edge} -> {Enum.filter(rows, &(&1.distance < edge)), {:from, edge}}
    end
  end

  @doc false
  # `fun`'s statement, `{:error, _}` when the statement timeout
  # cancelled it. Run in a savepoint of its own (`@savepoint`), the
  # transaction is usable after.
  def canceled(fun) do
    Nearest.canceled(fun, fn e ->
      Error.caught(
        :kumbukumbu_passages_timed_out,
        :kumbukumbu_passage_read_timeout,
        e
      )
    end)
  end

  @hnsw "kumbukumbu_passage_paragraph_hnsw"

  @doc """
  Whether the passage read may use the approximate index (kumbukumbu#247):
  pgvector 0.8 or later, for its iterative scans, with the index built and
  valid (`Oneiroi.Apsu.Nearest.usable?/1`, apsu#83); any other answer
  reads exactly.
  """
  def passage_index?, do: Nearest.usable?(@hnsw)

  @doc "Why the passage index may or may not be read, asked now (`Oneiroi.Apsu.Nearest.status/1`): the transcript search's fallback names the check (kumbukumbu#245)."
  def passage_index_status, do: Nearest.status(@hnsw)

  @doc """
  Runs `fun`, a passage read answering `{:ok, result}` or `{:error, _}`, under a statement timeout of `ms` (kumbukumbu#247), set on
  the transaction it joins and put back after. Each passage statement
  runs in a savepoint of its own, so the transaction is usable again
  after one is cancelled. With
  `approximate`, the index's scans are iterative (pgvector 0.8) and
  search as wide as `fetch`. Every statement under it is planned for its
  own values, never a cached generic plan (kumbukumbu#248).
  """
  def passage_bounded(ms, approximate, fetch, fun) do
    Nearest.timed(ms, fn ->
      if approximate, do: Nearest.scanning(fetch, fun), else: fun.()
    end)
  end

  # A cancelled statement rolls back to its own savepoint, not the
  # transaction (kumbukumbu#247).
  @savepoint [mode: :savepoint]

  # Her nearest paragraph passages of the model, from the passage table
  # alone: no join, no window. Approximate, the index orders them by the
  # vectors at half precision and the scan's order is relaxed, so they
  # are put in order again by their exact distances; exact, the ordering
  # is one the index cannot serve, so the planner computes every one.
  @doc false
  def passage_candidates(id, vector, model, fetch, cursor, approximate),
    do:
      Repo.all(
        passage_candidates_query(id, vector, model, fetch, cursor, approximate),
        @savepoint
      )

  @doc false
  # The candidates' statement itself, which the read runs and the
  # nearest-read diagnostic explains (apsu#85).
  def passage_candidates_query(id, vector, model, fetch, cursor, approximate) do
    base =
      from(p in Passage,
        where: p.resident_id == ^id and p.model == ^model and p.paragraph,
        where: ^passage_after(cursor, vector),
        limit: ^fetch,
        select: %{
          session_key: p.session_key,
          sent_at: p.sent_at,
          hash: p.hash,
          part: p.part,
          distance: cosine_distance(p.embedding, ^vector)
        }
      )

    nearest =
      if approximate,
        do: from(p in base, order_by: Order.distance(p.embedding, ^vector)),
        else:
          from(p in base,
            order_by: [
              # oneiroi:allow vector_index recall reads exactly where its index cannot be used (kumbukumbu#247)
              cosine_distance(p.embedding, ^vector),
              p.session_key,
              p.sent_at,
              p.hash,
              p.part
            ]
          )

    from(c in subquery(nearest),
      order_by: [c.distance, c.session_key, c.sent_at, c.hash, c.part]
    )
  end

  defp passage_after(nil, _), do: dynamic(true)

  defp passage_after({:from, d}, vector),
    do: dynamic([p], cosine_distance(p.embedding, ^vector) >= ^d)

  defp passage_after({:after, d, {key, at, hash, part}}, vector),
    do:
      dynamic(
        [p],
        cosine_distance(p.embedding, ^vector) > ^d or
          (cosine_distance(p.embedding, ^vector) == ^d and
             fragment(
               "(?, ?, ?, ?) > (?, ?, ?, ?)",
               p.session_key,
               p.sent_at,
               p.hash,
               p.part,
               ^key,
               type(^at, :utc_datetime_usec),
               ^hash,
               ^part
             ))
      )

  defp passage_key(c), do: {c.session_key, c.sent_at, c.hash, c.part}

  # Each lateral probe names her and the turn (or the message) whole, so
  # it is an index lookup whatever the planner guesses of the candidates:
  # joined as plain relations, the candidates' turns were matched against
  # every message of hers, once per turn (2026-12-23, locally).
  @passage_doors """
  WITH c AS MATERIALIZED (
    SELECT * FROM unnest($2::text[], $3::timestamp[], $4::text[], $5::integer[], $6::float8[])
      AS c(session_key, sent_at, hash, part, distance)
  ),
  found AS MATERIALIZED (
    SELECT DISTINCT m.session_key, m.turn_ref
      FROM c CROSS JOIN LATERAL (
        SELECT m.session_key, m.turn_ref FROM kumbukumbu_message m
         WHERE m.resident_id = $1 AND m.session_key = c.session_key
           AND m.sent_at = c.sent_at AND m.hash = c.hash AND m.turn_ref IS NOT NULL) m
  ),
  turns AS MATERIALIZED (
    SELECT t.session_key, t.turn_ref FROM found t
     WHERE $8::boolean IS NOT TRUE
        OR (kumbukumbu_recall_in_reach(kumbukumbu_turn_labels($1, t.turn_ref), $9::text, $10::text)
            AND NOT (t.turn_ref = ANY($11::text[]))
            AND NOT (concat('transcript/', t.session_key, '/', t.turn_ref) = ANY($12::text[])))
  ),
  ranked AS MATERIALIZED (
    SELECT p.session_key, p.sent_at, p.hash, p.part, m.turn_ref AS ref, p.text,
           row_number() OVER (PARTITION BY m.session_key, m.turn_ref
                              ORDER BY m.sequence, m.position, p.part) AS ordinal
      FROM turns t
      JOIN kumbukumbu_session s ON s.resident_id = $1 AND s.key = t.session_key AND NOT s.private
      CROSS JOIN LATERAL (
        SELECT m.session_key, m.sent_at, m.hash, m.turn_ref, m.sequence, m.position
          FROM kumbukumbu_message m
         WHERE m.resident_id = $1 AND m.turn_ref = t.turn_ref AND m.session_key = t.session_key
           AND NOT m.sealed AND m.account_id IS NOT NULL AND m.role IN ('user', 'assistant')) m
      JOIN kumbukumbu_passage p
        ON p.resident_id = $1 AND p.session_key = m.session_key AND p.sent_at = m.sent_at
       AND p.hash = m.hash AND p.paragraph AND p.model = $7
  )
  SELECT r.session_key, r.ref, r.ordinal, r.hash, r.text, c.distance
    FROM ranked r JOIN c USING (session_key, sent_at, hash, part)
   ORDER BY c.distance, r.ordinal, concat('transcript/', r.session_key, '/', r.ref)
  """

  # The candidates past their doors, each numbered within its canonical
  # turn, both sides counted: the ordinal breaks distance ties
  # independently of how old the turn is. The window runs over the
  # candidates' turns alone, never over her history.
  defp passage_doors(_id, _model, [], _admitted), do: []

  # The statement is this module's own literal, `@passage_doors`.
  # sobelow_skip ["SQL.Query"]
  defp passage_doors(id, model, candidates, admitted) do
    {sql, params} = passage_doors_statement(id, model, candidates, admitted)
    %{rows: rows} = Repo.query!(sql, params, @savepoint)

    for [session, ref, ordinal, hash, text, distance] <- rows,
        do: %{
          session: session,
          ref: ref,
          ordinal: ordinal,
          hash: hash,
          text: text,
          distance: distance
        }
  end

  @doc false
  # The doors' statement and its parameters, which the read runs and the
  # nearest-read diagnostic explains (apsu#85).
  #
  # With `admitted`, `{admission, recent}`, the doors are also recall's
  # admission (kumbukumbu/retrieval#5): a turn whose labels the room
  # refuses, one of the `recent` turns the context shows and one the turn
  # carries are no candidate's, and no word of theirs is read.
  def passage_doors_statement(id, model, candidates, admitted \\ nil) do
    params = [
      Ecto.UUID.dump!(id),
      Enum.map(candidates, & &1.session_key),
      Enum.map(candidates, & &1.sent_at),
      Enum.map(candidates, & &1.hash),
      Enum.map(candidates, & &1.part),
      Enum.map(candidates, & &1.distance),
      model
    ]

    {@passage_doors, params ++ admission_params(admitted)}
  end

  defp admission_params(nil), do: [false, nil, nil, [], []]

  defp admission_params({admission, recent}) do
    {person, domain} =
      case admission.room do
        %{person: person, domain: domain} -> {person, domain}
        :all -> Admission.every_domain()
        _common -> {nil, nil}
      end

    [true, person, domain, Enum.to_list(recent), admission.carried]
  end

  @doc "Resident-only cutover totals at original grain, without source words."
  def recall_inventory do
    turns =
      Repo.all(
        from(m in Message,
          join: s in Session,
          on: s.key == m.session_key and s.resident_id == m.resident_id,
          where: ^tenant(:both),
          where: not is_nil(m.turn_ref),
          group_by: [m.session_key, m.turn_ref],
          select:
            {fragment("bool_or(? OR ? OR ? IS NULL)", s.private, m.sealed, m.account_id),
             fragment("bool_or(? IS NOT NULL)", m.domain)}
        )
      )

    %{
      turns: Enum.frequencies_by(turns, &turn_class/1),
      vectors:
        Repo.all(
          from(v in Vector,
            where: ^tenant(),
            group_by: [v.kind, v.model],
            select: {v.kind, v.model, count()}
          )
        ),
      passages:
        Repo.all(
          from(p in Passage, where: ^tenant(), group_by: p.model, select: {p.model, count()})
        ),
      # The record chunks by kind and model (kumbukumbu/retrieval#4), never their words.
      record_chunks:
        Repo.all(
          from(c in RecordChunk,
            where: ^tenant(),
            group_by: [c.kind, c.model],
            select: {c.kind, c.model, count()}
          )
        ),
      evidence:
        Repo.all(
          from(u in RetrievalUse,
            where: ^tenant(:both),
            group_by: [u.target, u.stage],
            select: {u.target, u.stage, count()}
          )
        )
    }
  end

  defp turn_class({true, _}), do: :protected
  defp turn_class({_, true}), do: :domain
  defp turn_class(_), do: :common

  def record_edges(seeds) do
    Repo.all(
      from(e in Oneiroi.Kumbukumbu.RetrievalStore.RecordEdge,
        where: ^tenant(),
        where: e.source in ^seeds,
        order_by: [e.source, e.destination]
      )
    )
  end

  def record_edges_into(destinations) do
    Repo.all(
      from(e in Oneiroi.Kumbukumbu.RetrievalStore.RecordEdge,
        where: ^tenant(),
        where: e.destination in ^destinations,
        order_by: [e.source, e.destination]
      )
    )
  end
end
