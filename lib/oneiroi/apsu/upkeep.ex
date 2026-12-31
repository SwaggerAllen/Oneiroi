defmodule Oneiroi.Apsu.Upkeep do
  @moduledoc """
  The database's deliberate upkeep (apsu#86): a daily `VACUUM (ANALYZE)`
  of the tables declared below, each with why it is on the list, and a
  weekly `ANALYZE` of everything. Belt and braces beside autovacuum,
  never instead of it, and never `VACUUM FULL`, which locks a table
  against every read and write while it rewrites it.

  Both run off the turn path on one connection of the migrator's
  credential, which owns the tables (`Oneiroi.Repo.Migrator`), under a
  session advisory lock so one pass runs at a time anywhere. The vacuum
  takes one table at a time, each under its own statement timeout
  (`APSU_UPKEEP_TABLE_TIMEOUT_MS`) and a short lock timeout, so a table
  a build or a migration holds is passed over rather than waited on; each
  table's duration and its dead tuples before and after are logged, and a
  table past its timeout is logged and passed over, the rest still taken.
  """

  require Logger

  alias Oneiroi.Apsu.Error
  alias Oneiroi.Config
  alias Oneiroi.Repo.Migrator

  @type table :: %{name: String.t(), reason: String.t()}
  @type outcome ::
          {:vacuumed, %{ms: non_neg_integer(), before: integer() | nil, after: integer() | nil}}
          | {:skipped, String.t()}
          | {:timed_out, non_neg_integer()}
          | {:error, Oneiroi.Error.t()}

  @registry [
    %{
      name: "kumbukumbu_message",
      reason:
        "every message is updated after it lands (its seal, its domain, its account on a reveal), so it carries several dead versions for each live row"
    },
    %{
      name: "kumbukumbu_retrieval_use",
      reason:
        "a row for each use of every turn, its counts and routes rewritten by later recordings; autovacuum had never reached it"
    },
    %{
      name: "kumbukumbu_context_injection",
      reason: "the largest projection, a row for each section of every turn, moved on a reveal"
    },
    %{
      name: "kumbukumbu_turn",
      reason:
        "each turn's row is written at its start and updated at its capture, its model and its seal"
    },
    %{
      name: "kumbukumbu_passage",
      reason: "her passages are replaced whenever they are refreshed, a delete and an insert each"
    },
    %{
      name: "seshat_chunk",
      reason: "a document's chunks are replaced on every write of it"
    },
    %{
      name: "apsu_span",
      reason: "a row for every request, job and turn, pruned nightly (apsu#26)"
    },
    %{
      name: "oban_jobs",
      reason:
        "every job is updated through each of its states and archived after (apsu#103): the most churned table there is"
    },
    %{
      name: "eventstore.events",
      reason:
        "the log, append-only and the largest table: a vacuum marks its pages all-visible and frozen, and keeps its statistics"
    },
    %{
      name: "eventstore.stream_events",
      reason: "a row for each event in each stream it is linked to, append-only and as large"
    },
    %{
      name: "eventstore.streams",
      reason: "every stream's row is updated on every append to it"
    },
    %{
      name: "eventstore.subscriptions",
      reason: "every subscription's checkpoint is rewritten as it handles events"
    },
    %{
      name: "eventstore.snapshots",
      reason: "an aggregate's snapshot is replaced every few dozen events (kumbukumbu#172)"
    }
  ]

  # One pass at a time anywhere: across nodes, a deploy's overlap and a
  # job Lifeline rescued while it still ran.
  @lock "apsu:upkeep"

  # A table another session holds against a vacuum (an index build, a
  # migration) is passed over at once rather than queued behind.
  @lock_timeout_ms 5_000

  @doc "The tables the daily vacuum takes, each with why (apsu#86)."
  @spec registry() :: [table()]
  def registry, do: @registry

  @doc """
  `VACUUM (ANALYZE)` of each of `tables` in turn (apsu#86): `{:ok,
  outcomes}`, each table's name and outcome, or `:busy` when another pass
  holds the lock and nothing was done. `timeout_ms` is each table's
  statement timeout, `APSU_UPKEEP_TABLE_TIMEOUT_MS` unless given.
  """
  @spec vacuum([table()], keyword()) :: {:ok, [{String.t(), outcome()}]} | :busy
  def vacuum(tables, opts \\ []) do
    timeout =
      Keyword.get_lazy(opts, :timeout_ms, fn ->
        Config.fetch!(:apsu, :upkeep_table_timeout_ms)
      end)

    locked(fn -> Enum.map(tables, &{&1.name, one(&1, timeout)}) end)
  end

  @doc """
  `ANALYZE` of every table the migrator owns (apsu#86), under
  `APSU_UPKEEP_ANALYZE_TIMEOUT_MS`: `{:ok, outcome}` or `:busy`.
  """
  @spec analyze(keyword()) :: {:ok, outcome() | :analyzed} | :busy
  def analyze(opts \\ []) do
    timeout =
      Keyword.get_lazy(opts, :timeout_ms, fn ->
        Config.fetch!(:apsu, :upkeep_analyze_timeout_ms)
      end)

    locked(fn ->
      started = now()
      Logger.info("apsu: analyzing every table (apsu#86)")

      case timed("ANALYZE", timeout) do
        :ok ->
          Logger.info("apsu: analyzed every table in #{now() - started} ms (apsu#86)")
          :analyzed

        {:timed_out, _ms} = out ->
          Logger.warning(
            "apsu: the weekly analyze passed its #{timeout} ms after #{now() - started} ms; the tables it reached keep their statistics (apsu#86)"
          )

          out

        {:error, _e} = out ->
          out
      end
    end)
  end

  defp one(table, timeout) do
    case owned(table.name) do
      nil ->
        why = "it is not in this database"
        Logger.info("apsu: upkeep passes over #{table.name}: #{why} (apsu#86)")
        {:skipped, why}

      false ->
        why = "the migrator does not own it, so a vacuum would only warn"
        Logger.warning("apsu: upkeep passes over #{table.name}: #{why} (apsu#86)")
        {:skipped, why}

      true ->
        vacuum_one(table, timeout)
    end
  end

  defp vacuum_one(table, timeout) do
    before = dead(table.name)
    started = now()

    case timed(statement(table.name), timeout) do
      :ok ->
        ms = now() - started
        after_ = dead(table.name)

        Logger.info(
          "apsu: vacuumed #{table.name} in #{ms} ms, dead tuples #{show(before)} before and #{show(after_)} after (apsu#86)"
        )

        {:vacuumed, %{ms: ms, before: before, after: after_}}

      {:timed_out, ms} = out ->
        Logger.warning(
          "apsu: the vacuum of #{table.name} was cancelled after #{ms} ms, past its #{timeout} ms or waiting on a lock; it is passed over until tomorrow and autovacuum still has it (apsu#86)"
        )

        out

      {:error, e} = out ->
        Logger.warning(
          "apsu: the vacuum of #{table.name} failed; the next table is taken (apsu#86)",
          Oneiroi.Error.metadata(e)
        )

        out
    end
  end

  @doc "The one statement the vacuum runs on a table: never `FULL` (apsu#86)."
  @spec statement(String.t()) :: String.t()
  def statement(name), do: "VACUUM (ANALYZE) " <> name

  defp timed(sql, timeout) do
    started = now()
    query!("SET statement_timeout = #{Integer.to_string(timeout)}")
    query!("SET lock_timeout = #{Integer.to_string(@lock_timeout_ms)}")

    try do
      # The names are this module's own literals or the caller's list.
      # sobelow_skip ["SQL.Query"]
      query!(sql)
      :ok
    rescue
      exception in Postgrex.Error ->
        case exception.postgres do
          %{code: code} when code in [:query_canceled, :lock_not_available] ->
            {:timed_out, now() - started}

          _other ->
            {:error, Error.caught(:apsu_upkeep_failed, :apsu_upkeep_statement_failed, exception)}
        end
    after
      query!("RESET statement_timeout")
      query!("RESET lock_timeout")
    end
  end

  # `true` the migrator owns it, `false` not, `nil` no such table.
  defp owned(name) do
    %{rows: [[owned]]} =
      query!(
        "SELECT CASE WHEN to_regclass($1) IS NULL THEN NULL ELSE " <>
          "pg_has_role(current_user, (SELECT relowner FROM pg_class WHERE oid = to_regclass($1)), 'USAGE') " <>
          "OR (SELECT rolsuper FROM pg_roles WHERE rolname = current_user) END",
        [name]
      )

    owned
  end

  # The statistics' own count, read fresh: a session caches what it read.
  defp dead(name) do
    query!("SELECT pg_stat_clear_snapshot()")

    case query!("SELECT n_dead_tup FROM pg_stat_all_tables WHERE relid = to_regclass($1)", [name]) do
      %{rows: [[n]]} -> n
      %{rows: []} -> nil
    end
  end

  defp show(nil), do: "unknown"
  defp show(n), do: Integer.to_string(n)

  defp locked(fun) do
    on_migrator(fn ->
      %{rows: [[locked]]} = query!("SELECT pg_try_advisory_lock(hashtext($1))", [@lock])

      if locked do
        try do
          {:ok, fun.()}
        after
          query!("SELECT pg_advisory_unlock(hashtext($1))", [@lock])
        end
      else
        :busy
      end
    end)
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp query!(sql, params \\ []), do: Migrator.query!(sql, params, timeout: :infinity)

  # A pool of the migrator's own for the pass, stopped after it, as the
  # background indexes' build has (apsu#82): the application role cannot
  # vacuum the tables, and a pass holding a connection for minutes must
  # not hold one of the Repo's. Checked out once, so the lock and the
  # session's settings stay on it.
  defp on_migrator(fun) do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Migrator.checkout(fun, timeout: :infinity)
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end
end
