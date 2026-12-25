defmodule Oneiroi.Sunna.Tick do
  @moduledoc """
  The minute tick over every resident (systems/sunna/tick.md).
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Work,
      Oneiroi.Sunna.Checkins,
      Oneiroi.Sunna.Wakes,
      Oneiroi.Sunna.Questions
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :tick

  alias Oneiroi.Sunna.Tick.Worker

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:scene_slot, "SUNNA_SCENE_SLOT",
       default: "22:30",
       usage:
         "the free-time slot the bedtime scene pass comes before (sunna#34), HH:MM in the resident's zone: at it, a housekeeping turn on the chat line groups the day of the Oneiroi chat into scenes, and free time follows its end; empty or a time no slot has, no pass. 22:30 is the slot the witness named, 2026-11-06"}
    ]
  end

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      {:sunna_tick, "* * * * *", Oneiroi.Sunna.Tick.Worker}
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.TickWorker`, the old name of `Worker` (one release)."
  defexport(run_worker(args), do: Worker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Worker.tick/1`."
  defexport(tick(resident_id), do: Worker.tick(resident_id))
end
