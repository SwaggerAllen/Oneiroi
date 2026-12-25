defmodule Oneiroi.Janus.DiscardWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Cutover.DiscardWorker`, kept for one release so a job
  # queued under it still runs (PR #437);
  # remove it in the release after.
  use Oban.Worker, queue: :janus_fork, max_attempts: 3

  @impl Oban.Worker
  def perform(job), do: worker().perform(job)

  # Read at the call, so no compiler sees an edge into the subsystem.
  defp worker, do: :"Elixir.Oneiroi.Janus.Cutover.DiscardWorker"
end
