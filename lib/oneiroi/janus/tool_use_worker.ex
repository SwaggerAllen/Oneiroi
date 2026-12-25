defmodule Oneiroi.Janus.ToolUseWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Screening.ToolUseWorker`, kept for one release so a job
  # queued under it still runs (PR #437);
  # remove it in the release after.
  use Oban.Worker, queue: :janus_nightly, max_attempts: 20

  @impl Oban.Worker
  def perform(job), do: worker().perform(job)

  # Read at the call, so no compiler sees an edge into the subsystem.
  defp worker, do: :"Elixir.Oneiroi.Janus.Screening.ToolUseWorker"
end
