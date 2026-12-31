defmodule Oneiroi.Apsu.JobArchiveWorker do
  @moduledoc """
  The job table's retention and the archive's (apsu#103): every ten
  minutes, Oban's finished jobs (completed, cancelled, discarded) older
  than `APSU_JOB_RETENTION_DAYS` are moved to `apsu_job_archive`, a
  batch at a time, and deleted from `oban_jobs`. A job waiting,
  scheduled, executing or retrying is never touched, whatever its
  instants say. The same pass then deletes the archive rows whose job
  finished longer ago than `APSU_JOB_RETENTION_DAYS` and
  `APSU_JOB_ARCHIVE_DAYS` together, counted from the row's
  `finished_at`, never from when it was archived.

  The archive row keeps the job's id, worker, queue, final state,
  attempt and attempts allowed, when it was inserted, last attempted and
  finished, how many errors it had and its last error, scrubbed and cut
  to 500 characters; never its args or meta, which can carry
  residents' words. A batch's delete and insert are one transaction, and
  the rows it takes are locked and skip rows another pass holds, so a
  job is archived once and never lost; the archive's deletion takes its
  rows the same way. A cross-tenant job under the platform scope, named
  in apsu#103.
  """
  use Oneiroi.Worker, queue: :apsu_jobs, max_attempts: 1

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.LogRedacting
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # A batch's rows, and the most batches one pass moves: 1,000 rows a
  # transaction keeps each short, and twenty a pass, every ten minutes,
  # is 120,000 an hour, past anything the crontab and the queues insert.
  # Bounds, not measured. The archive's deletion has the same bounds of
  # its own, counted apart from the move's.
  @batch 1_000
  @batches 20
  # The last error's length in the archive; the table's longest field.
  @error_chars 500
  # The states the archive takes; every other state stays in Oban's
  # table. The state alone decides.
  @finished ~w(completed cancelled discarded)

  # Takes a batch of finished jobs past the cutoff, locked, skipping rows
  # another transaction holds, deletes them and returns what the archive
  # keeps. The finishing instant is the state's own.
  @take """
  WITH picked AS (
    SELECT id FROM oban_jobs
    WHERE state::text = ANY($3)
      AND COALESCE(completed_at, cancelled_at, discarded_at) < $1
    LIMIT $2
    FOR UPDATE SKIP LOCKED
  )
  DELETE FROM oban_jobs AS j USING picked
  WHERE j.id = picked.id
  RETURNING j.id, j.worker, j.queue, j.state::text, j.attempt, j.max_attempts,
    j.inserted_at, j.attempted_at,
    CASE j.state::text
      WHEN 'completed' THEN j.completed_at
      WHEN 'cancelled' THEN j.cancelled_at
      ELSE j.discarded_at
    END,
    COALESCE(cardinality(j.errors), 0),
    left(j.errors[cardinality(j.errors)] ->> 'error', 4 * $4::integer)
  """

  # Takes a batch of archive rows whose job finished before the cutoff,
  # locked, skipping rows another transaction holds, and deletes them.
  @prune """
  WITH picked AS (
    SELECT job_id FROM apsu_job_archive
    WHERE finished_at < $1
    LIMIT $2
    FOR UPDATE SKIP LOCKED
  )
  DELETE FROM apsu_job_archive AS a USING picked
  WHERE a.job_id = picked.job_id
  """

  def run(_args) do
    now = Clock.now()
    _ = archive(now)
    _ = prune(now)
    :ok
  end

  @doc """
  Moves the jobs finished before `now` less the retention to the
  archive, `batch` rows a transaction and at most `batches` of them;
  returns how many moved.
  """
  @spec archive(DateTime.t(), pos_integer(), pos_integer()) :: non_neg_integer()
  def archive(%DateTime{} = now, batch \\ @batch, batches \\ @batches) do
    days = Config.fetch!(:apsu, :job_retention_days)
    pass(&move/2, cutoff(now, days), batch, batches, 0)
  end

  @doc """
  Deletes the archive rows whose job finished before `now` less the
  retention and the archive's days together, `batch` rows a transaction
  and at most `batches` of them; returns how many were deleted.
  """
  @spec prune(DateTime.t(), pos_integer(), pos_integer()) :: non_neg_integer()
  def prune(%DateTime{} = now, batch \\ @batch, batches \\ @batches) do
    days =
      Config.fetch!(:apsu, :job_retention_days) + Config.fetch!(:apsu, :job_archive_days)

    pass(&delete/2, cutoff(now, days), batch, batches, 0)
  end

  defp cutoff(now, days), do: now |> DateTime.add(-days * 86_400) |> DateTime.to_naive()

  defp pass(_step, _cutoff, _batch, 0, done), do: done

  defp pass(step, cutoff, batch, left, done) do
    case step.(cutoff, batch) do
      ^batch -> pass(step, cutoff, batch, left - 1, done + batch)
      fewer -> done + fewer
    end
  end

  defp delete(cutoff, batch) do
    Scope.platform(fn ->
      %{num_rows: n} = Repo.query!(@prune, [cutoff, batch])
      n
    end)
  end

  defp move(cutoff, batch) do
    Scope.platform(fn ->
      %{rows: rows} = Repo.query!(@take, [cutoff, batch, @finished, @error_chars])

      {_, _} =
        Repo.insert_all("apsu_job_archive", Enum.map(rows, &entry/1),
          on_conflict: :nothing,
          conflict_target: [:job_id]
        )

      length(rows)
    end)
  end

  defp entry([id, worker, queue, state, attempt, max, inserted, attempted, finished, n, error]) do
    %{
      job_id: id,
      worker: worker,
      queue: queue,
      state: state,
      attempt: attempt,
      max_attempts: max,
      inserted_at: inserted,
      attempted_at: attempted,
      finished_at: finished,
      error_count: n,
      last_error: error && error |> LogRedacting.redact() |> String.slice(0, @error_chars)
    }
  end
end
