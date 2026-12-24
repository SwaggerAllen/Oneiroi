defmodule Oneiroi.Apsu.VacuumWorker do
  @moduledoc """
  The daily vacuum (apsu#86, `Oneiroi.Apsu.Upkeep`): `VACUUM (ANALYZE)`
  of the declared tables, one at a time, off the turn path. A table past
  its timeout is passed over and logged, never retried before the next
  day; a pass another holds does nothing.
  """
  use Oneiroi.Worker,
    queue: :apsu_upkeep,
    unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]],
    max_attempts: 1

  alias Oneiroi.Apsu.Upkeep

  def run(_args) do
    case Upkeep.vacuum(Upkeep.registry()) do
      :busy ->
        Logger.info(
          "apsu: another upkeep pass holds the lock; this vacuum does nothing (apsu#86)"
        )

        :ok

      {:ok, _outcomes} ->
        :ok
    end
  end
end
