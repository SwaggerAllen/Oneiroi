defmodule Mix.Tasks.Oneiroi.Triage.Preview do
  @shortdoc "Prints what the release's sort into triage would do, task by task (sunna/queue#14)"
  @moduledoc """
  `mix oneiroi.triage.preview`

  Reads every house queue and prints, for each live task triage covers
  and the sort has not yet seen, whether it stays in the backlog
  (accepted, with why) or goes to triage, unattached. It writes nothing.
  A schedule's task, a delegated session's task and a succession
  workspace's queue are never listed.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Sunna

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")

    for {h, plan} <- Oneiroi.Sunna.queue_triage_sort_preview(), plan != [] do
      Mix.shell().info("household #{h}")
      Enum.each(plan, &Mix.shell().info(line(&1)))
    end
  end

  defp line(p) do
    labels = if p.labels in [nil, []], do: "no label", else: Enum.join(p.labels, ", ")
    batch = if p.batch, do: "batch #{p.batch}", else: "no batch"
    "  ##{p.task} #{p.title}: #{to_triage(p.into)} (#{p.why}; #{batch}; #{labels})"
  end

  defp to_triage("triage"), do: "goes to triage"
  defp to_triage(_accepted), do: "stays, accepted"
end
