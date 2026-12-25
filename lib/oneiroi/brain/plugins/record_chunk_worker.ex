defmodule Oneiroi.Brain.Plugins.RecordChunkWorker do
  @moduledoc """
  The record chunks kept current and backfilled (kumbukumbu#246): every
  ten minutes a job a resident is queued for each active resident, and
  each job refreshes that resident's journal rows, scenes, positions, open
  letters and noun parts once, bounded by `KUMBUKUMBU_RECORD_CHUNK_PARTS`
  (`Oneiroi.Kumbukumbu.Retrieval.RecordChunks`). A job that leaves records waiting
  queues the next pass for the same resident, so a backlog (the records
  written before the chunks existed among them) is worked through a
  bounded batch at a time, each its own job, until none waits. The queue
  runs one job at a time, so two passes never embed the same words.

  Idempotent and resumable: a record whose words are already chunked costs
  nothing, and a pass stopped midway keeps every group it wrote. Never run
  at boot; the cron starts it, off the turn path. A cross-tenant job.

  A failing pass is tried at most three times, ten minutes and then
  twenty after its failure, never back to back, and the tick queues no
  resident who still has a pass waiting, running or due a retry, so one
  resident's failures are one chain of passes, not one more every tick.
  `KUMBUKUMBU_RECORD_CHUNKS_ENABLED` false stops the tick and ends any
  pass already queued without reading.
  """
  use Oneiroi.Worker,
    queue: :brain_record_chunks,
    unique: [period: 540, keys: [:resident_id, :pass]],
    max_attempts: 3

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Scope

  @actor Actor.new(:job, "brain_record_chunks")
  @live ~w(available scheduled executing retryable)

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: 600 * attempt

  def run(%{"resident_id" => id, "pass" => pass}) when is_binary(id) and is_integer(pass) do
    if enabled?(), do: pass(id, pass), else: :ok
  end

  def run(_tick) do
    if enabled?(),
      do: AgathosDaimon.active_residents() |> Enum.reject(&pending?(&1.id)) |> queue(),
      else: :ok
  end

  defp queue(rows) do
    Enum.reduce_while(rows, :ok, fn row, :ok ->
      case Jobs.enqueue(__MODULE__, %{"resident_id" => row.id, "pass" => 0}) do
        {:ok, _job} -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end

  defp enabled?, do: Config.fetch!(:kumbukumbu, :record_chunks_enabled)

  # A pass of the resident's still waiting, running or due a retry.
  defp pending?(id) do
    states = Scope.platform(fn -> Jobs.states(__MODULE__, %{"resident_id" => id}) end)
    Enum.any?(states, &(&1 in @live))
  end

  defp pass(id, pass) do
    case RecordChunks.refresh(id, Recall.embeddable(id), @actor) do
      {:ok, %{more: true}} ->
        with {:ok, _job} <- Jobs.enqueue(__MODULE__, %{"resident_id" => id, "pass" => pass + 1}),
             do: :ok

      {:ok, _figures} ->
        :ok

      {:error, %{kind: kind}} = failed ->
        Logger.warning("brain: record chunks not embedded for a resident (#{kind})")
        failed

      failed ->
        Logger.warning("brain: record chunks not embedded for a resident")
        failed
    end
  end
end
