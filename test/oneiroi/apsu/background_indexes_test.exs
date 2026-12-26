defmodule Oneiroi.Apsu.BackgroundIndexesTest do
  @moduledoc """
  The background indexes (apsu#82): built after a deploy by a job, never
  by a migration; a valid one is left alone, an invalid one dropped and
  built again, one whose pgvector is too old skipped.
  """
  # Sync: a concurrent build waits for every transaction that wrote to
  # its table, so no async test's sandbox may hold one while it runs,
  # and the passage index it builds is the table's own, not the test's.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.BackgroundIndexes
  alias Oneiroi.Apsu.IndexBuildWorker
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Repo.Migrator
  alias Oneiroi.Scope

  @passage "kumbukumbu_passage_paragraph_hnsw"
  @scratch "apsu_background_index_scratch"

  # Every statement here is on a migrator connection of its own,
  # outside the sandbox, as the build's are. What a test built is dropped
  # before the next and after the last, once its sandbox has let go of
  # the table: a drop in its own on_exit would wait on the sandbox's lock.
  setup_all do
    on_exit(&clean/0)
  end

  setup do
    clean()
  end

  defp clean do
    migrator(
      Enum.map(BackgroundIndexes.registry(), &"DROP INDEX IF EXISTS #{&1.name}") ++
        ["DROP TABLE IF EXISTS #{@scratch}"]
    )

    Enum.each(BackgroundIndexes.registry(), &Nearest.forget(&1.name))
    :ok
  end

  defp migrator(statements) do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Enum.map(statements, &Migrator.query(&1, []))
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end

  defp valid(name) do
    %{rows: rows} =
      Repo.query!(
        "SELECT i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = $1",
        [name]
      )

    case rows do
      [[valid]] -> valid
      [] -> nil
    end
  end

  defp pgvector do
    %{rows: [[version]]} =
      Repo.query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'")

    version
  end

  defp scratch(opts) do
    %{
      name: "#{@scratch}_n",
      table: @scratch,
      definition: "(n)",
      pgvector: Keyword.get(opts, :pgvector),
      column: "n",
      decision: "apsu#82"
    }
  end

  test "the job is queued once a node boots and daily after, one at a time" do
    {Oban.Plugins.Cron, opts} =
      List.keyfind(Keyword.fetch!(Apsu.oban_config(), :plugins), Oban.Plugins.Cron, 0)

    crontab = Keyword.fetch!(opts, :crontab)
    assert {"@reboot", IndexBuildWorker} in crontab
    assert Enum.count(crontab, &match?({_, IndexBuildWorker}, &1)) == 2
    assert {:apsu_indexes, 1} in Keyword.fetch!(Apsu.oban_config(), :queues)
  end

  test "the job builds the passage index where pgvector has iterative scans, and the read then uses it" do
    refute Scope.platform(fn -> RetrievalStore.passage_index?() end)

    assert :ok = perform_job(IndexBuildWorker, %{})

    if Nearest.iterative_scans?(pgvector()) do
      assert valid(@passage)
      assert Scope.platform(fn -> RetrievalStore.passage_index?() end)

      # The read's ordering is the index's expression: with sequential
      # scans priced out, the planner reads the approximate order from it.
      Scope.platform(fn ->
        Repo.query!("SELECT set_config('enable_seqscan', 'off', true)")

        %{rows: plan} =
          Repo.query!(
            "EXPLAIN SELECT hash FROM kumbukumbu_passage WHERE paragraph " <>
              "ORDER BY (embedding::halfvec(1536)) <=> (($1::vector)::halfvec(1536)) LIMIT 4",
            [Pgvector.new(List.duplicate(0.5, 1536))]
          )

        assert Enum.any?(plan, fn [line] -> line =~ @passage end)
      end)
    else
      assert valid(@passage) == nil
      refute Scope.platform(fn -> RetrievalStore.passage_index?() end)
    end

    # Run again, it finds the index as it left it and does nothing.
    before = valid(@passage)
    assert :ok = perform_job(IndexBuildWorker, %{})
    assert valid(@passage) == before
  end

  test "an index a failed concurrent build left invalid is dropped and built again" do
    migrator([
      "CREATE TABLE #{@scratch} (n integer)",
      "INSERT INTO #{@scratch} VALUES (1), (1)",
      # A unique build over a duplicate fails and leaves its index invalid.
      "CREATE UNIQUE INDEX CONCURRENTLY #{@scratch}_n ON #{@scratch} (n)"
    ])

    assert valid("#{@scratch}_n") == false

    assert {:ok, [{_, :built}]} = BackgroundIndexes.build([scratch([])])
    assert valid("#{@scratch}_n") == true

    assert {:ok, [{_, :present}]} = BackgroundIndexes.build([scratch([])])
  end

  test "an index whose pgvector is too old is skipped and nothing is built" do
    migrator(["CREATE TABLE #{@scratch} (n integer)"])

    assert {:ok, [{_, {:skipped, why}}]} = BackgroundIndexes.build([scratch(pgvector: "99.0.0")])
    assert why =~ "older than the 99.0.0"
    assert valid("#{@scratch}_n") == nil
  end

  test "a failed build is dropped, named and retried by the job" do
    migrator(["CREATE TABLE #{@scratch} (n integer)"])
    bad = %{scratch([]) | definition: "(no_such_column)"}
    good = %{scratch([]) | name: "#{@scratch}_m", definition: "(n)"}

    # One index failing leaves the others built, and the job retries it.
    assert {:ok, [{_, {:error, %{kind: :apsu_index_unbuilt}}}, {_, :built}]} =
             BackgroundIndexes.build([bad, good])

    assert valid("#{@scratch}_n") == nil
    assert valid("#{@scratch}_m") == true
  end

  test "a second build while one holds the lock does nothing" do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Migrator.checkout(fn ->
        Migrator.query!("SELECT pg_advisory_lock(hashtext('apsu:background_indexes'))")
        Migrator.put_dynamic_repo(previous)
        assert :busy = BackgroundIndexes.build([scratch([])])
        Migrator.put_dynamic_repo(pid)
        Migrator.query!("SELECT pg_advisory_unlock(hashtext('apsu:background_indexes'))")
      end)
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end
end
