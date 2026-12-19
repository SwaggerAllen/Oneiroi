defmodule Oneiroi.Apsu.ObanJobsTest do
  use Oneiroi.DataCase, async: true

  alias Ecto.Adapters.SQL

  # A unique job's check (Oban's, on the worker, the queue, the
  # states and the period) reads the worker's recent jobs by index, never
  # every finished job. The crontab runs one a job each minute in one
  # transaction; scanning the table, one passed the pool's timeout in
  # production and the Cron plugin crashed on `:rollback`. Which plan
  # the planner picks depends on the table's statistics, which a
  # sandboxed transaction cannot give it, so the index is held here and
  # its plan was measured by hand (the migration's comment).
  test "the job table carries the index a unique check reads by worker and period" do
    %{rows: rows} =
      SQL.query!(
        Repo,
        "SELECT indexdef FROM pg_indexes WHERE tablename = 'oban_jobs' AND indexname = $1",
        ["oban_jobs_worker_inserted_at_index"]
      )

    assert [[definition]] = rows
    assert definition =~ "(worker, inserted_at)"
  end
end
