defmodule Oneiroi.Seshat.Household.ClassificationsMigrationWorker do
  @moduledoc """
  The houses' legacy `CLASSIFICATIONS.json` moved into their units'
  front matter (seshat/household#25), on the `seshat_household` queue:
  with `house`, that house's (`ClassificationsMigration.migrate/1`, safe
  to run again); with none, the sweep, which queues one for every house
  whose read model still holds the file. A house imported later is
  queued by the first sweep after its import.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Household.ClassificationsMigration
  alias Oneiroi.Seshat.Workspace

  def run(%{"house" => id}) when is_binary(id) do
    case ClassificationsMigration.migrate(id) do
      :ok -> :ok
      :absent -> :ok
      error -> error
    end
  end

  def run(args) when map_size(args) == 0 do
    for id <- Workspace.house_legacy_acts() do
      Jobs.enqueue(__MODULE__, %{"house" => id},
        unique: [
          period: :infinity,
          keys: [:house],
          states: [:available, :scheduled, :retryable]
        ]
      )
    end

    :ok
  end
end
