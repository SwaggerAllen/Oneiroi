defmodule Oneiroi.Seshat.Library.Publications do
  @moduledoc """
  Her publications as the rows hold them (seshat/library#20, #21): every
  read of what is published goes through here, never through a file.

  A publication is a document's, followed by its lineage (seshat#144):
  each row is one commit published, at the path that commit holds the
  file (where its words are read), with the lineage it was published
  for, and a document's unpublish is by lineage too. So a move re-keys
  nothing: the rows are read by lineage, the document shown at the path
  it holds now, and the path it moved from is only the move's pointer,
  which a citation follows (seshat#145). `key` is the lineage, or
  `path:<path>` for a row whose lineage is not known.

  A commit is public when it was published and no unpublish of its
  document came after its publish (by instant, then by the event's place
  in the log, `seq`, for two acts at one instant): `seshat_publication`
  holds every commit published, `seshat_unpublication` each document's
  latest unpublish. Read so, the answer does not depend on the order the
  rows arrived in (the projection's fold, the migration's seed, the
  migration job's catch-up), and a fold run twice changes nothing.

  The rows are folded by `Oneiroi.Seshat.Library.Projectors.Publications`
  and seeded once from the library streams' own events (`seed_statements/0`,
  run by the migration that makes the tables, before any read switches
  to them).
  """

  import Ecto.Query, only: [from: 2, subquery: 1]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Store.PathHistory
  alias Oneiroi.Seshat.Store.Publication
  alias Oneiroi.Seshat.Store.Unpublication

  @published "Elixir.Oneiroi.Seshat.Events.DocumentPublished"
  @unpublished "Elixir.Oneiroi.Seshat.Events.DocumentUnpublished"

  # The path a row's document holds now: its lineage's row in the library.
  defmacrop now_path(p) do
    quote do
      fragment(
        "(SELECT d.path FROM seshat_document d WHERE d.resident_id = ? AND d.lineage = ? LIMIT 1)",
        unquote(p).resident_id,
        unquote(p).lineage
      )
    end
  end

  defmacrop row(p) do
    quote do
      %{
        path: unquote(p).path,
        commit: unquote(p).sha,
        at: unquote(p).at,
        by: unquote(p).actor,
        note: unquote(p).note,
        lineage: unquote(p).lineage,
        now: coalesce(now_path(unquote(p)), unquote(p).path)
      }
    end
  end

  @doc """
  Every public commit of hers, oldest first: `%{path, commit, at, by,
  note, lineage, now}`, `path` the one the commit holds the file at and
  `now` the path its document holds today (`path` when it holds none).
  """
  @spec public(String.t()) :: [map()]
  def public(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(p in public_query(resident_id),
          order_by: [asc: p.at, asc: p.seq],
          select: row(p)
        )
      )
    end)
  end

  @doc """
  The public commits of the document `path` names, oldest first, as
  `public/1` gives them: the lineage holding the path now, else the last
  one that held it (a path it moved from, seshat#145), and any row of
  the path whose lineage is not known.
  """
  @spec of(String.t(), String.t()) :: [map()]
  def of(resident_id, path) do
    query =
      case lineage_for(resident_id, path) do
        nil ->
          from(p in public_query(resident_id), where: p.path == ^path)

        lineage ->
          from(p in public_query(resident_id),
            where: p.lineage == ^lineage or (is_nil(p.lineage) and p.path == ^path)
          )
      end

    Scope.resident(resident_id, fn ->
      Repo.all(from(p in query, order_by: [asc: p.at, asc: p.seq], select: row(p)))
    end)
  end

  @doc "The commit public last of the document `path` names (`of/2`), or nil."
  @spec latest(String.t(), String.t()) :: String.t() | nil
  def latest(resident_id, path) do
    case latest_row(resident_id, path) do
      %{commit: sha} -> sha
      nil -> nil
    end
  end

  @doc "The publication public last of the document `path` names (`of/2`), as `public/1` gives it, or nil."
  @spec latest_row(String.t(), String.t()) :: map() | nil
  def latest_row(resident_id, path), do: resident_id |> of(path) |> List.last()

  @doc """
  The lineage `path` names (seshat#145): the one holding it now, else the
  last one that held it, else nil.
  """
  @spec lineage_for(String.t(), String.t()) :: String.t() | nil
  def lineage_for(resident_id, path) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(d in Document,
          where: d.resident_id == ^resident_id and d.path == ^path and not is_nil(d.lineage),
          limit: 1,
          select: d.lineage
        )
      ) ||
        Repo.one(
          from(h in PathHistory,
            where: h.resident_id == ^resident_id and h.path == ^path,
            order_by: [desc: h.position],
            limit: 1,
            select: h.lineage
          )
        )
    end)
  end

  @doc """
  The paths `lineage` was moved to `path` from, newest move first: the
  move that brought it to `path`, then the one that brought it to the
  path it came from, and so on, back to where it began; `[]` when it
  was never moved here.
  """
  @spec moves_in(String.t(), String.t() | nil, String.t()) :: [String.t()]
  def moves_in(_resident_id, nil, _path), do: []

  def moves_in(resident_id, lineage, path) do
    rows =
      Scope.resident(resident_id, fn ->
        Repo.all(
          from(h in PathHistory,
            where: h.resident_id == ^resident_id and h.lineage == ^lineage,
            order_by: [desc: h.position],
            select: %{path: h.path, event: h.event, other: h.other_path, position: h.position}
          )
        )
      end)

    chain(rows, path, nil)
  end

  # The arrival at `path` before `before`: a move in goes on at its
  # source; any other arrival is where the lineage began.
  defp chain(rows, path, before) do
    case Enum.find(
           rows,
           &(&1.path == path and &1.event in ~w(moved_in archived_in written adopted imported) and
               (before == nil or &1.position < before))
         ) do
      %{event: event, other: from, position: at}
      when event in ~w(moved_in archived_in) and
             is_binary(from) ->
        [from | chain(rows, from, at)]

      _began ->
        []
    end
  end

  @doc "The path `lineage` holds now, or nil."
  @spec now(String.t(), String.t() | nil) :: String.t() | nil
  def now(_resident_id, nil), do: nil

  def now(resident_id, lineage) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(d in Document,
          where: d.resident_id == ^resident_id and d.lineage == ^lineage,
          limit: 1,
          select: d.path
        )
      )
    end)
  end

  @doc """
  Her documents published now, newest publication first, one a document
  (a lineage), each at the path it holds now, never at a path it moved
  from: `%{path, commit, at, by, note, lineage, published_at}`,
  `published_at` the path the commit holds it at; `limit` from `offset`,
  with the whole count.
  """
  @spec current(String.t(), non_neg_integer(), pos_integer()) :: {[map()], non_neg_integer()}
  def current(resident_id, offset, limit) do
    Scope.resident(resident_id, fn ->
      latest =
        from(p in public_query(resident_id),
          distinct: p.key,
          order_by: [asc: p.key, desc: p.at, desc: p.seq],
          select: %{
            path: coalesce(now_path(p), p.path),
            published_at: p.path,
            commit: p.sha,
            at: p.at,
            by: p.actor,
            note: p.note,
            lineage: p.lineage
          }
        )

      total = Repo.one(from(l in subquery(latest), select: count()))

      rows =
        Repo.all(
          from(l in subquery(latest),
            order_by: [desc: l.at, asc: l.path],
            offset: ^offset,
            limit: ^limit
          )
        )

      {rows, total}
    end)
  end

  # Published, and not unpublished since: an unpublish of its document,
  # by lineage, or by path for a row whose lineage is not known.
  defp public_query(resident_id),
    do:
      from(p in Publication,
        as: :p,
        where: p.resident_id == ^resident_id,
        where:
          not exists(
            from(u in Unpublication,
              where: u.resident_id == parent_as(:p).resident_id,
              where:
                u.key == parent_as(:p).key or
                  (is_nil(parent_as(:p).lineage) and u.path == parent_as(:p).path),
              where:
                fragment(
                  "(?, ?) >= (?, ?)",
                  u.at,
                  u.seq,
                  parent_as(:p).at,
                  parent_as(:p).seq
                ),
              select: 1
            )
          )
      )

  # ---- the fold ----

  @doc "The row a publish folds to, `seq` its place in the log."
  def publication_row(%Events.DocumentPublished{} = e, seq),
    do: %{
      seq: seq,
      resident_id: e.id,
      path: e.path,
      sha: e.commit,
      at: instant(e.at),
      actor: who(e.actor),
      note: e.note,
      lineage: e.lineage
    }

  @doc "The row an unpublish folds to, `seq` its place in the log."
  def unpublication_row(%Events.DocumentUnpublished{} = e, seq),
    do: %{
      seq: seq,
      resident_id: e.id,
      path: e.path,
      sha: e.commit,
      at: instant(e.at),
      actor: who(e.actor),
      note: e.note,
      lineage: e.lineage
    }

  @doc "The upsert options for a publication row: a later publish of the same commit moves it on, an earlier one never back."
  def publication_conflict,
    do: [
      on_conflict:
        from(p in Publication,
          # The conflicting row is the same tenant's: named so the query
          # says so (the tenant_predicate check).
          where: p.resident_id == fragment("EXCLUDED.resident_id"),
          where: fragment("(?, ?) < (EXCLUDED.at, EXCLUDED.seq)", p.at, p.seq),
          update: [
            set: [
              seq: fragment("EXCLUDED.seq"),
              at: fragment("EXCLUDED.at"),
              actor: fragment("EXCLUDED.actor"),
              note: fragment("EXCLUDED.note"),
              lineage: fragment("coalesce(?, EXCLUDED.lineage)", p.lineage)
            ]
          ]
        ),
      conflict_target: [:resident_id, :path, :sha]
    ]

  @doc "The upsert options for an unpublication row: the latest unpublish of a document (its `key`) wins."
  def unpublication_conflict,
    do: [
      on_conflict:
        from(u in Unpublication,
          where: u.resident_id == fragment("EXCLUDED.resident_id"),
          where: fragment("(?, ?) < (EXCLUDED.at, EXCLUDED.seq)", u.at, u.seq),
          update: [
            set: [
              seq: fragment("EXCLUDED.seq"),
              path: fragment("EXCLUDED.path"),
              sha: fragment("EXCLUDED.sha"),
              at: fragment("EXCLUDED.at"),
              actor: fragment("EXCLUDED.actor"),
              note: fragment("EXCLUDED.note")
            ]
          ]
        ),
      conflict_target: [:resident_id, :key]
    ]

  @doc """
  Folds `events` (hers, any order, each `{event, seq}`) into the rows, as
  the projection does: what the migration job runs over her stream to
  take in a publish recorded between the seed and the projection's
  start. Safe to run again.
  """
  @spec fold(String.t(), [{struct(), non_neg_integer()}]) :: :ok
  def fold(resident_id, events) do
    Scope.resident(resident_id, fn ->
      for {%{id: ^resident_id} = e, seq} <- events, do: folded(e, seq)
    end)

    :ok
  end

  defp folded(%Events.DocumentPublished{} = e, seq),
    do: Repo.insert_all(Publication, [publication_row(e, seq)], publication_conflict())

  defp folded(%Events.DocumentUnpublished{} = e, seq),
    do: Repo.insert_all(Unpublication, [unpublication_row(e, seq)], unpublication_conflict())

  defp folded(_other, _seq), do: :skip

  # ---- the seed ----

  @doc """
  The migration's seed: every `DocumentPublished` and `DocumentUnpublished`
  the event store holds, as rows, under the platform scope the migration
  sets. Idempotent, as the fold is. A publish recorded before its event
  carried a lineage is given the one her path history says held its
  path then: the last to arrive there (written, adopted, imported, moved
  or archived in) before the publish on her stream; none known, the row
  is the path's alone.
  """
  @spec seed_statements() :: [String.t()]
  def seed_statements do
    [
      """
      INSERT INTO seshat_publication (resident_id, path, sha, at, actor, note, seq, lineage)
      SELECT DISTINCT ON ((d->>'id'), (d->>'path'), (d->>'commit'))
             (d->>'id')::uuid, d->>'path', d->>'commit', (d->>'at')::timestamptz,
             coalesce(d->'actor'->>'kind', '') || ':' || coalesce(d->'actor'->>'id', ''), d->>'note', seq,
             coalesce(
               (d->>'lineage')::uuid,
               (SELECT h.lineage FROM seshat_path_history h
                 WHERE h.resident_id = (d->>'id')::uuid AND h.path = d->>'path'
                   AND h.position < version
                   AND h.event IN ('written', 'adopted', 'imported', 'moved_in', 'archived_in')
                 ORDER BY h.position DESC LIMIT 1))
        FROM (SELECT CASE jsonb_typeof(ev.data) WHEN 'string' THEN (ev.data #>> '{}')::jsonb ELSE ev.data END AS d,
                     se.stream_version AS seq, se.original_stream_version AS version
                FROM eventstore.stream_events se
                JOIN eventstore.events ev ON ev.event_id = se.event_id
               WHERE se.stream_id = 0 AND ev.event_type = '#{@published}') e
       WHERE d->>'path' IS NOT NULL AND d->>'commit' IS NOT NULL AND d->>'at' IS NOT NULL
       ORDER BY (d->>'id'), (d->>'path'), (d->>'commit'), (d->>'at')::timestamptz DESC, seq DESC
      ON CONFLICT (resident_id, path, sha) DO UPDATE
         SET at = EXCLUDED.at, actor = EXCLUDED.actor, note = EXCLUDED.note, seq = EXCLUDED.seq,
             lineage = coalesce(seshat_publication.lineage, EXCLUDED.lineage)
       WHERE (seshat_publication.at, seshat_publication.seq) < (EXCLUDED.at, EXCLUDED.seq)
      """,
      """
      INSERT INTO seshat_unpublication (resident_id, path, sha, at, actor, note, seq, lineage)
      SELECT DISTINCT ON ((d->>'id'), coalesce(d->>'lineage', 'path:' || (d->>'path')))
             (d->>'id')::uuid, d->>'path', d->>'commit', (d->>'at')::timestamptz,
             coalesce(d->'actor'->>'kind', '') || ':' || coalesce(d->'actor'->>'id', ''), d->>'note', seq,
             (d->>'lineage')::uuid
        FROM (SELECT CASE jsonb_typeof(ev.data) WHEN 'string' THEN (ev.data #>> '{}')::jsonb ELSE ev.data END AS d,
                     se.stream_version AS seq
                FROM eventstore.stream_events se
                JOIN eventstore.events ev ON ev.event_id = se.event_id
               WHERE se.stream_id = 0 AND ev.event_type = '#{@unpublished}') e
       WHERE d->>'path' IS NOT NULL AND d->>'at' IS NOT NULL
       ORDER BY (d->>'id'), coalesce(d->>'lineage', 'path:' || (d->>'path')), (d->>'at')::timestamptz DESC, seq DESC
      ON CONFLICT (resident_id, key) DO UPDATE
         SET path = EXCLUDED.path, sha = EXCLUDED.sha, at = EXCLUDED.at, actor = EXCLUDED.actor,
             note = EXCLUDED.note, seq = EXCLUDED.seq
       WHERE (seshat_unpublication.at, seshat_unpublication.seq) < (EXCLUDED.at, EXCLUDED.seq)
      """
    ]
  end

  defp instant(%DateTime{} = at), do: at

  defp instant(at) when is_binary(at) do
    {:ok, dt, _} = DateTime.from_iso8601(at)
    dt
  end

  defp who(%{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp who(%{"kind" => kind, "id" => id}), do: "#{kind}:#{id}"
  defp who(_other), do: "platform:"
end
