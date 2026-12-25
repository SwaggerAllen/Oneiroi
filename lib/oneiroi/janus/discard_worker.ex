defmodule Oneiroi.Janus.DiscardWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Cutover.DiscardWorker`, kept for one release so a job
  # queued under it still runs (PR_NUMBER, janus's nested boundaries);
  # remove it in the release after.
  use Oban.Worker, queue: :janus_fork, max_attempts: 3

  @impl Oban.Worker
  defdelegate perform(job), to: Oneiroi.Janus.Cutover.DiscardWorker
end
