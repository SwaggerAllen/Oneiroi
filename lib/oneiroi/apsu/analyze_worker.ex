defmodule Oneiroi.Apsu.AnalyzeWorker do
  @moduledoc """
  The weekly `ANALYZE` of every table (apsu#86, `Oneiroi.Apsu.Upkeep`),
  so no table is left without the planner's statistics. A pass past its
  timeout keeps what it reached and is logged; one another holds does
  nothing.
  """
  use Oneiroi.Worker,
    queue: :apsu_upkeep,
    unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]],
    max_attempts: 1

  alias Oneiroi.Apsu.Upkeep

  def run(_args) do
    case Upkeep.analyze() do
      :busy ->
        Logger.info(
          "apsu: another upkeep pass holds the lock; this analyze does nothing (apsu#86)"
        )

        :ok

      {:ok, _outcome} ->
        :ok
    end
  end
end
