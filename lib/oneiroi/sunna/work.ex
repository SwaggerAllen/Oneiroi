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
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :work

  alias Oneiroi.Sunna.Work.Brief
  alias Oneiroi.Sunna.Work.CheckinRun
  alias Oneiroi.Sunna.Work.Consent
  alias Oneiroi.Sunna.Work.Errors
  alias Oneiroi.Sunna.Work.Letters
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Sessions
  alias Oneiroi.Sunna.Work.SessionWorker
  alias Oneiroi.Sunna.Work.StepRuns
  alias Oneiroi.Sunna.Work.TaskTurns
  alias Oneiroi.Sunna.Work.TurnStart

  alias Oneiroi.Sunna.Work.Worker

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): the queue
  # and her coder ask the line to check.
  def provides, do: [work_check: __MODULE__, settlement: __MODULE__]

  @doc "Starts one step of a task with no backlog place by who holds it (sunna/work#9)."
  defexport(start_step(household_id, task, act), do: StepRuns.start_step(household_id, task, act))

  @doc "Brings a task with no backlog place up to date: nothing-to-do skips, then its ready steps started (sunna/work#9, sunna/queue#35)."
  defexport(advance_steps(household_id, task), do: StepRuns.advance(household_id, task))

  @doc "Her steps of a task that never ran because she could not be woken, in words, or nil (sunna/work#9)."
  defexport(never_ran(household_id, task), do: StepRuns.never_ran(household_id, task))

  @doc "Settles each activity of the task whose plugin declares a settlement (sunna/queue#37); `:ok` once all have."
  defexport(settle_task(household_id, task), do: StepRuns.settle(household_id, task))

  @doc "Records a plugin run's turn start under its fence (sunna/work#10)."
  defexport(step_run_start(id, run_id, turn, turn_ref),
    do: StepRuns.turn_started(id, run_id, turn, turn_ref)
  )

  @doc "Records a plugin run's turn end; what follows is queued (sunna/work#10)."
  defexport(step_run_end(id, run_id, turn, result),
    do: StepRuns.turn_ended(id, run_id, turn, result)
  )

  @doc "Starts a work run's turn as it begins (sunna/work#13): the holder, the step's lease, the start; `{:ok, lease_seconds}` or the refusal, named."
  defexport(work_turn_start(id, refs, turn_ref), do: TurnStart.start(id, refs, turn_ref))

  @doc "The session's own work for a refused start (sunna/work#13), whether or not a caller waits."
  defexport(work_turn_refused(id, refs, error), do: TurnStart.refused(id, refs, error))

  @doc "Releases a work turn's lease by its ref (sunna/work#13)."
  defexport(work_turn_release(resident_id, turn_ref),
    do: TurnStart.release(resident_id, turn_ref)
  )

  @doc "Renews a work turn's lease by its ref (sunna/work#13)."
  defexport(work_turn_renew(resident_id, turn_ref), do: TurnStart.renew(resident_id, turn_ref))

  @doc "Whether a queue write from a work run's turn goes through (sunna/work#13): `:ok`, or the refusal naming the run."
  defexport(work_turn_check(id, refs, turn_ref), do: TurnStart.check(id, refs, turn_ref))

  @doc "The live plugin run a conversation of hers holds, for the library's write rule (sunna/queue#39), or nil."
  defexport(step_run_for_session(resident_id, session_key),
    do: StepRuns.for_session(resident_id, session_key)
  )

  @doc "A plugin step's run by id on its holder's stream, or nil."
  defexport(step_run(id, run_id), do: StepRuns.run(id, run_id))

  @doc "The tick's pass over a holder's plugin runs and her household's tasks with no backlog place."
  defexport(tick_steps(id), do: StepRuns.tick(id))

  @doc "See `Consent.of/1`."
  defexport(consent(resident_id), do: Consent.of(resident_id))

  @doc "See `Consent.reads?/2`."
  defexport(consent_reads?(resident_id, opened_at), do: Consent.reads?(resident_id, opened_at))

  @doc "See `Consent.agree/3`."
  defexport(consent_agree(resident_id, citation, actor),
    do: Consent.agree(resident_id, citation, actor)
  )

  @doc "See `Consent.share/4`."
  defexport(consent_share(resident_id, key, note, actor),
    do: Consent.share(resident_id, key, note, actor)
  )

  @doc "See `Consent.writable/3`."
  defexport(consent_writable(account_id, resident_id, key),
    do: Consent.writable(account_id, resident_id, key)
  )

  @doc "See `Consent.open_for/5`."
  defexport(task_session_open(household_id, task, account_id, resident_id),
    do: Consent.open_for(household_id, task, account_id, resident_id, &TaskTurns.open_for/3)
  )

  @doc "See `Consent.task_sessions/3`."
  defexport(task_sessions(household_id, task, account_id),
    do: Consent.task_sessions(household_id, task, account_id)
  )

  @doc "Asks her work line to check (sunna#33)."
  defexport(enqueue_check(resident_id), do: Worker.enqueue_check(resident_id))

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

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
      {:work_turn_lease_seconds, "SUNNA_WORK_TURN_LEASE_SECONDS",
       cast: :integer,
       default: "90",
       tag: :bound,
       usage:
         "how long a running work turn's lease on its step lasts unrenewed (sunna/work#13): the session renews it every third of this, and kills its own turn with a sixth of it left when no renewal has got through; a run whose turn holds an unexpired lease is never cut, and no other turn of the step starts until it is released or runs out. Shorter recovers a crashed node's step sooner and kills more healthy turns in a database blip"},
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
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      # The release's one lock of the work sessions opened before her yes
      # (sunna/work#3), at boot; once each, so every boot after is a no-op.
      {:sunna_work, "@reboot", Oneiroi.Sunna.Work.LockWorker}
    ]

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Work.Projector,
      Oneiroi.Sunna.Work.SessionEnds,
      Oneiroi.Sunna.Work.SessionTurns
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.WorkWorker`, the old name of `Worker` (one release)."
  defexport(run_worker(args), do: Worker.run(args))

  @doc "Runs a job queued under `Oneiroi.Sunna.SessionWorker`, the old name of `SessionWorker` (one release)."
  defexport(run_session_worker(args), do: SessionWorker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `CheckinRun.describe/1`."
  defexport(checkin_run_describe(r), do: CheckinRun.describe(r))

  @doc "See `CheckinRun.refuse/1`."
  defexport(checkin_run_refuse(r), do: CheckinRun.refuse(r))

  @doc "See `Letters.held?/1`."
  defexport(letters_held?(letter), do: Letters.held?(letter))

  @doc "See `Letters.hold/2`."
  defexport(letters_hold(resident_id, number), do: Letters.hold(resident_id, number))

  @doc "See `Letters.turn_running?/1`."
  defexport(letters_turn_running?(resident_id), do: Letters.turn_running?(resident_id))

  @doc "See `Loop.due?/1`."
  defexport(due?(resident_id), do: Loop.due?(resident_id))

  @doc "See `Loop.household_parallel/1`."
  defexport(household_parallel(household_id), do: Loop.household_parallel(household_id))

  @doc "See `Loop.line/1`."
  defexport(line(resident_id), do: Loop.line(resident_id))

  @doc "See `Loop.open_session/3`."
  defexport(open_session(resident_id, space, task),
    do: Loop.open_session(resident_id, space, task)
  )

  @doc "See `Loop.places_of/1`."
  defexport(places_of(resident_id), do: Loop.places_of(resident_id))

  @doc "See `Loop.reset_runs_by/3`."
  defexport(reset_runs_by(resident_id, note, actor),
    do: Loop.reset_runs_by(resident_id, note, actor)
  )

  @doc "See `Loop.resume_by/3`."
  defexport(resume_by(resident_id, note, actor), do: Loop.resume_by(resident_id, note, actor))

  @doc "See `Loop.resume_stopped/3`."
  defexport(resume_stopped(members, note, actor), do: Loop.resume_stopped(members, note, actor))

  @doc "See `Loop.runs/1`."
  defexport(runs(resident_id), do: Loop.runs(resident_id))

  @doc "See `Loop.runs_back_check/4`."
  defexport(runs_back_check(household_id, task, act, actor),
    do: Loop.runs_back_check(household_id, task, act, actor)
  )

  @doc "See `Loop.runs_back/5`."
  defexport(runs_back(household_id, task, act, note, actor),
    do: Loop.runs_back(household_id, task, act, note, actor)
  )

  @doc "See `Loop.schedule_changed/1`."
  defexport(schedule_changed(resident_id), do: Loop.schedule_changed(resident_id))

  @doc "See `Loop.set_caps_by/5`."
  defexport(set_caps_by(resident_id, code, docs, note, actor),
    do: Loop.set_caps_by(resident_id, code, docs, note, actor)
  )

  @doc "See `Loop.set_household_runs/4`."
  defexport(set_household_runs(household_id, runs, note, actor),
    do: Loop.set_household_runs(household_id, runs, note, actor)
  )

  @doc "See `Loop.set_parallel_by/4`."
  defexport(set_parallel_by(resident_id, runs, note, actor),
    do: Loop.set_parallel_by(resident_id, runs, note, actor)
  )

  @doc "See `Loop.skip_care_by/3`."
  defexport(skip_care_by(resident_id, note, actor),
    do: Loop.skip_care_by(resident_id, note, actor)
  )

  @doc "See `Loop.start_for_task/3`."
  defexport(start_for_task(resident_id, h, task), do: Loop.start_for_task(resident_id, h, task))

  @doc "See `Loop.stop_paused/3`."
  defexport(stop_paused(resident_id, key, by), do: Loop.stop_paused(resident_id, key, by))

  @doc "See `Loop.stopped/1`."
  defexport(stopped(resident_id), do: Loop.stopped(resident_id))

  @doc "See `Loop.task_card/2`."
  defexport(task_card(resident_id, task), do: Loop.task_card(resident_id, task))

  @doc "See `Loop.task_run/3`."
  defexport(task_run(resident_id, h, task), do: Loop.task_run(resident_id, h, task))

  @doc "See `Loop.task_session/3`."
  defexport(task_session(resident_id, row, card), do: Loop.task_session(resident_id, row, card))

  @doc "See `Sessions.counts/1`."
  defexport(sessions_counts(s), do: Sessions.counts(s))

  @doc "See `Sessions.fire/3`."
  defexport(sessions_fire(resident_id, session_key, attrs),
    do: Sessions.fire(resident_id, session_key, attrs)
  )

  @doc "See `Sessions.of_key/2`."
  defexport(sessions_of_key(resident_id, key), do: Sessions.of_key(resident_id, key))

  @doc "See `Sessions.on?/1`."
  defexport(sessions_on?(resident_id), do: Sessions.on?(resident_id))

  @doc "See `Sessions.record_call/5`."
  defexport(sessions_record_call(h, task, act, key, entry),
    do: Sessions.record_call(h, task, act, key, entry)
  )

  @doc "See `Sessions.switched_off_words/0`."
  defexport(sessions_switched_off_words(), do: Sessions.switched_off_words())

  @doc "See `Sessions.turns/1`."
  defexport(sessions_turns(n), do: Sessions.turns(n))

  @doc "See `TaskTurns.enqueue/1`."
  defexport(task_turn(attrs), do: TaskTurns.enqueue(attrs))

  @doc "See `TaskTurns.round_turn_state/4`."
  defexport(task_round_turn_state(household_id, task, resident_id, round),
    do: TaskTurns.round_turn_state(household_id, task, resident_id, round)
  )

  @doc "See `TaskTurns.posted_since?/4`."
  defexport(task_posted_since?(household_id, thread, resident_id, since),
    do: TaskTurns.posted_since?(household_id, thread, resident_id, since)
  )

  @doc "See `TaskTurns.open_for/3`."
  defexport(open_task_session_for(household_id, task, resident_id),
    do: TaskTurns.open_for(household_id, task, resident_id)
  )

  @doc "See `TaskTurns.queue_session/3`."
  defexport(task_queue_session(household_id, task, resident_id),
    do: TaskTurns.queue_session(household_id, task, resident_id)
  )

  @doc "See `TaskTurns.queue_turn/6`."
  defexport(task_queue_turn(household_id, task, resident_id, key, note, recall),
    do: TaskTurns.queue_turn(household_id, task, resident_id, key, note, recall)
  )

  @doc "See `TaskTurns.direct_notice/2`."
  defexport(task_direct_notice(resident_id, key), do: TaskTurns.direct_notice(resident_id, key))

  @doc "See `Brief.for_resident/4`."
  defexport(task_brief(household_id, task, resident_id, since),
    do: Brief.for_resident(household_id, task, resident_id, since)
  )

  @doc "See `Worker.enqueue_check/2`."
  defexport(enqueue_check(resident_id, seconds), do: Worker.enqueue_check(resident_id, seconds))
end
