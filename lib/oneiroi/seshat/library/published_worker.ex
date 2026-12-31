defmodule Oneiroi.Seshat.Library.PublishedWorker do
  @moduledoc """
  PUBLISHED.md caught up with the library stream (seshat/library#7): a
  publish recorded whose line was not written is written here, from its
  event, and the job is retried until the file holds every publish the
  stream records. One waiting a resident.
  """
  use Oneiroi.Worker,
    queue: :seshat_index,
    unique: [period: 300, keys: [:resident_id], states: [:available, :scheduled]]

  def run(%{"resident_id" => id}), do: service().catch_up(id)

  # The service queues this worker, so it names it as an atom, never an
  # alias: `mix xref graph --format cycles` counts the runtime edge.
  defp service, do: Module.concat([Oneiroi, Seshat, Library, Published])
end
