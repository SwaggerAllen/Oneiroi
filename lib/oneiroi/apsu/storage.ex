defmodule Oneiroi.Apsu.Storage do
  @moduledoc """
  Where the database's disk goes (apsu#85): sizes and counts only, never
  a row's content. Every table by its total size, split into heap,
  indexes and TOAST, with its live and dead tuples, when it was last
  vacuumed and analyzed, the planner's row estimate and its own
  autovacuum options; the database's size and when its counters were
  last reset; what the write-ahead log and the replication slots hold
  where this role may read them; the autovacuum settings; and the oldest
  open transaction this role can see, since one held open keeps every
  dead tuple younger than it.

  Read under the platform scope, from the catalogs and the statistics
  views alone. A view this role may not read answers `nil` with the
  reason's code, never the failure.
  """

  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @tables 80

  @settings ~w(autovacuum autovacuum_naptime autovacuum_max_workers autovacuum_vacuum_scale_factor
               autovacuum_vacuum_threshold autovacuum_vacuum_insert_scale_factor
               autovacuum_analyze_scale_factor autovacuum_analyze_threshold
               autovacuum_vacuum_cost_limit autovacuum_vacuum_cost_delay autovacuum_work_mem
               maintenance_work_mem idle_in_transaction_session_timeout max_wal_size wal_keep_size
               track_counts default_statistics_target)

  @doc "The storage picture: tables, database, WAL, slots, settings, open transactions."
  @spec report() :: map()
  def report do
    Scope.platform(fn ->
      %{
        database: database(),
        tables: tables(),
        wal: wal(),
        replication_slots: slots(),
        vacuums_running: vacuums(),
        transactions: transactions(),
        settings: settings()
      }
    end)
  end

  defp tables do
    %{rows: rows} =
      Repo.query!(
        "SELECT s.schemaname, s.relname, pg_total_relation_size(s.relid), pg_relation_size(s.relid), " <>
          "pg_indexes_size(s.relid), coalesce(pg_total_relation_size(nullif(c.reltoastrelid, 0)), 0), " <>
          "s.n_live_tup, s.n_dead_tup, s.n_mod_since_analyze, c.reltuples, s.last_vacuum, s.last_autovacuum, " <>
          "s.last_analyze, s.last_autoanalyze, s.vacuum_count, s.autovacuum_count, s.analyze_count, " <>
          "s.autoanalyze_count, c.reloptions FROM pg_stat_user_tables s JOIN pg_class c ON c.oid = s.relid " <>
          "ORDER BY pg_total_relation_size(s.relid) DESC LIMIT $1",
        [@tables]
      )

    for [
          schema,
          name,
          total,
          heap,
          indexes,
          toast,
          live,
          dead,
          modified,
          estimate,
          vacuum,
          autovacuum,
          analyze,
          autoanalyze,
          vacuums,
          autovacuums,
          analyzes,
          autoanalyzes,
          options
        ] <- rows do
      %{
        schema: schema,
        name: name,
        total_bytes: total,
        heap_bytes: heap,
        index_bytes: indexes,
        toast_bytes: toast,
        live: live,
        dead: dead,
        modified_since_analyze: modified,
        planner_rows: estimate,
        last_vacuum: vacuum,
        last_autovacuum: autovacuum,
        last_analyze: analyze,
        last_autoanalyze: autoanalyze,
        vacuums: vacuums,
        autovacuums: autovacuums,
        analyzes: analyzes,
        autoanalyzes: autoanalyzes,
        options: options || []
      }
    end
  end

  defp database do
    %{rows: [[bytes, reset, rollbacks]]} =
      Repo.query!(
        "SELECT pg_database_size(current_database()), d.stats_reset, d.xact_rollback " <>
          "FROM pg_stat_database d WHERE d.datname = current_database()"
      )

    %{bytes: bytes, stats_reset: reset, rollbacks: rollbacks}
  end

  defp wal do
    readable(
      "SELECT count(*), coalesce(sum(size), 0) FROM pg_ls_waldir()",
      fn [[files, bytes]] -> %{files: files, bytes: bytes} end
    )
  end

  defp slots do
    readable(
      "SELECT slot_name, slot_type, active, " <>
        "pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)::bigint FROM pg_replication_slots",
      fn rows ->
        for [name, type, active, retained] <- rows,
            do: %{name: name, type: type, active: active, retained_bytes: retained}
      end
    )
  end

  # Which tables a vacuum is working on now, and how far.
  defp vacuums do
    readable(
      "SELECT c.relname, p.phase, p.heap_blks_total, p.heap_blks_scanned, p.index_vacuum_count " <>
        "FROM pg_stat_progress_vacuum p LEFT JOIN pg_class c ON c.oid = p.relid",
      fn rows ->
        for [name, phase, total, scanned, passes] <- rows,
            do: %{
              table: name,
              phase: phase,
              heap_blocks: total,
              scanned: scanned,
              index_passes: passes
            }
      end
    )
  end

  # The sessions by kind and state, and the oldest open transaction and
  # the oldest held snapshot among those this role may see; never a
  # query's text, a user or an address.
  defp transactions do
    %{rows: rows} =
      Repo.query!(
        "SELECT backend_type, coalesce(state, 'unseen'), count(*), " <>
          "max(extract(epoch FROM now() - xact_start))::bigint, max(age(backend_xmin))::bigint " <>
          "FROM pg_stat_activity GROUP BY 1, 2 ORDER BY 1, 2"
      )

    for [type, state, count, oldest, xmin] <- rows,
        do: %{
          backend: type,
          state: state,
          count: count,
          oldest_transaction_seconds: oldest,
          oldest_snapshot_age: xmin
        }
  end

  defp settings do
    %{rows: rows} =
      Repo.query!("SELECT name, setting, unit FROM pg_settings WHERE name = ANY($1)", [@settings])

    Map.new(rows, fn [name, setting, unit] ->
      {name, if(unit, do: "#{setting} #{unit}", else: setting)}
    end)
  end

  # A view this role may not read is said to be unread, by its code. Each
  # statement is a literal of this module.
  # sobelow_skip ["SQL.Query"]
  defp readable(sql, fun) do
    case Repo.query(sql, [], mode: :savepoint) do
      {:ok, %{rows: rows}} -> fun.(rows)
      {:error, %Postgrex.Error{postgres: %{code: code}}} -> %{unread: Atom.to_string(code)}
      {:error, _} -> %{unread: "error"}
    end
  end
end
