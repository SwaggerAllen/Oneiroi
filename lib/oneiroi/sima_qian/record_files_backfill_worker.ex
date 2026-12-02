defmodule Oneiroi.SimaQian.RecordFilesBackfillWorker do
  @moduledoc """
  The one-time backfill of the per-record files (sima-qian#78) for what
  was written before they were rendered on write: every session, every
  bookmark, letter and letter to her next self of one resident, or of
  every resident with no `resident_id`, which fans out a job each.
  Idempotent: a file already as it renders commits nothing, so it may
  run again, and the deploy or the operator runs it (SETUP.md), never a
  test against production.
  """
  use Oneiroi.Worker, queue: :sima_qian_records, unique: [period: 60, keys: [:resident_id]]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian.RecordFiles

  def run(%{"resident_id" => id}) when is_binary(id) do
    records =
      Enum.map(Kumbukumbu.sessions({:resident, id}), &{"transcript", %{"key" => &1.key}}) ++
        Enum.map(Kumbukumbu.bookmarks(id), &{"bookmark", %{"number" => &1.number}}) ++
        Enum.map(Kumbukumbu.letters(id), &{"letter", %{"number" => &1.number}}) ++
        Enum.map(AgathosDaimon.self_letters(id), &{"self_letter", %{"number" => &1.number}})

    Enum.reduce_while(records, :ok, fn {record, args}, :ok ->
      case RecordFiles.write(id, record, args) do
        :ok -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end

  def run(_all) do
    # A fork's copy is no one's record to render (sima-qian#67).
    for(r <- AgathosDaimon.residents(), r.state != "fork", do: r.id)
    |> Enum.reduce_while(:ok, fn id, :ok ->
      case Jobs.enqueue(__MODULE__, %{"resident_id" => id}) do
        {:ok, _job} -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end
end
