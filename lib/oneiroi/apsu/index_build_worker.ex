defmodule Oneiroi.Apsu.IndexBuildWorker do
  @moduledoc """
  Builds the background indexes (apsu#82, `Oneiroi.Apsu.BackgroundIndexes`):
  queued by the crontab once a node boots and daily after, never by a
  migration, so a deploy never waits on a build. Its queue runs one at a
  time and a job waits while another is queued, retrying or running; a
  build already running elsewhere holds the lock and this one does
  nothing. A failed build is tried again, fifteen minutes and then thirty
  after, and the daily run picks it up past that, so it is tried at most
  four times a day; until it is built its readers stay exact.
  """
  use Oneiroi.Worker,
    queue: :apsu_indexes,
    unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]],
    max_attempts: 3

  alias Oneiroi.Apsu.BackgroundIndexes

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: 900 * attempt

  def run(_args) do
    case BackgroundIndexes.build(BackgroundIndexes.registry()) do
      :busy ->
        Logger.info(
          "apsu: another background index build holds the lock; this one does nothing (apsu#82)"
        )

        :ok

      {:ok, outcomes} ->
        failed(outcomes)
    end
  end

  # The first failure fails the job, so Oban retries it; the indexes
  # built beside it are present on the retry and left alone.
  defp failed(outcomes) do
    case for({_name, {:error, e}} <- outcomes, do: e) do
      [] -> :ok
      [e | _] -> {:error, e}
    end
  end
end
