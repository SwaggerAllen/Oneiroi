defmodule Oneiroi.Brain.Tools.SurfaceRecordWorker do
  @moduledoc """
  Writes the public surface record after the surface transaction commits.
  The job is inserted with the change. Its immutable path lets a retried
  delivery recover without a second repository entry. Private counters
  never enter the job arguments.
  """
  use Oneiroi.Worker, queue: :brain_surface

  alias Oneiroi.Actor
  alias Oneiroi.SimaQian

  def run(%{"resident_id" => id, "path" => path, "record" => record, "actor" => actor}) do
    case SimaQian.repo_write(
           {:resident, id},
           [{:put, path, Jason.encode_to_iodata!(record), :any}],
           "Record surface change",
           SimaQian.repo_author(Actor.from_map(actor))
         ) do
      {:ok, _} -> :ok
      {:error, _} = error -> error
    end
  end
end
