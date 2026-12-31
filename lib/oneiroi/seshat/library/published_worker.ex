defmodule Oneiroi.Seshat.Library.PublishedWorker do
  @moduledoc """
  `PUBLISHED.md`'s migration into its files' front matter
  (seshat/library#23), on the `seshat_index` queue: with `resident_id`,
  hers (`PublishedMigration.migrate/1`, safe to run again, and nothing on
  a repository with no PUBLISHED.md); with none, the sweep, which queues
  one for every resident whose repository still holds the file. A job
  queued under this name by the file's old catch-up (seshat/library#7)
  runs the migration instead, which is what it is for now.
  """
  use Oneiroi.Worker,
    queue: :seshat_index,
    unique: [period: 300, keys: [:resident_id], states: [:available, :scheduled]]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.SimaQian

  def run(%{"resident_id" => id}) when is_binary(id), do: service().migrate(id)

  def run(args) when map_size(args) == 0 do
    for r <- AgathosDaimon.residents(),
        SimaQian.repo_exists?({:resident, r.id}, "PUBLISHED.md") do
      Jobs.enqueue(__MODULE__, %{"resident_id" => r.id})
    end

    :ok
  end

  # The service writes through the library, so it names it as an atom,
  # never an alias: `mix xref graph --format cycles` counts the runtime edge.
  defp service, do: Module.concat([Oneiroi, Seshat, Library, PublishedMigration])
end
