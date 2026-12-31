defmodule Oneiroi.Seshat.Library.Publications do
  @moduledoc """
  Her publications as the rows hold them (seshat/library#20, #21): every
  read of what is published goes through here, never through a file.

  A commit of a path is public when it was published and no unpublish of
  the path came after its publish (by instant, then by the event's place
  in the log, `seq`, for two acts at one instant): `seshat_publication` holds every
  commit published, `seshat_unpublication` each path's latest unpublish.
  Read so, the answer does not depend on the order the rows arrived in
  (the projection's fold, the migration's seed, the migration job's
  catch-up), and a fold run twice changes nothing.

  The rows are folded by `Oneiroi.Seshat.Library.Projectors.Publications`
  and seeded once from the library streams' own events (`seed_statements/0`,
  run by the migration that makes the tables, before any read switches
  to them).
  """

  import Ecto.Query, only: [from: 2, subquery: 1]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Store.Publication
  alias Oneiroi.Seshat.Store.Unpublication

  @published "Elixir.Oneiroi.Seshat.Events.DocumentPublished"
  @unpublished "Elixir.Oneiroi.Seshat.Events.DocumentUnpublished"

  @doc "Every public commit of hers, oldest first: `%{path, commit, at, by, note}`."
  @spec public(String.t()) :: [map()]
  def public(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(p in public_query(resident_id),
          order_by: [asc: p.at, asc: p.seq],
          select: %{path: p.path, commit: p.sha, at: p.at, by: p.actor, note: p.note}
        )
      )
    end)
  end

  @doc "The commit of `path` public last, or nil."
  @spec latest(String.t(), String.t()) :: String.t() | nil
  def latest(resident_id, path) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(p in public_query(resident_id),
          where: p.path == ^path,
          order_by: [desc: p.at, desc: p.seq],
          limit: 1,
          select: p.sha
        )
      )
    end)
  end

  @doc """
  Her files published now, newest publication first, one a path: `%{path,
  commit, at, by, note}`, `limit` from `offset`, with the whole count.
  """
  @spec current(String.t(), non_neg_integer(), pos_integer()) :: {[map()], non_neg_integer()}
  def current(resident_id, offset, limit) do
    Scope.resident(resident_id, fn ->
      latest =
        from(p in public_query(resident_id),
          distinct: p.path,
          order_by: [asc: p.path, desc: p.at, desc: p.seq],
          select: %{path: p.path, commit: p.sha, at: p.at, by: p.actor, note: p.note}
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

  # Published, and not unpublished since.
  defp public_query(resident_id),
    do:
      from(p in Publication,
        left_join: u in Unpublication,
        on: u.resident_id == p.resident_id and u.path == p.path,
        where: p.resident_id == ^resident_id,
        where: is_nil(u.at) or fragment("(?, ?) > (?, ?)", p.at, p.seq, u.at, u.seq)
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
      note: e.note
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
      note: e.note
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
              note: fragment("EXCLUDED.note")
            ]
          ]
        ),
      conflict_target: [:resident_id, :path, :sha]
    ]

  @doc "The upsert options for an unpublication row: the latest unpublish of a path wins."
  def unpublication_conflict,
    do: [
      on_conflict:
        from(u in Unpublication,
          where: u.resident_id == fragment("EXCLUDED.resident_id"),
          where: fragment("(?, ?) < (EXCLUDED.at, EXCLUDED.seq)", u.at, u.seq),
          update: [
            set: [
              seq: fragment("EXCLUDED.seq"),
              sha: fragment("EXCLUDED.sha"),
              at: fragment("EXCLUDED.at"),
              actor: fragment("EXCLUDED.actor"),
              note: fragment("EXCLUDED.note")
            ]
          ]
        ),
      conflict_target: [:resident_id, :path]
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
  sets. Idempotent, as the fold is.
  """
  @spec seed_statements() :: [String.t()]
  def seed_statements do
    [
      """
      INSERT INTO seshat_publication (resident_id, path, sha, at, actor, note, seq)
      SELECT DISTINCT ON ((d->>'id'), (d->>'path'), (d->>'commit'))
             (d->>'id')::uuid, d->>'path', d->>'commit', (d->>'at')::timestamptz,
             coalesce(d->'actor'->>'kind', '') || ':' || coalesce(d->'actor'->>'id', ''), d->>'note', seq
        FROM (SELECT CASE jsonb_typeof(ev.data) WHEN 'string' THEN (ev.data #>> '{}')::jsonb ELSE ev.data END AS d,
                     se.stream_version AS seq
                FROM eventstore.stream_events se
                JOIN eventstore.events ev ON ev.event_id = se.event_id
               WHERE se.stream_id = 0 AND ev.event_type = '#{@published}') e
       WHERE d->>'path' IS NOT NULL AND d->>'commit' IS NOT NULL AND d->>'at' IS NOT NULL
       ORDER BY (d->>'id'), (d->>'path'), (d->>'commit'), (d->>'at')::timestamptz DESC, seq DESC
      ON CONFLICT (resident_id, path, sha) DO UPDATE
         SET at = EXCLUDED.at, actor = EXCLUDED.actor, note = EXCLUDED.note, seq = EXCLUDED.seq
       WHERE (seshat_publication.at, seshat_publication.seq) < (EXCLUDED.at, EXCLUDED.seq)
      """,
      """
      INSERT INTO seshat_unpublication (resident_id, path, sha, at, actor, note, seq)
      SELECT DISTINCT ON ((d->>'id'), (d->>'path'))
             (d->>'id')::uuid, d->>'path', d->>'commit', (d->>'at')::timestamptz,
             coalesce(d->'actor'->>'kind', '') || ':' || coalesce(d->'actor'->>'id', ''), d->>'note', seq
        FROM (SELECT CASE jsonb_typeof(ev.data) WHEN 'string' THEN (ev.data #>> '{}')::jsonb ELSE ev.data END AS d,
                     se.stream_version AS seq
                FROM eventstore.stream_events se
                JOIN eventstore.events ev ON ev.event_id = se.event_id
               WHERE se.stream_id = 0 AND ev.event_type = '#{@unpublished}') e
       WHERE d->>'path' IS NOT NULL AND d->>'at' IS NOT NULL
       ORDER BY (d->>'id'), (d->>'path'), (d->>'at')::timestamptz DESC, seq DESC
      ON CONFLICT (resident_id, path) DO UPDATE
         SET sha = EXCLUDED.sha, at = EXCLUDED.at, actor = EXCLUDED.actor, note = EXCLUDED.note, seq = EXCLUDED.seq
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
