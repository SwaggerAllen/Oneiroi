defmodule Oneiroi.Sunna.Work do
  @moduledoc """
  The work line (systems/sunna/work.md): her live runs, sessions, the loop and its letters.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Ports,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Wake,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.Coder,
      Oneiroi.Sunna.FreeTime
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :work

  alias Oneiroi.Sunna.Work.Worker

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): the queue
  # and her coder ask the line to check.
  def provides, do: [work_check: __MODULE__]

  @doc "Asks her work line to check (sunna#33)."
  defexport(enqueue_check(resident_id), do: Worker.enqueue_check(resident_id))

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Work.Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:work_turns, "SUNNA_WORK_TURNS",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many turns one run of a work-queue item may take before its wrap (sunna#33), a turn carried on when it runs out of tool rounds; the work budget line is the real limit, this the guard against a run that never says it is done. Free time's number (sunna#26)"},
      {:session_turns, "SUNNA_SESSION_TURNS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "a delegated session's total turn ceiling when its fire names none (sunna#267): every turn of every run of its step counts, a closing turn included; at the ceiling the platform blocks the step, out of turns"},
      {:session_turns_max, "SUNNA_SESSION_TURNS_MAX",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "the most turns a delegated session's fire may name as its ceiling (sunna#267, brain#223): a fire naming more is refused, naming the bound"},
      {:work_job_orphaned_minutes, "SUNNA_WORK_JOB_ORPHANED_MINUTES",
       cast: :integer,
       default: "15",
       tag: :bound,
       usage:
         "how long a work-loop job may say it is executing before the check takes it for orphaned (sunna#100): a node that died without stopping (out of memory, killed) leaves its job executing, and the run would wait out SUNNA_WORK_RUN_STALE_MINUTES; one turn's job returns within BRAIN_TURN_TIMEOUT_MS (five minutes) and its bookkeeping, so this must stay above that with a margin"},
      {:work_run_stale_minutes, "SUNNA_WORK_RUN_STALE_MINUTES",
       cast: :integer,
       default: "180",
       tag: :bound,
       usage:
         "how long a work run may go with no end recorded before the check ends it as stalled (sunna#37): a run whose job died in a restart or a crash would otherwise hold the loop forever, saying it runs an item that is done; three hours is past any twenty-turn run measured so far"},
      {:work_runs_a_day, "SUNNA_WORK_RUNS_A_DAY",
       cast: :integer,
       default: "1000",
       tag: :bound,
       usage:
         "how many runs of work may start in one of the resident's days (sunna#33): each finished run fires the next with no one in between. Twenty (the witness, 2026-11-08, up from eight) until the review feedback made runs short and many; a thousand since (the witness, 2026-11-24: \"no global limit, or maybe like 1000\"), a backstop now that SUNNA_WORK_RUNS_AN_ACTIVITY guards the loop that never moves (sunna#101)"},
      {:work_runs_an_activity, "SUNNA_WORK_RUNS_AN_ACTIVITY",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many runs one house queue activity may take with nothing moving it (sunna#101; the witness, 2026-11-24: \"20 per work item to stop runaway loops\"): the count starts over whenever a run ends with the activity no longer hers to work, and the witness's give-back resets it; at the bound the line passes that activity by, saying so"},
      {:work_run_retries, "SUNNA_WORK_RUN_RETRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times the line tries an activity again after the platform failed its run before the run reached her (sunna#172; the witness, 2026-12-06: \"up to three retries before blocking\"): one failure more blocks the activity, the last failure named, for a person to reopen once it is fixed"},
      {:work_retry_seconds, "SUNNA_WORK_RETRY_SECONDS",
       cast: :integer,
       default: "900",
       tag: :bound,
       usage:
         "how long the work loop waits before its next check after a run that ended in an error (sunna#52): without it the same item starts again at once and fails the same way, and one broken run spends the day's runs (2026-11-11, twenty in eight minutes). Fifteen minutes"}
    ]
  end

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Work.Projector,
      Oneiroi.Sunna.Work.SessionEnds
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.WorkWorker`, the old name of `Worker` (one release)."
  defexport(run_worker(args), do: Oneiroi.Sunna.Work.Worker.run(args))

  @doc "Runs a job queued under `Oneiroi.Sunna.SessionWorker`, the old name of `SessionWorker` (one release)."
  defexport(run_session_worker(args), do: Oneiroi.Sunna.Work.SessionWorker.run(args))
end
