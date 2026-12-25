defmodule Oneiroi.Janus.ToolUseWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Screening.ToolUseWorker`, kept for one release so a job
  # queued under it still runs (PR #437);
  # remove it in the release after.
  use Oban.Worker, queue: :janus_nightly, max_attempts: 20

  @impl Oban.Worker
  defdelegate perform(job), to: Oneiroi.Janus.Screening.ToolUseWorker
end
