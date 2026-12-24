defmodule Oneiroi.Apsu.UpkeepTest do
  @moduledoc """
  The database's upkeep (apsu#86): a daily vacuum of the declared tables,
  one at a time, each logged with its duration and its dead tuples, a
  table past its timeout passed over; a weekly analyze of everything;
  never `VACUUM FULL`.
  """
  # Sync: the vacuum and the lock below run on migrator connections of
  # their own, outside the sandbox, against tables every test shares.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import ExUnit.CaptureLog

  require Logger

  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.AnalyzeWorker
  alias Oneiroi.Apsu.Upkeep
  alias Oneiroi.Apsu.VacuumWorker
  alias Oneiroi.Repo.Migrator

  @scratch "apsu_upkeep_scratch"

  setup do
    migrator(["DROP TABLE IF EXISTS #{@scratch}"])
    on_exit(fn -> migrator(["DROP TABLE IF EXISTS #{@scratch}"]) end)
    :ok
  end

  defp migrator(statements) do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Enum.map(statements, &Migrator.query!(&1, []))
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end

  # The per-table lines are info, below the suite's level; raised for
  # the call alone, safe since a sync test runs with no other beside it.
  defp info_log(fun) do
    level = Logger.level()
    Logger.configure(level: :info)

    try do
      capture_log([level: :info], fun)
    after
      Logger.configure(level: level)
    end
  end

  defp scratch, do: %{name: @scratch, reason: "the test's own"}

  test "the vacuum is queued daily and the analyze weekly, on a queue of one" do
    {Oban.Plugins.Cron, opts} =
      List.keyfind(Keyword.fetch!(Apsu.oban_config(), :plugins), Oban.Plugins.Cron, 0)

    crontab = Keyword.fetch!(opts, :crontab)
    assert {"37 11 * * *", VacuumWorker} in crontab
    assert {"7 12 * * 0", AnalyzeWorker} in crontab
    assert {:apsu_upkeep, 1} in Keyword.fetch!(Apsu.oban_config(), :queues)
  end

  test "the declared list names why each table is on it, and the statement is never FULL" do
    names = Enum.map(Upkeep.registry(), & &1.name)

    for table <-
          ~w(kumbukumbu_message kumbukumbu_retrieval_use kumbukumbu_context_injection eventstore.events kumbukumbu_passage seshat_chunk apsu_span oban_jobs),
        do: assert(table in names)

    assert Enum.all?(Upkeep.registry(), &(is_binary(&1.reason) and &1.reason != ""))
    assert names == Enum.uniq(names)

    for name <- names do
      assert Upkeep.statement(name) == "VACUUM (ANALYZE) " <> name
      refute Upkeep.statement(name) =~ "FULL"
    end
  end

  test "the job vacuums every declared table and logs each one's duration and dead tuples" do
    log = info_log(fn -> assert :ok = perform_job(VacuumWorker, %{}) end)

    for %{name: name} <- Upkeep.registry() do
      assert log =~
               ~r/vacuumed #{Regex.escape(name)} in \d+ ms, dead tuples \S+ before and \S+ after/
    end
  end

  test "a table is vacuumed and its dead tuples read before and after" do
    migrator([
      "CREATE TABLE #{@scratch} (n integer)",
      "INSERT INTO #{@scratch} SELECT generate_series(1, 2000)",
      "DELETE FROM #{@scratch}"
    ])

    assert {:ok, [{@scratch, {:vacuumed, %{ms: ms, before: before, after: after_}}}]} =
             Upkeep.vacuum([scratch()])

    assert is_integer(ms)
    assert is_nil(before) or is_integer(before)
    assert is_nil(after_) or is_integer(after_)
  end

  test "a table past its timeout is passed over and logged, and the next is still taken" do
    migrator(["CREATE TABLE #{@scratch} (n integer)"])
    parent = self()

    # Another session holds the table against a vacuum until told.
    holder =
      Task.async(fn ->
        {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
        Migrator.put_dynamic_repo(pid)

        Migrator.transaction(fn ->
          Migrator.query!("LOCK TABLE #{@scratch} IN SHARE UPDATE EXCLUSIVE MODE")
          send(parent, :held)
          receive do: (:release -> :ok)
        end)

        Supervisor.stop(pid)
      end)

    assert_receive :held, 5_000
    next = %{name: "oban_jobs", reason: "the next"}

    log =
      capture_log(fn ->
        assert {:ok, [{@scratch, {:timed_out, _ms}}, {"oban_jobs", {:vacuumed, _}}]} =
                 Upkeep.vacuum([scratch(), next], timeout_ms: 200)
      end)

    assert log =~ "the vacuum of #{@scratch} was cancelled"

    send(holder.pid, :release)
    Task.await(holder)
  end

  test "a table not in the database is passed over, named" do
    absent = %{name: "apsu_no_such_table", reason: "none"}
    assert {:ok, [{_, {:skipped, why}}]} = Upkeep.vacuum([absent])
    assert why =~ "not in this database"
  end

  test "a second pass while one holds the lock does nothing" do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Migrator.checkout(fn ->
        Migrator.query!("SELECT pg_advisory_lock(hashtext('apsu:upkeep'))")
        Migrator.put_dynamic_repo(previous)
        assert :busy = Upkeep.vacuum([scratch()])
        assert :busy = Upkeep.analyze()
        Migrator.put_dynamic_repo(pid)
        Migrator.query!("SELECT pg_advisory_unlock(hashtext('apsu:upkeep'))")
      end)
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end

  test "the weekly analyze takes every table and logs its duration" do
    log = info_log(fn -> assert :ok = perform_job(AnalyzeWorker, %{}) end)
    assert log =~ ~r/analyzed every table in \d+ ms/
  end
end
