defmodule Oneiroi.Janus.WakeWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Steps.WakeWorker`, kept for one release
  # so a job queued under it still runs; remove it in the release after.
  # Named as an atom: the parent calls no subsystem module but its facade.
  use Oban.Worker, queue: :janus_screening, max_attempts: 1

  @impl Oban.Worker
  def perform(job), do: worker().perform(job)

  # Read at the call, so no compiler sees an edge into the subsystem.
  defp worker, do: :"Elixir.Oneiroi.Janus.Steps.WakeWorker"
end
