defmodule Oneiroi.Janus.Preparation.CheckWorker do
  @moduledoc """
  A pool model's operational check (janus#69): enqueued by the export
  when an add or her witness's "check again" records the check as
  running, it runs the check through the provider port and records it
  on the pool entry (`Successions.run_check/3`). One job attempt: the
  check's own retries are inside it, and the exhausted set is its
  record. Unique on the entry while waiting or running, so a doubled
  insert is one job and a later "check again" is a new one.
  """
  use Oneiroi.Worker, queue: :janus_check, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Preparation.Service

  def run(%{"resident_id" => resident_id, "episode" => episode, "model" => model}),
    do: Service.run_check(resident_id, episode, model)

  @doc "Enqueues one check."
  @spec enqueue(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  def enqueue(resident_id, episode, model) do
    args = %{"resident_id" => resident_id, "episode" => episode, "model" => model}

    case Jobs.enqueue(__MODULE__, args,
           unique: [
             period: :infinity,
             keys: [:resident_id, :episode, :model],
             states: [:available, :scheduled, :executing, :retryable]
           ]
         ) do
      {:ok, _job} -> :ok
      {:error, refused} -> {:error, refused}
    end
  end
end
