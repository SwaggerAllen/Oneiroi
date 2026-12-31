defmodule Oneiroi.Sunna.Events do
  @moduledoc """
  The schedule stream's events, version 1 (spec §3.1, §6.7):
  `schedule-<resident_id>`, one per resident. Times of day are `HH:MM`
  strings in the resident's own zone, days are ISO dates in that zone,
  and a firing is an event before the wake, so a check-in fires once a
  day whatever restarts.
  """
  # oneiroi:allow unwrapped_export event structs the subsystems match and build; CoderAlias and Errors stay inside
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error
    ],
    exports: {:all, except: [CoderAlias, Errors]}

  use Oneiroi.Subsystem, system: :sunna, slug: :events

  alias Oneiroi.Sunna.Events.CoderAlias
  alias Oneiroi.Sunna.Events.Errors

  defmodule CheckinSet do
    # Carries the day it was set on, as a change does: one set after its
    # time today is not missed today, it waits for tomorrow. Version 2
    # adds what the note carries (sunna#28): `parts`, the catalog's keys
    # checked, and `prompt`, the witness's own words; a version 1 event
    # reads as the note it always was, the dates and no words. Version 3
    # makes it a schedule (sunna/checkins#3): `template`, `project`,
    # `roles` (the holder of each role the template leaves open) and
    # `holds` (sunna/checkins#6); nil on an older event, filled once by
    # the conversion (`CheckinsConverted`, sunna/checkins#9). Version 4
    # adds `settings`, the values the schedule gives its template's steps
    # (sunna/queue#36): template position (`"1.1"`, or `"2.1/<assignee>"`
    # for one resident's step) to name to value; nil on an older event, a
    # schedule giving none. No `added:`: the upcast below fills `parts`,
    # so it is written by hand (the option generates the identity upcaster,
    # which this one would override).
    use Oneiroi.Event,
      version: 4,
      fields: [
        :id,
        :key,
        :label,
        :time,
        :day,
        :parts,
        :prompt,
        :template,
        :project,
        :roles,
        :holds,
        :settings
      ]
  end

  defimpl Commanded.Event.Upcaster, for: CheckinSet do
    def upcast(%{parts: nil} = event, _metadata), do: %{event | parts: ["dates"]}
    def upcast(event, _metadata), do: event
  end

  defmodule CheckinChanged do
    # Carries the day it was changed on, so one changed after its time
    # today waits for tomorrow (spec §6.7). Versions 2 to 4 as CheckinSet's;
    # no `added:`, since the upcast fills `parts` and is written by hand.
    use Oneiroi.Event,
      version: 4,
      fields: [
        :id,
        :key,
        :label,
        :time,
        :day,
        :parts,
        :prompt,
        :template,
        :project,
        :roles,
        :holds,
        :settings
      ]
  end

  defimpl Commanded.Event.Upcaster, for: CheckinChanged do
    def upcast(%{parts: nil} = event, _metadata), do: %{event | parts: ["dates"]}
    def upcast(event, _metadata), do: event
  end

  defmodule CheckinDeleted do
    use Oneiroi.Event, version: 1, fields: [:id, :key]
  end

  defmodule CheckinsCutOver do
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule CheckinsConverted do
    # Each check-in recorded before it named a template, made a schedule
    # once (sunna/checkins#9): `schedules`, one map per key converted,
    # its `template`, `project`, `roles` and `holds`. Recorded once per
    # resident's schedule stream; key, label, time, words, parts and the
    # day's guard are untouched.
    use Oneiroi.Event, version: 1, fields: [:id, :schedules]
  end

  defmodule CheckinRunChanged do
    # Version 2 adds `data` (sunna/checkins#8): what an `opened` run
    # records before its delivery, string keys only (the thread's day),
    # which a retry's claim carries from the run it follows.
    use Oneiroi.Event,
      version: 2,
      added: [:data],
      fields: [:id, :household, :task, :act, :run_id, :action, :turn, :reason, :number, :data]
  end

  # A step's run on the holder's work stream (sunna/work#9, #10): its
  # claim, setup, opening, rendering, each turn's start and end, and its
  # close. `data` carries what the action records, string keys only, so
  # a fold reads it the same before and after the store: the setup's
  # commit, the opening's record, the prompt's hash and pins, the pin and
  # files a close takes (sunna/queue#38, #40).
  defmodule StepRunChanged do
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :household,
        :task,
        :act,
        :run_id,
        :action,
        :turn,
        :turn_ref,
        :cause,
        :reason,
        :plugin,
        :bound,
        :folder,
        :session_key,
        :data,
        :number
      ]
  end

  defmodule CheckinFired do
    # Recorded before the wake: the firing row the spec asks for.
    use Oneiroi.Event, version: 2, added: [:snapshot], fields: [:id, :key, :day, :snapshot]
  end

  defmodule CheckinMissed do
    # Later than the late window, so it did not fire: said, never silent.
    use Oneiroi.Event, version: 2, added: [:snapshot], fields: [:id, :key, :day, :snapshot]
  end

  defmodule WakeDeferred do
    # A wake inside quiet hours waits for their end (spec §6.7).
    use Oneiroi.Event,
      version: 2,
      added: [:reason],
      fields: [:id, :key, :day, :until, :reason],
      instants: [:until]
  end

  defmodule DayOpened do
    # The journal's day row (spec §6.5), created at the day's first
    # check-in so a day never written is a row rather than an absent file.
    use Oneiroi.Event, version: 1, fields: [:id, :day]
  end

  defmodule FreeTimeScheduled do
    # Version 2 adds `times` (sunna#22): free time is a list of slots, a
    # day's HH:MMs in order. A version 1 event carried one `time`, which
    # the upcaster reads as a list of one; `time` stays a field so the
    # stored payload still decodes.
    use Oneiroi.Event,
      version: 3,
      fields: [:id, :time, :times, :surface_additions],
      added: [:surface_additions]
  end

  defimpl Commanded.Event.Upcaster, for: FreeTimeScheduled do
    def upcast(%{times: nil, time: time} = event, _metadata) when is_binary(time),
      do: %{event | times: [time]}

    def upcast(event, _metadata), do: event
  end

  defmodule FreeTimeRan do
    # Version 2 adds `slot` (sunna#22), the HH:MM of the slot that ran;
    # nil on a version 1 event, from when a day had one free time.
    use Oneiroi.Event, version: 2, fields: [:id, :day, :session_key, :slot], added: [:slot]
  end

  defmodule FreeTimeRested do
    # A slot that did not run because the free-time line had too little
    # left for a meaningful run (sunna#34's floor): a state, not a failure,
    # with the reason in words.
    use Oneiroi.Event, version: 1, fields: [:id, :day, :slot, :reason]
  end

  defmodule FreeTimeFailed do
    # Version 2 adds `slot`, as FreeTimeRan's.
    use Oneiroi.Event, version: 2, fields: [:id, :day, :reason, :slot], added: [:slot]
  end

  defmodule FreeTimeMissed do
    # A slot owed whose window closed with nothing recorded (sunna/free_time#3):
    # `due` the instant it was due, `reason` never_began, cut_off or
    # after_passes; the event's own `at` is when the loss was noticed. A
    # fact once written: a later run, rest or failure replaces its row.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :day, :slot, :due, :reason],
      instants: [:due]
  end

  defmodule RoundStarted do
    # A thinking round (sunna#29): an unannounced wake at a random time
    # in the resident's waking hours, recorded before it runs. Its slot is
    # the HH:MM it was drawn at; what it did is in its own conversation.
    use Oneiroi.Event, version: 1, fields: [:id, :day, :slot]
  end

  defmodule RoundRan do
    # A claimed round ran (sunna#39), in the conversation named; what left
    # it is read from that conversation's tool calls.
    use Oneiroi.Event, version: 1, fields: [:id, :day, :slot, :session_key]
  end

  defmodule RoundFailed do
    # A claimed round did not run (sunna#39): the failure's kind, never
    # its payload; the conversation, when one was opened.
    use Oneiroi.Event, version: 1, fields: [:id, :day, :slot, :session_key, :reason]
  end

  defmodule QuietHoursSet do
    # Both nil clears them.
    use Oneiroi.Event, version: 1, fields: [:id, :from, :to]
  end

  defmodule WorkInQuietHoursSet do
    # Work in quiet hours (sunna#173): her witness's setting, `on` (her
    # line runs through her quiet hours, sunna#77) or `held` (it is held
    # inside them). A setting recorded with its actor; no note.
    use Oneiroi.Event, version: 1, fields: [:id, :setting]
  end

  defmodule DateSet do
    # An important date is a row, never prose (spec §6.7, F56): the number
    # is the resident's sequence, so `lily:date/3` is citeable.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :title, :on, :kind],
      instants: [:on]
  end

  defmodule DateChanged do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :title, :on, :kind],
      instants: [:on]
  end

  defmodule HourMarked do
    # The pulse (spec §6.7, P20 as amended): the local hour marked on
    # the schedule's stream before any wake, once, so absence is
    # auditable and the resident is not disturbed.
    use Oneiroi.Event, version: 1, fields: [:id, :hour]
  end

  # A wake's manifest (sunna#71; Lily's design/wake-mail-visibility.md
  # §2 Gap 1): what it carried, never what the turn said. `channel` is
  # turn, mention, checkin, letter, free_time, digest, night_pass, work or question; `causes` the
  # envelopes it carried, each a map with a `kind` (post, reply, turn,
  # letter, run, mention) and its ids; `delivered` false for a mention
  # banked unwoken (muted).
  defmodule WakeManifested do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :wake_id, :channel, :causes, :household_id, :delivered]
  end

  # The wake's note went into her turn (sunna#71, Gap 4): its read mark.
  defmodule WakeRead do
    use Oneiroi.Event, version: 1, fields: [:id, :wake_id]
  end

  # The wake's turn failed after its read mark, or never ran past it
  # (sunna/wake#3): `kind` the error's kind, `reason` its meaning,
  # never what the turn said.
  defmodule WakeFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :wake_id, :kind, :reason]
  end

  defmodule LettersWakeFailed do
    # A letter wake whose turn crashed or never ran (sunna/wakes#4):
    # `numbers` the letters it carried, each counted a failure;
    # `retried` those no longer counted woken, due again `delay`
    # seconds after `at`; the rest have had their last try and stay
    # woken. A successful wake has none, so its letters wake once.
    use Oneiroi.Event, version: 1, fields: [:id, :wake_id, :numbers, :retried, :delay]
  end

  defmodule LettersWoke do
    # A letter's wake (sunna#24): the Oneiroi chat woken for these
    # letters, each once, before the wake runs. Version 2 adds `batch`
    # (sunna#168): the highest number of the work runs' held letters it
    # carries, the batch's name and its key, so a batch is woken once;
    # nil when it carries none, and on version 1.
    use Oneiroi.Event, version: 2, fields: [:id, :numbers, :batch], added: [:batch]
  end

  defmodule DateRemoved do
    use Oneiroi.Event, version: 1, fields: [:id, :number]
  end

  defmodule RoundsSet do
    # The resident's rounds (sunna#30): every_hours (0 off) and the waking
    # window, each nil for the platform's default.
    use Oneiroi.Event, version: 1, fields: [:id, :every_hours, :waking]
  end

  defmodule FreeTimeOnceAdded do
    # A one-off free-time slot (sunna#45): runs once, at `time` on `day`
    # in her zone, beside the standing slots; the free-time line is its
    # only limit.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :day, :time, :surface_additions],
      added: [:surface_additions]
  end

  defmodule FreeTimePlanned do
    # Her plan for the next free-time slot (sunna#31), in her words.
    use Oneiroi.Event, version: 1, fields: [:id, :text]
  end

  defmodule PlanningTurnRan do
    # The planning turn that closed a free-time slot (sunna#32), billed on
    # its own line: its conversation and what it cost, in nano-dollars.
    use Oneiroi.Event, version: 1, fields: [:id, :session_key, :cost_nanos]
  end

  # The work queue (sunna#33), on `work-<resident_id>`: long items in
  # priority order, either party's, run one at a time on completion.

  defmodule WorkAdded do
    # An item, numbered from 1, appended to the end of the order.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :what, :done_when]
  end

  defmodule WorkMoved do
    # A status set by hand (open, blocked, done, dropped; held is
    # `WorkHeld`, sunna#54), with its note;
    # `blocked_on` names what holds a blocked item.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :number, :status, :blocked_on]
  end

  defmodule WorkHeld do
    # An item held for the witness (sunna#54): its next move is his, and
    # `ask` says in plain words what she, or he, needs from him; with the
    # note of the move or the wrap that held it. The status is `held`
    # until a move or a start takes it out (sunna#55).
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number, :ask]
  end

  defmodule WorkOrdered do
    # The whole order after the change, numbers first to last.
    use Oneiroi.Event, version: 1, fields: [:id, :order]
  end

  defmodule WorkWrapped do
    # The wrap a run closes with: what shipped, what slipped and why, and
    # where the item stands after it.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :shipped, :slipped, :why, :status, :blocked_on]
  end

  defmodule ActivityRunStarted do
    # A house queue activity's run claimed on her work line (sunna#86).
    # Version 2 adds `run_id` (sunna#163): the run's identity, which is its
    # conversation's key; a version 1 event reads its key as its run id
    # (sunna#169), so an old stream replays as the one run it was.
    # `household` is the queue's key: her household's, or a succession
    # workspace's (sunna#135), so a task is that key and its number.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :run_id, :household, :task, :act, :session_key, :day]
  end

  defimpl Commanded.Event.Upcaster, for: ActivityRunStarted do
    def upcast(%{run_id: nil} = event, _metadata), do: %{event | run_id: event.session_key}
    def upcast(event, _metadata), do: event
  end

  defmodule ActivityRunEnded do
    # The activity's run over; `stopped` when a stop ended it (brain#61).
    # Version 2 adds `cut` (sunna#100): the check ended a run left behind
    # (its job died in a restart or a crash, or it outlived the stale
    # bound), so the next run of the activity is told; and `moved`
    # (sunna#101): the activity was no longer hers to work when the run
    # ended, so its runs count from zero again. A version 1 event reads as
    # a run that ended on its own, the activity not known to have moved.
    # Version 3 adds `stopped_by` (sunna#109): who stopped a stopped run,
    # `witness` or `safe_word`, nil before it was kept. Version 4 adds
    # `run_id` (sunna#163): the run it ends. Before it, one run was live at
    # a time, so an end with none ends the live run of its activity
    # (sunna#169). Version 5 adds `touched` and `failure` (sunna#172):
    # whether a turn of hers began in the run's conversation, a run that
    # never reached her giving its run back; and the platform's failure
    # that ended it, in words. Before version 5 every run counted, so an
    # older one reads as touched. Version 6 adds `session_key`,
    # `household` and `task` (sunna#183): the ended run's conversation
    # key, queue and task as its claim recorded them, carried from the
    # run's start, so the late answers at that key are found by it and
    # never by a title or a name. Nil before version 6, which nothing
    # looks for late answers by: the run-end trigger starts at the log's
    # end.
    use Oneiroi.Event,
      version: 6,
      fields: [
        :id,
        :run_id,
        :act,
        :stopped,
        :cut,
        :moved,
        :stopped_by,
        :touched,
        :failure,
        :session_key,
        :household,
        :task
      ]
  end

  defimpl Commanded.Event.Upcaster, for: ActivityRunEnded do
    def upcast(event, _metadata),
      do: %{
        event
        | cut: event.cut == true,
          moved: event.moved == true,
          touched: event.touched != false
      }
  end

  defmodule ActivityRunTurned do
    # A turn of a live run begun (sunna#163, brain#119): its number, or
    # `wrap` for its closing turn, so the line shows where each run is.
    # Version 2 adds `turn_ref` (sunna/work#13): the turn's own ref, recorded
    # by the start the session sends as the turn begins; nil before, when
    # the loop recorded the turn as it handed the wake over.
    use Oneiroi.Event, version: 2, fields: [:id, :run_id, :turn, :turn_ref], added: [:turn_ref]
  end

  defmodule ActivityRunTurnEnded do
    # A turn of a live run ended, and why (sunna#210): `rounds_spent`,
    # `outlasted` (the wake gave up waiting while the turn ran on) or
    # `other`, the turn's own result whatever step comes next. Never for a
    # stopped run's turn; it names no person.
    use Oneiroi.Event, version: 1, fields: [:id, :run_id, :turn, :cause]
  end

  defmodule ActivityRunPaused do
    # A live run paused by a stop on another of her runs (sunna#165): its
    # claim, conversation and place kept, its next turn not queued.
    use Oneiroi.Event, version: 1, fields: [:id, :run_id]
  end

  defmodule ActivityRunHeld do
    # The step a paused run waits to take (sunna#165): the turn its job
    # found paused, the next a turn in flight at the stop would have
    # queued, or `wrap`. Recorded only while the run is paused, and kept
    # on the run until the resume takes it up and spends it.
    use Oneiroi.Event, version: 1, fields: [:id, :run_id, :turn]
  end

  defmodule ActivityRunResumed do
    # A paused run taken up by her line's resume (sunna#165): the same run,
    # counting nothing again (sunna#163); its stale clock starts again, and
    # a hold open at the pause goes on from the resume's instant (sunna#186).
    # Version 2 adds `held_turn`, the held step the resume carries and
    # spends (a turn, `wrap`, or nil when nothing was held): the resume
    # queues exactly that, never what the run shows. A version 1 event
    # carried none, every resume before it having taken its hold up at
    # once, so the upcaster reads it as nil.
    use Oneiroi.Event, version: 2, fields: [:id, :run_id, :held_turn]
  end

  defimpl Commanded.Event.Upcaster, for: ActivityRunResumed do
    # A version 1 event decodes with `held_turn` nil, which is its reading.
    def upcast(event, _metadata), do: event
  end

  defmodule WorkSessionOpened do
    # Her one work session for a task of her household's queue (sunna#188),
    # opened at her first step on it: `session_key` is the conversation
    # every run of hers on the task runs in; `space` the queue's key and
    # `task` its number; `act` the step that opened it.
    use Oneiroi.Event, version: 1, fields: [:id, :session_key, :space, :task, :act]
  end

  defmodule WorkSessionTurnEnded do
    # A turn in her task session ended (sunna/work#4), whatever it was: a
    # step run's, a round's, a mention's or her witness's message's.
    # `pins` is the task's artifact pins as they stood then (citation =>
    # pin), what the next turn's summary compares against.
    use Oneiroi.Event, version: 1, fields: [:id, :session_key, :space, :task, :pins]
  end

  defmodule WorkSessionReleased do
    # Her task session ended at the task's close (sunna#188): `reason` is
    # how the task closed, `complete`, `dropped` or `archived`.
    use Oneiroi.Event, version: 1, fields: [:id, :session_key, :space, :task, :reason]
  end

  defmodule WorkReadsAgreed do
    # Her yes to her witness reading her work sessions (sunna/work#3): hers
    # alone, by her own act, or her yes already given recorded for her by
    # the platform with `citation` naming where she gave it. Once; no
    # event takes it back.
    use Oneiroi.Event, version: 1, fields: [:id, :citation]
  end

  defmodule WorkParallelSet do
    # How many of her activities her line runs at once, N (sunna#265): the
    # witness's, with a note; 1 until he sets it.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :runs]
  end

  defmodule ClaudeCodeCapsSet do
    # Her Claude Code's two caps (sunna#215): how many code steps and how
    # many docs steps it holds handed off at once, each a whole number
    # from 1; the witness's, with a note, both set by one decision.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :code, :docs]
  end

  defmodule CoderNoticed do
    # A bell her coder owes her witness, once by its ref (sunna#218,
    # #219): `coder_limit`, one a settlement of her primary's usage limit,
    # `about` naming the runtime, the turn, its reset and the steps it
    # blocked and could not block; `delegation_orphaned`, a run whose
    # launching turn had ended and whose step's binding was cleared, so
    # its outcome reached no conversation; `work_check_disagreed`
    # (sunna#224), her line's check resting over a ready, offered step of
    # her coder's that her waiting view lists, `about` naming the step
    # and the rest, its ref the step and her day.
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :ref, :about]
  end

  defmodule WorkStarted do
    # A run of an item claimed, in its conversation, on the resident's day.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :session_key, :day]
  end

  defmodule WorkRunEnded do
    # The run over: whether it was wrapped, the item's status after (an
    # unwrapped run leaves it open), and whether a stop ended it (brain#61),
    # which rests the loop until either party touches the queue.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :wrapped, :status, :stopped]
  end

  defmodule WorkArmed do
    # The work line armed for a batch (sunna#35): her act, by tool call;
    # the loop fires item after item until the queue clears.
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule WorkDisarmed do
    # The batch over: the check found the queue clear, and the line is off.
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule WorkRunsReset do
    # The witness gives the day's runs back (sunna#53), with a note: the
    # count starts over and a rest for spent runs is lifted.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule ActivityRunsReset do
    # One activity's runs given back by the witness, on its task
    # (sunna#106): its count since it last moved starts over.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :act]
  end

  defmodule ActivityRunsRenewed do
    # A new round of an activity (sunna#135): reopened, thrown back by a
    # review, moved to its own layer, blocked, failed or skipped, in a run
    # or out of one; its holder's count for it starts over. The
    # platform's, after the queue's move (`moved`, which).
    use Oneiroi.Event, version: 1, fields: [:id, :act, :household, :task, :moved]
  end

  defmodule WorkResumed do
    # The line rested by a stopped run taken up again (sunna#109): the
    # witness's or hers, with a note. Before it, only her retired item
    # list cleared that rest, so a house queue line stopped stayed so.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule WorkCareSkipped do
    # The witness skips the free-time wait (sunna#76), with a note: a
    # free-time pass begun before this instant no longer holds the work
    # line; quiet hours, and any pass begun after, still do.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule QuietHoldOpened do
    # The run's one hold opened (sunna#186, with #175 and #176): at the
    # first execution of a step of her run that found her quiet hours or
    # her free time holding, whichever came first; the hold begins at
    # `at`. The name stays from when it held for quiet hours alone, since
    # an event's stored type is its name. Version 2 adds `holds`, the
    # holds that applied at that execution (`quiet`, `care` or both);
    # `until` is the end quiet hours computed while they apply, nil when
    # care alone holds. A version 1 event was a quiet hold, which the
    # upcaster reads as `holds: ["quiet"]`.
    use Oneiroi.Event, version: 2, fields: [:id, :act, :until, :holds], instants: [:until]
  end

  defimpl Commanded.Event.Upcaster, for: QuietHoldOpened do
    def upcast(%{holds: nil} = event, _metadata), do: %{event | holds: ["quiet"]}
    def upcast(event, _metadata), do: event
  end

  defmodule QuietHoldMoved do
    # The open hold's execution found a different quiet end or different
    # holds (sunna#177, #186): recorded only then, and only the end and
    # the holds move; the hold's start stays where it was. A hold begun
    # under quiet hours that care alone still holds becomes care-only
    # here, `until` nil. Version 2 adds `holds`, as `QuietHoldOpened`'s;
    # a version 1 event moved a quiet end, read as `holds: ["quiet"]`.
    use Oneiroi.Event, version: 2, fields: [:id, :act, :until, :holds], instants: [:until]
  end

  defimpl Commanded.Event.Upcaster, for: QuietHoldMoved do
    def upcast(%{holds: nil} = event, _metadata), do: %{event | holds: ["quiet"]}
    def upcast(event, _metadata), do: event
  end

  defmodule QuietHoldClosed do
    # The run's one hold closed, whatever held it (sunna#176, #186): at
    # the first execution of the held step that found neither her quiet
    # hours nor her free time holding, or as the run ended. `since` is
    # when it began (or the resume that carried it, sunna#186);
    # `held_seconds`, the time from then to `at`, is added to the run's
    # held time once, here.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :act, :since, :held_seconds],
      instants: [:since]
  end

  defmodule WorkRested do
    # The loop resting, and why: "empty, holding" is a state, not a failure.
    use Oneiroi.Event, version: 1, fields: [:id, :reason]
  end

  defmodule HousePromptSet do
    # What this resident reports when the house checks in (sunna#65):
    # the witness's words for her, by the house check-in's key; nil clears.
    # Version 2 adds `parts` (sunna#68): the catalog's keys her note
    # carries, as her own check-in's does; nil on version 1, read as none.
    use Oneiroi.Event, version: 2, fields: [:id, :key, :prompt, :parts], added: [:parts]
  end

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:claude_code_alias_until, "SUNNA_CLAUDE_CODE_ALIAS_UNTIL",
       cast: &__MODULE__.cast_date/1,
       default: "2027-01-13",
       usage:
         "the last day a write naming her coder as claude-code:<id> is accepted, read as coder:<id> with a deprecation line (sunna#217's window); after it such a write is refused naming the new spelling. One month from the build"}
    ]
  end

  @doc false
  def cast_date(value) when is_binary(value) do
    case Date.from_iso8601(String.trim(value)) do
      {:ok, date} ->
        {:ok, date}

      _bad ->
        # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
        {:error, "is #{inspect(value)}, expected a date, YYYY-MM-DD"}
    end
  end

  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `CoderAlias.at_edge/1`."
  defexport(coder_alias_at_edge(fields), span: false, do: CoderAlias.at_edge(fields))

  @doc "See `CoderAlias.deprecation_line/0`."
  defexport(coder_alias_deprecation_line(), span: false, do: CoderAlias.deprecation_line())

  @doc "See `CoderAlias.upcast/1`."
  defexport(coder_alias_upcast(struct), span: false, do: CoderAlias.upcast(struct))
end
