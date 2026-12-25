defmodule Oneiroi.Janus.Preparation.ForkWorker do
  @moduledoc """
  A succession's fork copy, made off her yes (janus#4) once a verified
  backup is set (janus#74): enqueued by the export from whichever of
  `Opened` and `BackupSet` is recorded second, it asks the records port for the
  copy and records it on the succession (`Successions.fork/3`). The copy
  is her whole history and rows, copied in batches (sima-qian#81), so it
  runs as a job, never inside her turn.
  """
  # Three attempts, one copy (janus#124): a failed attempt is recorded and
  # the next resumes the copy at the batch that failed, every batch that
  # landed kept (sima-qian#81); the sweep's job starts it over.
  use Oneiroi.Worker, queue: :janus_fork, max_attempts: 3

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Successions

  def run(%{"resident_id" => resident_id, "episode" => episode, "sweep" => true}),
    do: resident_id |> Successions.sweep_and_fork(episode, Actor.platform()) |> settled()

  def run(%{"resident_id" => resident_id, "episode" => episode}),
    do: resident_id |> Successions.fork(episode, Actor.platform()) |> settled()

  # No backup, no fork (janus#74): refused once and not tried again, so a
  # backup set later enqueues the fork afresh.
  defp settled({:error, %{kind: :janus_fork_needs_backup} = refused}), do: {:cancel, refused}
  defp settled(result), do: result

  @doc "Enqueues the fork again (janus#35), unique on the moment asked, so a spent job never blocks it."
  @spec retry(String.t(), pos_integer()) :: :ok | {:error, term()}
  def retry(resident_id, episode) do
    args = %{"resident_id" => resident_id, "episode" => episode, "sweep" => true}

    # One at a time (2026-11-26: two presses ran two sweeps that blocked
    # each other): a second press while one waits or runs is the same
    # job; a spent one never blocks the next.
    case Jobs.enqueue(__MODULE__, args,
           unique: [
             period: :infinity,
             keys: [:resident_id, :episode, :sweep],
             states: [:available, :scheduled, :executing, :retryable]
           ]
         ) do
      {:ok, _job} -> :ok
      {:error, refused} -> {:error, refused}
    end
  end

  @doc "Enqueues the fork for `episode`; unique on the episode, so a doubled insert is one job."
  @spec enqueue(String.t(), pos_integer()) :: :ok | {:error, term()}
  def enqueue(resident_id, episode) do
    args = %{"resident_id" => resident_id, "episode" => episode}

    case Jobs.enqueue(__MODULE__, args,
           unique: [period: :infinity, keys: [:resident_id, :episode]]
         ) do
      {:ok, _job} -> :ok
      {:error, refused} -> {:error, refused}
    end
  end
end
