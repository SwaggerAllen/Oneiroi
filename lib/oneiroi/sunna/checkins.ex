defmodule Oneiroi.Sunna.Checkins do
  @moduledoc """
  Check-ins (systems/sunna/checkins.md): claims, the house and resident schedules' firings, steps, history and the memory backfill.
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
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Wake,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Work
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :checkins

  alias Oneiroi.Sunna.Checkins.Backfill
  alias Oneiroi.Sunna.Checkins.BackfillWorker
  alias Oneiroi.Sunna.Checkins.Calendar
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.Errors
  alias Oneiroi.Sunna.Checkins.Firings
  alias Oneiroi.Sunna.Checkins.History
  alias Oneiroi.Sunna.Checkins.Missed
  alias Oneiroi.Sunna.Checkins.Setting

  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Queue

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): a check-in
  # task's steps, retried or run by hand from the queue and run on the
  # work line's worker.
  def provides, do: [scheduled_steps: __MODULE__]

  @doc "Retries a scheduled task's step."
  defexport(retry_step(h, n, act, note, actor), do: Steps.retry(h, n, act, note, actor))

  @doc "A scheduled task's step skipped, blocked or dropped by hand."
  defexport(manual_step(h, command), do: Steps.manual(h, command))

  @doc "What a retry of a check-in task's step checks, nothing written (sunna/queue#22)."
  defexport(retry_check(h, n, act, note, actor), do: Steps.retry_check(h, n, act, note, actor))

  @doc "What a check-in task's step run by hand checks, nothing written (sunna/queue#22)."
  defexport(manual_check(h, command), do: Steps.manual_check(h, command))

  @doc "Runs a scheduled step's job."
  defexport(perform_step(args), do: Steps.perform(args))

  @doc "See `Steps.runs?/1`."
  defexport(runs_step?(act), do: Steps.runs?(act))

  @doc "Starts a task's steps whose runs are this subsystem's (`Steps.advance/1`)."
  defexport(advance_task(h, n),
    do: Queue.locked(h, fn -> Steps.advance(Queue.task(h, n)) end)
  )

  @doc "See `Steps.start_one/2`: one step her line chose; the caller holds the lock."
  defexport(start_line_step(page, act), do: Steps.start_one(page, act))

  @doc "See `Setting.resident/6`."
  defexport(set_resident_schedule(id, key, label, time, actor, opts),
    do: Setting.resident(id, key, label, time, actor, opts)
  )

  @doc "See `Setting.house/6`."
  defexport(set_house_schedule(h, key, label, time, actor, opts),
    do: Setting.house(h, key, label, time, actor, opts)
  )

  @doc "See `Steps.local/1`."
  defexport(local(timing), span: false, do: Steps.local(timing))

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:digest_wait_minutes, "SUNNA_DIGEST_WAIT_MINUTES",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long a check-in carrying the digest part waits on the digest it asked before firing without it (sunna#61); the reader answers within minutes when it runs, so this is the bound for a reader that does not; a guess"},
      {:late_minutes, "SUNNA_LATE_MINUTES",
       cast: :integer,
       default: "15",
       tag: :bound,
       usage:
         "how late a check-in or free time may fire before it is missed (spec §6.7's 15-minute window); a bound carried from David"},
      {:backfill_scene_turns, "SUNNA_BACKFILL_SCENE_TURNS",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many turns the backfill's scenes pass may take for one day (sunna#59): an imported day runs to near a million characters, so more than a night's; a guess"},
      {:backfill_domain_turns, "SUNNA_BACKFILL_DOMAIN_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the backfill's domains pass may take for one day (sunna#59), a turn carried on when it runs out of tool rounds; a guess"},
      {:days_span, "SUNNA_DAYS_SPAN",
       cast: :integer,
       default: "62",
       tag: :bound,
       usage:
         "the most days one calendar range (`GET /v1/residents/:id/days`, sunna#48) may span, both ends included: two months, so a month view with its spill-over weeks is one read; each future day's schedule is computed on the read, so the bound is the read's cost; a bound, not measured"}
    ]
  end

  @doc "Runs a job queued under `Oneiroi.Sunna.BackfillWorker`, the old name of `BackfillWorker` (one release)."
  defexport(run_backfill_worker(args), do: BackfillWorker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Backfill.start/5`."
  defexport(backfill_start(resident_id, from, to, lists, actor),
    do: Backfill.start(resident_id, from, to, lists, actor)
  )

  @doc "See `Backfill.status/1`."
  defexport(backfill_status(resident_id), do: Backfill.status(resident_id))

  @doc "See `Backfill.stop/1`."
  defexport(backfill_stop(resident_id), do: Backfill.stop(resident_id))

  @doc "See `Calendar.range/3`."
  defexport(calendar_range(resident_id, from, to), do: Calendar.range(resident_id, from, to))

  @doc "See `Calendar.schedules/2`."
  defexport(calendar_schedules(resident_id, days), do: Calendar.schedules(resident_id, days))

  @doc "See `Claims.house_tick/3`."
  defexport(house_tick(h, local, checkins), do: Claims.house_tick(h, local, checkins))

  @doc "See `Missed.list/1`."
  defexport(missed(resident_id), do: Missed.list(resident_id))

  @doc "See `Claims.resident_tick/1`."
  defexport(resident_tick(id), do: Claims.resident_tick(id))

  @doc "See `Firings.checkin_fired_before/2`."
  defexport(checkin_fired_before(resident_id, at),
    do: Firings.checkin_fired_before(resident_id, at)
  )

  @doc "See `Firings.checkin_step/7`."
  defexport(checkin_step(resident_id, checkin, day, local, quiet, outcome, actor),
    do: Firings.checkin_step(resident_id, checkin, day, local, quiet, outcome, actor)
  )

  @doc "See `Firings.miss_step/6`."
  defexport(miss_step(resident_id, checkin, day, local, outcome, actor),
    do: Firings.miss_step(resident_id, checkin, day, local, outcome, actor)
  )

  @doc "See `Firings.retry_checkin/3`."
  defexport(retry_checkin(id, key, actor), do: Firings.retry_checkin(id, key, actor))

  @doc "See `Firings.retry_free_time/2`."
  defexport(retry_free_time(resident_id, actor), do: Firings.retry_free_time(resident_id, actor))

  @doc "See `Firings.retry_round/2`."
  defexport(retry_round(resident_id, actor), do: Firings.retry_round(resident_id, actor))

  @doc "See `Firings.run_round/4`."
  defexport(run_round(resident_id, day, slot, actor),
    do: Firings.run_round(resident_id, day, slot, actor)
  )

  @doc "See `Firings.wake_main_now/3`."
  defexport(wake_main_now(resident_id, note, actor),
    do: Firings.wake_main_now(resident_id, note, actor)
  )

  @doc "See `Firings.wake_main_now/4`."
  defexport(wake_main_now(resident_id, note, actor, opts),
    do: Firings.wake_main_now(resident_id, note, actor, opts)
  )

  @doc "See `History.action/2`."
  defexport(history_action(id, turn), do: History.action(id, turn))

  @doc "See `History.list/2`."
  defexport(history_list(kind, id), do: History.list(kind, id))

  @doc "See `Steps.ended/4`."
  defexport(step_ended(id, run_id, turn, result), do: Steps.ended(id, run_id, turn, result))

  @doc "See `Steps.perform/1`."
  defexport(step_perform(args), do: Steps.perform(args))

  @doc "See `Steps.start/3`."
  defexport(step_start(id, run_id, turn), do: Steps.start(id, run_id, turn))
end
