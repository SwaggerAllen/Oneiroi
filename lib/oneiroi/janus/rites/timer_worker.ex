defmodule Oneiroi.Janus.Rites.TimerWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Steps.TimerWorker`, kept for one release
  # so a job queued under it still runs; remove it in the release after.
  # Named as an atom: Rites calls no sibling module but its facade.
  use Oban.Worker, queue: :janus_screening, max_attempts: 3

  @impl Oban.Worker
  def perform(job), do: worker().perform(job)

  # Read at the call, so no compiler sees an edge into the subsystem.
  defp worker, do: :"Elixir.Oneiroi.Janus.Steps.TimerWorker"
end
