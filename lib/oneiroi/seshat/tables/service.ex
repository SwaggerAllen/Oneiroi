defmodule Oneiroi.Seshat.Tables.Service do
  @moduledoc """
  The library's rows and their queries, under the resident's scope. The
  document rows are projected from the stream (their identity and
  provenance) and completed by the index (hash, title, status, the model
  they were embedded with); the chunks, references and runs are derived
  by the index alone (spec §3.2: neither store nor event; an index run
  over files).
  """

  import Ecto.Query, only: [from: 2, subquery: 1]
  import Oneiroi.Scope, only: [tenant: 0]
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  alias Oneiroi.Apsu.Nearest

  alias Oneiroi.Repo

  # The schemas, one file an aggregate under `store/` (the no-impact
  # brief's E5); the queries over them stay here.
  alias Oneiroi.Seshat.Store.Book
  alias Oneiroi.Seshat.Store.BookRead
  alias Oneiroi.Seshat.Store.Chunk
  alias Oneiroi.Seshat.Store.Digest
  alias Oneiroi.Seshat.Store.Discussion
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Store.DocumentVersion
  alias Oneiroi.Seshat.Store.External
  alias Oneiroi.Seshat.Store.HousePathHistory
  alias Oneiroi.Seshat.Store.HouseReference
  alias Oneiroi.Seshat.Store.IndexRun
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.KindGate
  alias Oneiroi.Seshat.Store.KindGateProposal
  alias Oneiroi.Seshat.Store.Lease
  alias Oneiroi.Seshat.Store.LineageCopy
  alias Oneiroi.Seshat.Store.Oracle
  alias Oneiroi.Seshat.Store.PathHistory
  alias Oneiroi.Seshat.Store.RecordReference
  alias Oneiroi.Seshat.Store.Reference
  alias Oneiroi.Seshat.Store.Research
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay
  alias Oneiroi.Seshat.Store.ThemeProposal
  alias Oneiroi.Seshat.Store.UserKind

  @doc "The external sources, newest first; `status:` narrows to asked, fetched or failed."
  def externals(opts \\ []) do
    query =
      from(x in External,
        where: ^tenant(),
        order_by: [desc: x.number],
        limit: ^Keyword.get(opts, :limit, 200)
      )

    case Keyword.get(opts, :status) do
      nil -> Repo.all(query)
      status -> Repo.all(from(x in query, where: x.status == ^status))
    end
  end

  def external(number),
    do: Repo.one(from(x in External, where: ^tenant(), where: x.number == ^number))

  def external_by_key(key),
    do: Repo.one(from(x in External, where: ^tenant(), where: x.key == ^key))

  @doc "The research questions, newest first; `status:` narrows to open, answered or failed."
  @spec researches(keyword()) :: [Research.t()]
  def researches(opts \\ []) do
    query =
      from(r in Research,
        where: ^tenant(),
        order_by: [desc: r.number],
        limit: ^Keyword.get(opts, :limit, 50)
      )

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> from(r in query, where: r.status == ^status)
      end

    Repo.all(query)
  end

  @doc "One research question by number, or nil."
  @spec research(pos_integer()) :: Research.t() | nil
  def research(number),
    do: Repo.one(from(r in Research, where: ^tenant(), where: r.number == ^number))

  @doc """
  The oracle's questions, newest first, narrowed deliberately: `source:`
  one it read (a ref, exactly), `status:` open, answered or failed,
  `asked_by:` resident or witness, `q:` words in the question.
  """
  @spec oracles(keyword()) :: [Oracle.t()]
  def oracles(opts) do
    query = from(o in Oracle, where: ^tenant(), order_by: [desc: o.number])

    query =
      Enum.reduce(opts, query, fn
        {:source, source}, q when is_binary(source) ->
          from(o in q, where: ^source in o.sources)

        {:read, ref}, q when is_binary(ref) ->
          from(o in q, where: ^ref in o.read)

        {:used, ref}, q when is_binary(ref) ->
          from(o in q, where: ^ref in o.used)

        {:status, status}, q when is_binary(status) ->
          from(o in q, where: o.status == ^status)

        {:asked_by, by}, q when is_binary(by) ->
          from(o in q, where: o.asked_by == ^by)

        {:q, words}, q when is_binary(words) ->
          from(o in q, where: ilike(o.question, ^"%#{escape(words)}%"))

        {:limit, n}, q when is_integer(n) ->
          from(o in q, limit: ^n)

        _other, q ->
          q
      end)

    Repo.all(query)
  end

  @doc "One oracle question by its number, or nil."
  @spec oracle(pos_integer()) :: Oracle.t() | nil
  def oracle(number),
    do: Repo.one(from(o in Oracle, where: ^tenant(), where: o.number == ^number))

  defp escape(words), do: String.replace(words, ~r/[%_\\]/, &("\\" <> &1))

  # ---- the scenes (seshat#52) ----

  @doc "A day's scene rows in order."
  def scenes(day),
    do: Repo.all(from(s in Scene, where: ^tenant(), where: s.day == ^day, order_by: s.number))

  @doc "The day rows in `[from, to]` (ISO dates, either nil for open), oldest first."
  def scene_days(from, to) do
    query = from(d in SceneDay, where: ^tenant(), order_by: d.day)
    query = if from, do: from(d in query, where: d.day >= ^from), else: query
    query = if to, do: from(d in query, where: d.day <= ^to), else: query
    Repo.all(query)
  end

  @doc "The scene rows of the days in `[from, to]`, by day and number."
  def scenes_between(from, to) do
    query = from(s in Scene, where: ^tenant(), order_by: [s.day, s.number])
    query = if from, do: from(s in query, where: s.day >= ^from), else: query
    query = if to, do: from(s in query, where: s.day <= ^to), else: query
    Repo.all(query)
  end

  @doc "How many scenes (never their corrections) each day in `[from, to]` holds."
  def scene_counts(from, to) do
    Repo.all(
      from(s in Scene,
        where: ^tenant(),
        where: s.kind == "scene" and s.day >= ^from and s.day <= ^to,
        group_by: s.day,
        select: {s.day, count(s.number)}
      )
    )
  end

  @doc """
  The query of her scenes at the `{day, number}` pairs up to `today`
  (kumbukumbu/retrieval#5), each with its citation and range, for recall's
  admission to label by its range and check in the statement; nil for no
  pair. Not run here.
  """
  def scenes_recall(_resident_id, [], _today), do: nil

  def scenes_recall(resident_id, pairs, today) do
    {days, numbers} = Enum.unzip(pairs)

    from(s in Scene,
      where:
        s.resident_id == ^resident_id and
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::bigint[]))",
            s.day,
            s.number,
            ^days,
            ^numbers
          ),
      where: s.day <= ^today,
      select: %{
        resident_id: s.resident_id,
        citation: fragment("'scenes/' || ? || '/' || ?", s.day, s.number),
        day: s.day,
        number: s.number,
        title: s.title,
        from_turn: s.from_turn,
        to_turn: s.to_turn,
        people: s.people,
        mood: s.mood,
        summary: s.summary,
        corrects: s.corrects,
        mood_corrected_at: s.mood_corrected_at,
        corrected_at: s.corrected_at,
        at: s.at
      }
    )
  end

  @doc "The scene rows at the given `{day, number}` pairs, in one statement."
  def scenes_at(_resident_id, []), do: []

  def scenes_at(resident_id, pairs) do
    {days, numbers} = Enum.unzip(pairs)

    Repo.all(
      from(s in Scene,
        where:
          s.resident_id == ^resident_id and
            fragment(
              "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::bigint[]))",
              s.day,
              s.number,
              ^days,
              ^numbers
            )
      )
    )
  end

  @doc "A day's row, or nil."
  def scene_day(day), do: Repo.one(from(d in SceneDay, where: ^tenant(), where: d.day == ^day))

  # ---- the journal ----

  @doc "The entries written since an instant, oldest first."
  def journal_entries_since(since),
    do:
      Repo.all(
        from(j in JournalEntry,
          where: ^tenant(),
          where: j.at >= ^since,
          order_by: [j.at, j.number]
        )
      )

  def journal_entries(day),
    do:
      Repo.all(
        from(j in JournalEntry, where: ^tenant(), where: j.day == ^day, order_by: j.number)
      )

  @doc """
  The query of her journal rows at the `{day, number}` pairs that recall
  may show (kumbukumbu/retrieval#5): a plan, note, todo or wrap before
  `today`, none of a `locked` session, each with its citation, its own
  labels and its writing turn, for recall's admission to label and check
  in the statement; nil for no pair. Not run here.
  """
  def journal_recall(_resident_id, [], _today, _locked), do: nil

  def journal_recall(resident_id, pairs, today, locked) do
    {days, numbers} = Enum.unzip(pairs)

    from(j in JournalEntry,
      where:
        j.resident_id == ^resident_id and
          fragment(
            "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::bigint[]))",
            j.day,
            j.number,
            ^days,
            ^numbers
          ),
      where: j.day < ^today and j.kind in ~w(plan note todo wrap),
      where: is_nil(j.session_key) or j.session_key not in ^locked,
      select: %{
        resident_id: j.resident_id,
        citation: fragment("'journal/' || ? || '/' || ?", j.day, j.number),
        record_id: fragment("? || '/' || ?", j.day, j.number),
        own: j.labels,
        turn_ref: j.turn_ref,
        day: j.day,
        number: j.number,
        kind: j.kind,
        text: j.text,
        done_at: j.done_at,
        at: j.at
      }
    )
  end

  @doc "The journal rows at the given `{day, number}` pairs, in one statement."
  def journal_entries_at(_resident_id, []), do: []

  def journal_entries_at(resident_id, pairs) do
    {days, numbers} = Enum.unzip(pairs)

    Repo.all(
      from(j in JournalEntry,
        where:
          j.resident_id == ^resident_id and
            fragment(
              "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::bigint[]))",
              j.day,
              j.number,
              ^days,
              ^numbers
            )
      )
    )
  end

  @doc "Per day, how many entries of each kind and how many todos are done, for the listed days in one statement."
  def journal_counts(days) do
    Repo.all(
      from(j in JournalEntry,
        where: ^tenant(),
        where: j.day in ^days,
        group_by: [j.day, j.kind],
        select: {j.day, j.kind, count(j.number), count(j.done_at)}
      )
    )
    |> Enum.reduce(%{}, fn {day, kind, n, done}, acc ->
      acc
      |> Map.update(day, %{kind => n}, &Map.put(&1, kind, n))
      |> update_in([day], &Map.update(&1, "done", done, fn d -> d + done end))
    end)
  end

  # ---- documents ----

  @spec documents() :: [Document.t()]
  def documents, do: Repo.all(from(d in Document, where: ^tenant(), order_by: [d.kind, d.path]))

  @doc """
  The query of her registered documents at `paths` or of `lineages` that
  recall may admit at all (kumbukumbu/retrieval#5), by `registry`: of a
  registered kind, none of her identity files, none of a separate kind,
  present, not archived, written by her or her witness from no outside
  repository, and classified. Each with its citation and its
  classification as its labels, for recall's admission to check in the
  statement; nil for none named. Not run here.
  """
  def documents_recall(_resident_id, [], [], _registry), do: nil

  def documents_recall(resident_id, paths, lineages, registry),
    do:
      from(d in listed(resident_id, registry), where: d.path in ^paths or d.lineage in ^lineages)

  @doc """
  The query of the chunks at the `{path, ordinal}` pairs of her documents
  recall may admit at all, as `documents_recall/4` lists them, each with
  its words and its document's citation, labels and index stamps
  (kumbukumbu/retrieval#6); nil for no pair. Not run here.
  """
  def document_chunks_recall(_resident_id, [], _registry), do: nil

  def document_chunks_recall(resident_id, pairs, registry) do
    {paths, ordinals} = Enum.unzip(pairs)

    from(d in listed(resident_id, registry),
      join: c in Chunk,
      on: c.resident_id == d.resident_id and c.path == d.path,
      where:
        fragment(
          "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::integer[]))",
          c.path,
          c.ordinal,
          ^paths,
          ^ordinals
        ),
      select_merge: %{chunk: c.ordinal, text: c.text}
    )
  end

  # Her documents recall may admit at all, before their room: read off
  # the registration alone, as each row's citation, labels and stamps.
  defp listed(resident_id, registry) do
    registered = registry.registered
    prefix = registry.prefix
    separate = registry.separate

    from(d in Document,
      where: d.resident_id == ^resident_id,
      where: d.kind in ^registered and d.path not in ^prefix and d.kind not in ^separate,
      where: is_nil(d.missing_at) and is_nil(d.source_repo) and not is_nil(d.classified_at),
      where: is_nil(d.status) or d.status not in ~w(archive archived tombstone),
      where: d.written_by_kind in ["resident", "witness"],
      select: %{
        resident_id: d.resident_id,
        citation:
          fragment(
            "? || '/' || regexp_replace(CASE WHEN starts_with(?, ? || '/') THEN substr(?, length(?) + 2) ELSE ? END, '[.]md$', '')",
            d.kind,
            d.path,
            d.kind,
            d.path,
            d.kind,
            d.path
          ),
        own:
          type(
            fragment(
              "CASE WHEN ? IS NOT NULL OR ? IS NOT NULL THEN ARRAY[jsonb_build_object('person', ?, 'domain', ?)] ELSE ARRAY[jsonb_build_object('kind', 'common_room')] END",
              d.class_domain,
              d.class_person,
              d.class_person,
              d.class_domain
            ),
            {:array, :map}
          ),
        kind: d.kind,
        path: d.path,
        hash: d.hash,
        lineage: d.lineage,
        indexed_path: d.indexed_path,
        indexed_commit: d.indexed_commit,
        paragraph_digest: d.paragraph_digest
      }
    )
  end

  @doc """
  A page of her document chunks nearest `vector`, each with its document
  current in `model` (kumbukumbu/retrieval#6): at most `fetch`, past
  `cursor` (the last page's last `{distance, ordinal, path}`, or nil),
  nearest first, then by chunk and path. Which documents may count is the
  caller's.
  """
  def document_chunk_page(vector, model, fetch, cursor) do
    Nearest.nearest(
      "seshat_chunk_hnsw",
      fetch,
      &document_page(vector, model, fetch, cursor, &1)
    )
  end

  defp document_page(vector, model, fetch, cursor, approximate) do
    candidates =
      from(c in Chunk,
        where: ^tenant(),
        select: %{
          resident_id: c.resident_id,
          path: c.path,
          ordinal: c.ordinal,
          distance: cosine_distance(c.embedding, ^vector)
        }
      )
      |> document_after(vector, cursor)
      |> Nearest.candidates(vector, fetch, approximate)

    Repo.all(
      from(d in Document,
        join: c in subquery(candidates),
        on: c.resident_id == d.resident_id and c.path == d.path,
        where: ^tenant(),
        where:
          d.embedded_with == ^model and not is_nil(d.paragraph_digest) and
            is_nil(d.missing_at),
        order_by: [c.distance, c.ordinal, c.path],
        limit: ^fetch,
        select: %{chunk: c.ordinal, path: c.path, distance: c.distance}
      ),
      Nearest.savepoint()
    )
  end

  defp document_after(query, _vector, nil), do: query

  defp document_after(query, vector, {distance, ordinal, path}),
    do:
      from(c in query,
        where:
          fragment(
            "(?, ?, ?) > (?::float8, ?::integer, ?::text)",
            cosine_distance(c.embedding, ^vector),
            c.ordinal,
            c.path,
            ^distance,
            ^ordinal,
            ^path
          )
      )

  @doc "The documents with a classification proposal waiting (seshat#103), oldest first."
  @spec classification_proposals() :: [Document.t()]
  def classification_proposals,
    do:
      Repo.all(
        from(d in Document,
          where: ^tenant(),
          where: not is_nil(d.proposed_at),
          order_by: [d.proposed_at, d.path]
        )
      )

  @doc "Her books, by title (seshat#98)."
  @spec books() :: [Book.t()]
  def books, do: Repo.all(from(b in Book, where: ^tenant(), order_by: b.title))

  @doc "One book by its slug, or nil."
  @spec book(String.t()) :: Book.t() | nil
  def book(slug), do: Repo.one(from(b in Book, where: ^tenant(), where: b.slug == ^slug))

  @doc "A book's history, oldest first: every chapter reached, read or peeked at, or marked unread again."
  @spec book_reads(String.t()) :: [BookRead.t()]
  def book_reads(slug),
    do:
      Repo.all(
        from(r in BookRead, where: ^tenant(), where: r.slug == ^slug, order_by: r.sequence)
      )

  @doc """
  Every chapter of hers not read yet, by path (seshat#98, the unread
  floor): what the index keeps out of every search until she reads it.
  A peek (an exposure row) leaves a chapter dark; only a read lights it,
  and marking it unread again darkens it (seshat#127): its latest read or
  unread row decides.
  """
  @spec dark_chapters() :: MapSet.t(String.t())
  def dark_chapters do
    read =
      from(r in BookRead,
        where: ^tenant(),
        where: r.mode in ["read", "unread"],
        order_by: r.sequence,
        select: {r.slug, r.unit, r.mode}
      )
      |> Repo.all()
      |> Enum.reduce(%{}, fn {slug, unit, mode}, latest -> Map.put(latest, {slug, unit}, mode) end)
      |> Enum.flat_map(fn
        {key, "read"} -> [key]
        _unread -> []
      end)
      |> MapSet.new()

    for b <- Repo.all(from(b in Book, where: ^tenant(), select: %{slug: b.slug, units: b.units})),
        unit <- b.units,
        not MapSet.member?(read, {b.slug, unit}),
        into: MapSet.new(),
        do: "books/#{b.slug}/chapters/#{unit}.md"
  end

  @spec document(String.t()) :: Document.t() | nil
  def document(path), do: Repo.one(from(d in Document, where: ^tenant(), where: d.path == ^path))

  @doc "The digests, newest first; `status:` narrows."
  def digests(opts \\ []) do
    query = from(d in Digest, where: ^tenant(), order_by: [desc: d.number])

    query =
      case Keyword.get(opts, :status) do
        nil -> query
        status -> from(d in query, where: d.status == ^status)
      end

    Repo.all(query)
  end

  @doc "One digest by number, or nil."
  def digest(number),
    do: Repo.one(from(d in Digest, where: ^tenant(), where: d.number == ^number))

  @doc "A path's recorded versions, newest first (seshat#54)."
  @spec versions(String.t()) :: [DocumentVersion.t()]
  def versions(path),
    do:
      Repo.all(
        from(v in DocumentVersion,
          where: ^tenant(),
          where: v.path == ^path,
          order_by: [desc: v.event_number]
        )
      )

  @doc "The written versions in `[from, to)`, oldest first (kumbukumbu#101's derivation)."
  def written_between(from_at, to_at),
    do:
      Repo.all(
        from(v in DocumentVersion,
          where: ^tenant(),
          where: v.act == "written" and v.at >= ^from_at and v.at < ^to_at,
          order_by: [asc: v.at, asc: v.event_number]
        )
      )

  @doc "The journal rows written in `[from, to)`, oldest first, their kept labels as written (kumbukumbu#101)."
  def journal_written_between(from_at, to_at),
    do:
      Repo.all(
        from(j in JournalEntry,
          where: ^tenant(),
          where: j.at >= ^from_at and j.at < ^to_at,
          order_by: [asc: j.at, asc: j.number]
        )
      )

  @doc "The lease on a path, held or taken (seshat#55); nil when none."
  @spec lease(String.t()) :: Lease.t() | nil
  def lease(path), do: Repo.one(from(l in Lease, where: ^tenant(), where: l.path == ^path))

  @doc "Every lease, by path."
  @spec leases() :: [Lease.t()]
  def leases, do: Repo.all(from(l in Lease, where: ^tenant(), order_by: l.path))

  @doc "Writes a lease row whole, the one there replaced."
  @spec put_lease(Lease.t()) :: Lease.t()
  def put_lease(%Lease{} = lease),
    do:
      Repo.insert!(lease,
        on_conflict: {:replace_all_except, [:resident_id, :path]},
        conflict_target: [:resident_id, :path]
      )

  @doc "Removes the lease on a path."
  @spec delete_lease(String.t()) :: :ok
  def delete_lease(path) do
    Repo.delete_all(from(l in Lease, where: ^tenant(), where: l.path == ^path))
    :ok
  end

  @doc "Gives a document from before this build the lineage the identity rebuild derived (seshat#149); a row with one keeps it."
  def fill_document_lineage(path, lineage) do
    Repo.update_all(
      from(d in Document, where: ^tenant(), where: d.path == ^path and is_nil(d.lineage)),
      set: [lineage: lineage]
    )

    :ok
  end

  @doc "Completes a document row with what the index read of it."
  def update_document(path, fields) when is_list(fields) do
    Repo.update_all(from(d in Document, where: ^tenant(), where: d.path == ^path), set: fields)
    :ok
  end

  # ---- chunks ----

  def any_chunks?, do: Repo.exists?(from(x in Chunk, where: ^tenant()))

  @doc "Replaces a document's chunks: a delete and one insert, or the delete alone when there are none."
  def replace_chunks(path, rows, opts \\ []) do
    Repo.delete_all(from(c in Chunk, where: ^tenant(), where: c.path == ^path), opts)
    rows |> Enum.chunk_every(1000) |> Enum.each(&Repo.insert_all(Chunk, &1, opts))
    :ok
  end

  @doc "A document's hash, its row held until the transaction ends: `{:ok, hash}`, or `:absent`."
  def document_hash_held(path) do
    case Repo.one(
           from(d in Document,
             where: ^tenant(),
             where: d.path == ^path,
             lock: "FOR UPDATE",
             select: {d.hash}
           )
         ) do
      {hash} -> {:ok, hash}
      nil -> :absent
    end
  end

  @doc "The nearest chunks of the admitted documents to a vector, at their admitted revisions and the model, nearest first, then by chunk and citation."
  def admitted_chunks(vector, model, docs, limit) do
    paths = Enum.map(docs, & &1.path)

    Nearest.nearest(
      "seshat_chunk_hnsw",
      limit,
      &admitted(vector, model, docs, paths, limit, &1),
      set: length(Enum.uniq(paths))
    )
  end

  # The admitted paths' chunks from the chunk table alone (apsu#83); each
  # document's revision, model and presence are read after, on the
  # candidates alone.
  @doc false
  def admitted(vector, model, docs, paths, limit, approximate) do
    hashes = Enum.map(docs, & &1.revision)
    citations = Enum.map(docs, & &1.citation)

    candidates =
      chunk_candidates(vector, limit, approximate, fn q ->
        from(c in q, where: c.path in ^paths)
      end)

    Repo.all(
      from(d in Document,
        join: c in subquery(candidates),
        on: c.resident_id == d.resident_id and c.path == d.path,
        join:
          a in fragment(
            "SELECT * FROM unnest(?::text[], ?::text[], ?::text[]) AS a(path, hash, citation)",
            ^paths,
            ^hashes,
            ^citations
          ),
        on: d.path == a.path and d.hash == a.hash,
        where: ^tenant(),
        where:
          d.embedded_with == ^model and not is_nil(d.paragraph_digest) and
            is_nil(d.missing_at),
        order_by: [c.distance, c.ordinal, a.citation],
        limit: ^limit,
        select: %{
          target: a.citation,
          chunk: c.ordinal,
          text: c.text,
          distance: c.distance,
          version: %{
            lineage: d.lineage,
            path: d.indexed_path,
            commit: d.indexed_commit,
            digest: d.paragraph_digest
          }
        }
      ),
      Nearest.savepoint()
    )
  end

  # Her chunks nearest `vector` from the chunk table alone, through its
  # index (`true`), exactly and bounded by `limit` (`:exact`, a search:
  # exact, nearest first, then by path and chunk), or exactly and whole
  # (`false`), narrowed by `where` on the chunk alone (apsu#83).
  defp chunk_candidates(vector, limit, :exact, where) do
    from(c in chunk_candidates(vector, limit, false, where),
      # oneiroi:allow vector_index a search she asks for reads exactly within its bound (seshat#198, apsu#83)
      order_by: [cosine_distance(c.embedding, ^vector), c.path, c.ordinal],
      limit: ^limit
    )
  end

  defp chunk_candidates(vector, limit, approximate, where) do
    from(c in Chunk,
      where: ^tenant(),
      select: %{
        resident_id: c.resident_id,
        path: c.path,
        ordinal: c.ordinal,
        text: c.text,
        distance: cosine_distance(c.embedding, ^vector)
      }
    )
    |> where.()
    |> Nearest.candidates(vector, limit, approximate)
  end

  @doc """
  The nearest chunks to a vector, with their documents, nearest first,
  then by path and chunk: the library's search, which she asks for, so
  exact (seshat#198, apsu#83), ranked on the chunk table alone and joined
  after. With `approximate: true` (its fallback, run inside
  `Oneiroi.Apsu.Nearest.scanning/2`) the candidates are read in the chunk
  index's order, then put in order by their exact distances.
  """
  def nearest(vector, limit, opts \\ []) do
    mode = if Keyword.get(opts, :approximate) == true, do: true, else: :exact
    candidates = chunk_candidates(vector, limit, mode, & &1)

    Repo.all(
      from(d in Document,
        join: c in subquery(candidates),
        on: c.resident_id == d.resident_id and c.path == d.path,
        where: ^tenant(),
        order_by: [c.distance, c.path, c.ordinal],
        limit: ^limit,
        select: %{
          path: c.path,
          ordinal: c.ordinal,
          lineage: d.lineage,
          commit: d.indexed_commit,
          indexed_path: d.indexed_path,
          text: c.text,
          kind: d.kind,
          title: d.title,
          status: d.status,
          source_repo: d.source_repo,
          source_commit: d.source_commit,
          source_path: d.source_path,
          distance: c.distance
        }
      )
    )
  end

  @doc """
  The nearest documents to a vector within a path filter, nearest first:
  `{:prefix, p}` keeps the paths under `p`, `{:except, [p]}` leaves out
  the paths under each `p`. One row a document, its nearest chunk, at
  most `limit` documents (seshat#53, the one search). A filter may come
  as `{:narrow, filter, narrow}` (kumbukumbu#69): `narrow` keeps to documents of
  the `:kinds` listed, of a `:status`, written by an `:author` (the
  actor kind of the last write), and with the
  `:date` field (`:created`, registration, or `:updated`, the last
  write) at or after `:from` and before `:to`.
  """
  def nearest_documents(vector, limit, filter, opts \\ [])

  def nearest_documents(vector, limit, {:narrow, filter, narrow}, opts) when is_list(narrow) do
    nearest(vector, limit, filter, narrow, opts)
  end

  def nearest_documents(vector, limit, filter, opts), do: nearest(vector, limit, filter, [], opts)

  # The nearest `limit` times four chunks within the path filter, then one
  # a document: the one search, which she asks for, so exact (seshat#198,
  # apsu#83), ranked on the chunk table alone. Narrowed by the documents'
  # fields, every chunk within the filter is a candidate, so the narrowing
  # never leaves it short; otherwise the ranking takes only what it
  # answers. With `approximate: true` the candidates are read in the
  # chunk index's order, a narrowing filtering them after, so it may
  # answer fewer, as an approximate read may.
  defp nearest(vector, limit, filter, narrow, opts) do
    mode =
      cond do
        Keyword.get(opts, :approximate) == true -> true
        narrow == [] -> :exact
        true -> false
      end

    vector
    |> documents(limit * 4, filter, narrow, mode)
    |> Enum.uniq_by(& &1.path)
    |> Enum.take(limit)
  end

  defp documents(vector, limit, filter, narrow, mode) do
    candidates = chunk_candidates(vector, limit, mode, &within(&1, filter))

    from(d in Document,
      as: :doc,
      join: c in subquery(candidates),
      on: c.resident_id == d.resident_id and c.path == d.path,
      where: ^tenant(),
      order_by: [c.distance, c.path, c.ordinal],
      limit: ^limit,
      select: %{
        path: c.path,
        ordinal: c.ordinal,
        lineage: d.lineage,
        commit: d.indexed_commit,
        indexed_path: d.indexed_path,
        text: c.text,
        kind: d.kind,
        title: d.title,
        written_at: d.written_at,
        registered_at: d.registered_at,
        status: d.status,
        distance: c.distance
      }
    )
    |> narrowed(narrow)
    |> Repo.all()
  end

  defp within(query, {:prefix, prefix}),
    do: from(c in query, where: like(c.path, ^(like_escape(prefix) <> "%")))

  defp within(query, {:except, prefixes}) do
    Enum.reduce(prefixes, query, fn prefix, q ->
      from(c in q, where: not like(c.path, ^(like_escape(prefix) <> "%")))
    end)
  end

  defp like_escape(text), do: String.replace(text, ~r/[%_\\]/, &("\\" <> &1))

  defp narrowed(query, narrow) do
    field = if narrow[:date] == :created, do: :registered_at, else: :written_at

    Enum.reduce(narrow, query, fn
      {:kinds, [_ | _] = kinds}, q ->
        from([doc: d] in q, where: d.kind in ^kinds)

      {:status, s}, q when is_binary(s) ->
        from([doc: d] in q, where: d.status == ^s)

      {:author, a}, q when is_binary(a) ->
        from([doc: d] in q, where: d.written_by_kind == ^a)

      {:from, %DateTime{} = at}, q ->
        from([doc: d] in q, where: field(d, ^field) >= ^at)

      {:to, %DateTime{} = at}, q ->
        from([doc: d] in q, where: field(d, ^field) < ^at)

      _other, q ->
        q
    end)
  end

  # ---- identity (seshat#143, #144) ----

  @doc "A path's history in her scope, in the order its acts were recorded."
  def path_history(path),
    do:
      Repo.all(
        from(h in PathHistory, where: ^tenant(), where: h.path == ^path, order_by: h.position)
      )

  @doc "`path_history/1` for many paths in one statement, `path => rows` (a path with none absent)."
  def path_histories([]), do: %{}

  def path_histories(paths),
    do:
      from(h in PathHistory,
        where: ^tenant(),
        where: h.path in ^paths,
        order_by: [h.path, h.position]
      )
      |> Repo.all()
      |> Enum.group_by(& &1.path)

  @doc "A lineage's rows in her scope, in order: every path it held and how it left each."
  def lineage_history(lineage),
    do:
      Repo.all(
        from(h in PathHistory,
          where: ^tenant(),
          where: h.lineage == ^lineage,
          # A move's two rows share a position: the leaving row comes first,
          # whatever order the plan reads them in.
          order_by: [asc: h.position, desc: fragment("? = 'moved_out'", h.event)]
        )
      )

  @doc "The paths whose latest act archived the lineage there: tombstone files, no documents (seshat#45 as amended)."
  def tombstone_paths do
    latest =
      from(h in PathHistory,
        where: ^tenant(),
        distinct: h.path,
        order_by: [asc: h.path, desc: h.position],
        select: %{path: h.path, event: h.event}
      )

    from(l in subquery(latest), where: l.event == "archived", select: l.path) |> Repo.all()
  end

  @doc "Inserts path-history rows, each once: a row already there is left as it is, never updated."
  def insert_path_history([]), do: 0

  def insert_path_history(rows) do
    {n, _} =
      Repo.insert_all(PathHistory, rows,
        on_conflict: :nothing,
        conflict_target: [:resident_id, :position, :path]
      )

    n
  end

  @doc "A house's or a workspace's path history at a path, in commit order."
  def house_path_history({kind, id}, path),
    do:
      Repo.all(
        from(h in HousePathHistory,
          where: h.scope_kind == ^kind and h.scope_id == ^id and h.path == ^path,
          # A row the identity rebuild derives from before this build is
          # inserted after the rows recorded since, at its commit's
          # instant: the instant orders them, the sequence within one.
          order_by: [h.at, h.sequence]
        )
      )

  @doc "A lineage's rows in a house's or a workspace's path history, in commit order (seshat#147's follow by house lineage)."
  def house_lineage_history({kind, id}, lineage),
    do:
      Repo.all(
        from(h in HousePathHistory,
          where: h.scope_kind == ^kind and h.scope_id == ^id and h.lineage == ^lineage,
          order_by: [h.at, h.sequence]
        )
      )

  @doc "Inserts a house's path-history rows, each once."
  def insert_house_path_history([]), do: 0

  def insert_house_path_history(rows) do
    {n, _} = Repo.insert_all(HousePathHistory, rows, on_conflict: :nothing)
    n
  end

  @doc "The copy edges of a lineage in a scope, oldest first."
  def copies({kind, id}, lineage),
    do:
      Repo.all(
        from(c in LineageCopy,
          where: c.scope_kind == ^kind and c.scope_id == ^id and c.lineage == ^lineage,
          order_by: c.at
        )
      )

  @doc "The copies made of a source lineage, in any scope."
  def copies_of({kind, id}, lineage),
    do:
      Repo.all(
        from(c in LineageCopy,
          where:
            c.source_scope_kind == ^kind and c.source_scope_id == ^id and
              c.source_lineage == ^lineage,
          order_by: c.at
        )
      )

  @doc "Records a copy edge, once a lineage and commit."
  def insert_copy(row) do
    Repo.insert_all(LineageCopy, [row], on_conflict: :nothing)
    :ok
  end

  @doc "A house's occurrences in one of its files."
  def house_references({kind, id}, path),
    do:
      Repo.all(
        from(r in HouseReference,
          where: r.scope_kind == ^kind and r.scope_id == ^id and r.from_path == ^path,
          order_by: r.ordinal
        )
      )

  @doc "Replaces a house file's occurrences, a carried string keeping its binding, its moment and its identity (seshat#149)."
  def replace_house_references({kind, id} = scope, path, rows) do
    carried =
      house_references(scope, path)
      |> Map.new(&{&1.target, %{binding: &1.binding, identity: &1.identity, moment: &1.moment}})

    Repo.delete_all(
      from(r in HouseReference,
        where: r.scope_kind == ^kind and r.scope_id == ^id and r.from_path == ^path
      )
    )

    rows = Enum.map(rows, &carry(&1, Map.get(carried, &1.target)))
    if rows != [], do: Repo.insert_all(HouseReference, rows)
    :ok
  end

  @doc "Every occurrence a house's or a workspace's files hold, by file and ordinal."
  def house_scope_references({kind, id}),
    do:
      Repo.all(
        from(r in HouseReference,
          where: r.scope_kind == ^kind and r.scope_id == ^id,
          order_by: [r.from_path, r.ordinal]
        )
      )

  @doc "Sets what the identity rebuild found of one house occurrence (seshat#149)."
  def update_house_reference({kind, id}, path, ordinal, fields) when is_list(fields) do
    Repo.update_all(
      from(r in HouseReference,
        where:
          r.scope_kind == ^kind and r.scope_id == ^id and r.from_path == ^path and
            r.ordinal == ^ordinal
      ),
      set: fields
    )

    :ok
  end

  @doc "The occurrences in the given houses' and workspaces' files whose identity matches, by `match/1`'s clause."
  def house_cited_by(scopes, match) when is_list(scopes) do
    scopes
    |> Enum.flat_map(fn {kind, id} ->
      from(r in HouseReference,
        where: r.scope_kind == ^kind and r.scope_id == ^id,
        order_by: [r.from_path, r.ordinal]
      )
      |> where_identity(match)
      |> Repo.all()
    end)
  end

  @doc "Her records' occurrences whose identity matches (seshat#145, #148), in citing order."
  def record_cited_by_identity(match),
    do:
      from(r in RecordReference,
        where: ^tenant(),
        order_by: [r.record_kind, r.record_id, r.ordinal]
      )
      |> where_identity(match)
      |> Repo.all()

  @doc """
  The occurrences in the words of the records `kinds` and `ids` name
  (seshat#145), none attached afterwards: the citing side of a traversal's
  authored connections (kumbukumbu/traversal#5). The caller pairs them.
  """
  def record_references_in(kinds, ids),
    do:
      Repo.all(
        from(r in RecordReference,
          where: ^tenant(),
          where: r.record_kind in ^kinds and r.record_id in ^ids and is_nil(r.attached_by),
          order_by: [r.record_kind, r.record_id, r.ordinal]
        )
      )

  @doc """
  The occurrences in records' words naming one of `identities` of
  `kinds` under `slug` (a day's row, which has no identity, by its
  ref), none attached afterwards: the cited side of a traversal's
  authored connections (kumbukumbu/traversal#5).
  """
  def record_references_naming(slug, kinds, identities),
    do:
      Repo.all(
        from(r in RecordReference,
          where: ^tenant(),
          where:
            r.slug == ^slug and r.kind in ^kinds and is_nil(r.attached_by) and
              (r.identity in ^identities or (is_nil(r.identity) and r.ref in ^identities)),
          order_by: [r.record_kind, r.record_id, r.ordinal]
        )
      )

  @doc "The references of the documents at `paths`, in their order."
  def references_in(paths),
    do:
      Repo.all(
        from(r in Reference,
          where: ^tenant(),
          where: r.from_path in ^paths,
          order_by: [r.from_path, r.ordinal]
        )
      )

  @doc """
  The documents' references naming one of `identities` of `kinds`, or
  one of the documents at `paths`, under `slug`.
  """
  def references_naming(slug, kinds, identities, paths),
    do:
      Repo.all(
        from(r in Reference,
          where: ^tenant(),
          where:
            r.slug == ^slug and
              ((r.kind in ^kinds and
                  (r.identity in ^identities or (is_nil(r.identity) and r.ref in ^identities))) or
                 (is_nil(r.identity) and r.path in ^paths)),
          order_by: [r.from_path, r.ordinal]
        )
      )

  @doc "One record's occurrences, its words' first and then each attached, in order."
  def record_references(record_kind, record_id),
    do:
      Repo.all(
        from(r in RecordReference,
          where: ^tenant(),
          where: r.record_kind == ^record_kind and r.record_id == ^record_id,
          order_by: [desc: is_nil(r.attached_by), asc: r.at, asc: r.ordinal]
        )
      )

  @doc "A record occurrence's binding, its moment and identity, written when the sweep binds it."
  def update_record_reference(row) do
    from(r in RecordReference,
      where: ^tenant(),
      where:
        r.record_kind == ^row.record_kind and r.record_id == ^row.record_id and
          r.ordinal == ^row.ordinal
    )
    |> Repo.update_all(set: [binding: row.binding, moment: row.moment, identity: row.identity])

    :ok
  end

  @doc "Every journal row of the scope's resident, oldest first (the record sweep, seshat#149)."
  def all_journal_entries,
    do: Repo.all(from(j in JournalEntry, where: ^tenant(), order_by: [j.day, j.number]))

  @doc "Every scene row of the scope's resident, oldest first (the record sweep, seshat#149)."
  def all_scenes, do: Repo.all(from(s in Scene, where: ^tenant(), order_by: [s.day, s.number]))

  @doc "Every record occurrence of the scope's resident, for the owner's report."
  def all_record_references,
    do:
      Repo.all(
        from(r in RecordReference,
          where: ^tenant(),
          order_by: [r.record_kind, r.record_id, r.ordinal]
        )
      )

  @doc "Records rows inserted; one already there (the same record, the same ordinal) stays."
  def insert_record_references(rows) do
    {n, _} = Repo.insert_all(RecordReference, rows, on_conflict: :nothing)
    n
  end

  @doc "Her occurrences whose identity matches, by `match/1`'s clause, in citing order."
  def cited_by_identity(match),
    do:
      from(r in Reference, where: ^tenant(), order_by: [r.from_path, r.ordinal])
      |> where_identity(match)
      |> Repo.all()

  # A document: bound to its lineage, or not bound yet and naming its
  # path. A session: the session whole and each of its turns. Anything
  # else: its identity under its scope and kind.
  defp where_identity(q, {:document, slug, path, lineage}),
    do:
      from(r in q,
        where:
          r.slug == ^slug and
            ((not is_nil(r.identity) and r.identity == ^(lineage || "")) or
               (is_nil(r.identity) and r.path == ^path))
      )

  # Her own thread whole: the document as above, and each of its
  # replies, a record of her scope (seshat#171).
  defp where_identity(q, {:document_thread, slug, path, lineage, thread}),
    do:
      from(r in q,
        where:
          r.slug == ^slug and
            ((not is_nil(r.identity) and r.identity == ^(lineage || "")) or
               (is_nil(r.identity) and r.path == ^path) or
               (r.kind == "thread" and like(r.identity, ^(thread <> "/%"))))
      )

  defp where_identity(q, {:session, slug, session}),
    do:
      from(r in q,
        where:
          r.slug == ^slug and r.kind == "transcript" and
            (r.identity == ^session or like(r.identity, ^(session <> "/%")))
      )

  defp where_identity(q, {:task, slug, task}),
    do:
      from(r in q,
        where:
          r.slug == ^slug and
            ((r.kind == "task" and r.identity == ^task) or
               (r.kind in ["step", "question"] and like(r.identity, ^(task <> ".%"))))
      )

  defp where_identity(q, {:thread, slug, thread}),
    do:
      from(r in q,
        where:
          r.slug == ^slug and r.kind == "thread" and
            (r.identity == ^thread or like(r.identity, ^(thread <> "/%")))
      )

  defp where_identity(q, {:identity, slug, kind, identity}),
    do: from(r in q, where: r.slug == ^slug and r.kind == ^kind and r.identity == ^identity)

  # ---- references ----

  def references(path),
    do:
      Repo.all(
        from(r in Reference, where: ^tenant(), where: r.from_path == ^path, order_by: r.ordinal)
      )

  def cited_by(target),
    do:
      Repo.all(
        from(r in Reference,
          where: ^tenant(),
          where: r.target == ^target,
          order_by: [r.from_path, r.ordinal]
        )
      )

  @doc "Every reference that resolved at least once, for the drift read."
  def once_resolved do
    Repo.all(
      from(r in Reference,
        where: ^tenant(),
        where: not is_nil(r.resolved_at),
        order_by: [r.from_path, r.ordinal]
      )
    )
  end

  @doc "Every occurrence in her files, by file and ordinal: what the identity rebuild binds (seshat#149)."
  def all_references,
    do: Repo.all(from(r in Reference, where: ^tenant(), order_by: [r.from_path, r.ordinal]))

  @doc "Sets what the identity rebuild found of one occurrence (seshat#149)."
  def update_reference(path, ordinal, fields) when is_list(fields) do
    Repo.update_all(
      from(r in Reference,
        where: ^tenant(),
        where: r.from_path == ^path and r.ordinal == ^ordinal
      ),
      set: fields
    )

    :ok
  end

  # An occurrence carried unchanged keeps what was found of it: its
  # binding, its moment (seshat#149) and when it first resolved.
  def replace_references(path, rows) do
    carried =
      from(r in Reference,
        where: ^tenant(),
        where: r.from_path == ^path,
        select: {r.target, %{binding: r.binding, identity: r.identity, moment: r.moment}}
      )
      |> Repo.all()
      |> Map.new()

    Repo.delete_all(from(r in Reference, where: ^tenant(), where: r.from_path == ^path))
    rows = Enum.map(rows, &carry(&1, Map.get(carried, &1.target)))
    if rows != [], do: Repo.insert_all(Reference, rows)
    :ok
  end

  # A bound document occurrence keeps its lineage as its identity.
  defp carry(row, %{binding: binding, identity: identity} = was) when not is_nil(binding),
    do:
      Map.merge(row, %{
        binding: binding,
        identity: row[:identity] || identity,
        moment: Map.get(was, :moment)
      })

  defp carry(row, _none), do: row

  @doc "Each document's citations of the resident's own bookmarks, path => numbers (kumbukumbu#53)."
  def bookmark_citations(slug) do
    from(r in Reference,
      where: ^tenant(),
      where: r.kind == "bookmark" and r.slug == ^slug,
      select: {r.from_path, r.ref}
    )
    |> Repo.all()
    |> Enum.flat_map(fn {path, ref} ->
      case Integer.parse(ref) do
        {n, ""} when n > 0 -> [{path, n}]
        _other -> []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "Deletes every edge minted from the kinds that never mint (spec §6.5), on every run."
  def delete_references_of_kinds(kinds) when is_list(kinds) do
    Repo.delete_all(from(r in Reference, where: ^tenant(), where: r.from_kind in ^kinds))
    :ok
  end

  @doc "Marks a reference with what resolving it found now; `resolved_at` is kept from the first time it resolved."
  def mark_reference(path, ordinal, resolved?, label, reason, now) do
    set = [resolved: resolved?, label: label, reason: reason, checked_at: now]

    Repo.update_all(
      from(r in Reference,
        where: ^tenant(),
        where: r.from_path == ^path and r.ordinal == ^ordinal
      ),
      set: set
    )

    if resolved? do
      Repo.update_all(
        from(r in Reference,
          where: ^tenant(),
          where: r.from_path == ^path and r.ordinal == ^ordinal and is_nil(r.resolved_at)
        ),
        set: [resolved_at: now]
      )
    end

    :ok
  end

  # ---- runs ----

  def insert_run(%IndexRun{} = run) do
    Repo.insert!(run)
    :ok
  end

  # Newest first by the table's own sequence, never the instant: two runs
  # in one instant (a write and the run it triggers, or the suite's fixed
  # clock) are two rows in a known order.
  def runs(limit),
    do:
      Repo.all(from(r in IndexRun, where: ^tenant(), order_by: [desc: r.sequence], limit: ^limit))

  # ---- discussions ----

  def discussions(path),
    do:
      Repo.all(
        from(d in Discussion, where: ^tenant(), where: d.path == ^path, order_by: d.opened_at)
      )

  @doc "The resident's own kinds, oldest first (seshat#51)."
  @spec user_kinds() :: [UserKind.t()]
  def user_kinds,
    do: Repo.all(from(k in UserKind, where: ^tenant(), order_by: [k.created_at, k.kind]))

  @doc "The system kinds' gates where they moved for the resident (seshat#51)."
  @spec kind_gates() :: [KindGate.t()]
  def kind_gates, do: Repo.all(from(g in KindGate, where: ^tenant(), select: g))

  @doc "The gate proposals, newest first (seshat#51)."
  @spec kind_gate_proposals() :: [KindGateProposal.t()]
  def kind_gate_proposals,
    do: Repo.all(from(p in KindGateProposal, where: ^tenant(), order_by: [desc: p.number]))

  @doc "Her theme proposals, newest first (seshat#56)."
  @spec theme_proposals() :: [ThemeProposal.t()]
  def theme_proposals,
    do: Repo.all(from(p in ThemeProposal, where: ^tenant(), order_by: [desc: p.number]))
end
