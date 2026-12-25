defmodule Oneiroi.Sunna.Queue do
  @moduledoc """
  The house queue (systems/sunna/queue.md): the household and task aggregates, their service and reads, templates, restream and the moves lock.
  """
  use Boundary,
    deps: [
      Oneiroi.Gaia,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Ports,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Backlog
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :queue

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Queue.Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:work_parallel_runs, "SUNNA_WORK_PARALLEL_RUNS",
       cast: :integer,
       default: "1",
       tag: :bound,
       usage:
         "the platform's default for how many of her activities one resident's work line runs at once (sunna#162, #179): the ceiling on each resident's N while her household's M is unset, and the least a household's witness may set M to. 1 (the witness, house task 27, 27.12, 27.13): no house runs anything in parallel until its witness sets its M"},
      {:work_parallel_runs_house_max, "SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most a household's M may be, the runs live at once across all its residents (sunna#179): its witness sets M up to this, so the shared work money, which every turn in flight spends (sunna#166), stays a few turns from its edge; 4 is the builder's choice, not measured"}
    ]
  end

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Queue.Projector,
      Oneiroi.Sunna.Queue.Release
    ]

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      {:sunna_work, "@reboot", Oneiroi.Sunna.Queue.BatchMigration}
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.BatchMigration`, the old name of `BatchMigration` (one release)."
  defexport(run_batch_migration(args), do: Oneiroi.Sunna.Queue.BatchMigration.run(args))
end
