defmodule Oneiroi.Brain.RecordChunkWorker do
  @moduledoc """
  The record chunks kept current and backfilled (kumbukumbu#238): every
  ten minutes a job a resident is queued for each active resident, and
  each job refreshes that resident's journal rows, scenes, positions, open
  letters and noun parts once, bounded by `KUMBUKUMBU_RECORD_CHUNK_PARTS`
  (`Oneiroi.Kumbukumbu.RecordChunks`). A job that leaves records waiting
  queues the next pass for the same resident, so a backlog (the records
  written before the chunks existed among them) is worked through a
  bounded batch at a time, each its own job, until none waits. The queue
  runs one job at a time, so two passes never embed the same words.

  Idempotent and resumable: a record whose words are already chunked costs
  nothing, and a pass stopped midway keeps every group it wrote. Never run
  at boot; the cron starts it, off the turn path. A cross-tenant job.
  """
  use Oneiroi.Worker,
    queue: :brain_record_chunks,
    unique: [period: 540, keys: [:resident_id, :pass]]

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Recall
  alias Oneiroi.Kumbukumbu.RecordChunks

  @actor Actor.new(:job, "brain_record_chunks")

  def run(%{"resident_id" => id, "pass" => pass}) when is_binary(id) and is_integer(pass) do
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

  def run(_tick) do
    AgathosDaimon.active_residents()
    |> Enum.reduce_while(:ok, fn row, :ok ->
      case Jobs.enqueue(__MODULE__, %{"resident_id" => row.id, "pass" => 0}) do
        {:ok, _job} -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end
end
