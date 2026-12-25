defmodule Oneiroi.Janus.EncounterWorker do
  @moduledoc false
  # The old name of `Oneiroi.Janus.Rites.EncounterWorker`, kept for one release so a job
  # queued under it still runs (PR_NUMBER, janus's nested boundaries);
  # remove it in the release after.
  use Oban.Worker, queue: :janus_screening, max_attempts: 1

  @impl Oban.Worker
  defdelegate perform(job), to: Oneiroi.Janus.Rites.EncounterWorker
end
