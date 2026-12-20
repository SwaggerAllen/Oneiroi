defmodule Oneiroi.Repo.Migrations.ApsuObanJobsWorkerIndex do
  use Ecto.Migration

  # A unique job's check finds the worker's recent jobs by index
  #. Oban's check filters on the worker, the queue, the states
  # and `inserted_at` within the period, and its own indexes lead with
  # the state, so a check that counts `completed` scanned every finished
  # job of the queue, or the whole table: 47,728 blocks for one
  # `Oneiroi.Sunna.TickWorker` check over 766,560 rows locally. The
  # crontab runs one such check a job, in one transaction each minute;
  # in production one passed the pool's 15 s timeout and the Cron plugin
  # crashed on `:rollback` (2026-12-18). With this index the check reads
  # a handful of blocks whatever the table holds. It serves
  # `Oneiroi.Apsu.Jobs`'s reads by worker as well.
  #
  # Built concurrently, so the job inserts and updates never wait on it.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS oban_jobs_worker_inserted_at_index " <>
        "ON oban_jobs (worker, inserted_at)",
      [],
      timeout: :infinity
    )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS oban_jobs_worker_inserted_at_index")
  end
end
