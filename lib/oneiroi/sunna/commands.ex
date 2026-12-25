defmodule Oneiroi.Sunna.Commands do
  @moduledoc "The schedule aggregate's commands; `id` is the resident's id."
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :commands

  defmodule SetCheckin do
    use Oneiroi.Command,
      fields: [:id, :key, :label, :time, :day, :parts, :prompt],
      bounds: [key: 64, label: 120, prompt: 4_000]
  end

  defmodule DeleteCheckin do
    use Oneiroi.Command, fields: [:id, :key]
  end

  defmodule CutOverCheckins do
    use Oneiroi.Command, fields: [:id]
  end

  defmodule ChangeCheckinRun do
    use Oneiroi.Command, fields: [:id, :household, :task, :act, :run_id, :action, :turn, :reason]
  end

  defmodule FireCheckin do
    use Oneiroi.Command, fields: [:id, :key, :day, :snapshot]
  end

  defmodule MissCheckin do
    use Oneiroi.Command, fields: [:id, :key, :day, :snapshot]
  end

  defmodule DeferWake do
    use Oneiroi.Command, fields: [:id, :key, :day, :until, :reason]
  end

  defmodule SetFreeTime do
    # `times`: the day's free-time slots as HH:MMs (sunna#22).
    use Oneiroi.Command, fields: [:id, :times, :surface_additions]
  end

  defmodule OpenDay do
    # The journal's day row, opened by the journal when it writes a day
    # the schedule has not yet (seshat#21); idempotent.
    use Oneiroi.Command, fields: [:id, :day]
  end

  defmodule RecordFreeTime do
    use Oneiroi.Command, fields: [:id, :day, :slot, :session_key, :reason]
  end

  defmodule RestFreeTime do
    use Oneiroi.Command, fields: [:id, :day, :slot, :reason]
  end

  defmodule AddFreeTimeOnce do
    # A one-off free-time slot (sunna#45): a day and a time in her zone,
    # either party's, on top of the standing list.
    use Oneiroi.Command, fields: [:id, :day, :time, :surface_additions]
  end

  defmodule StartRound do
    # A thinking round (sunna#29), claimed before it runs, so the next
    # minute's tick cannot start the same round again while it thinks.
    use Oneiroi.Command, fields: [:id, :day, :slot]
  end

  defmodule RecordRound do
    # What became of a claimed round (sunna#39): the conversation it ran
    # in, or the kind of its failure, once.
    use Oneiroi.Command, fields: [:id, :day, :slot, :session_key, :reason]
  end

  defmodule SetQuietHours do
    use Oneiroi.Command, fields: [:id, :from, :to]
  end

  defmodule SetWorkInQuietHours do
    # `setting`: "on" or "held" (sunna#173).
    use Oneiroi.Command, fields: [:id, :setting]
  end

  defmodule SetDate do
    use Oneiroi.Command, fields: [:id, :number, :title, :on, :kind]
  end

  # The hour marker (spec §6.7, P20 as amended): `hour` is the local
  # hour, `YYYY-MM-DDTHH`; marked once, no model call, no wake.
  defmodule MarkHour do
    use Oneiroi.Command, fields: [:id, :hour]
  end

  # A letter's wake (sunna#24): the letters waiting for the Oneiroi
  # chat that a conversation sent it; `limit` is how many such wakes an
  # hour allows.
  # The wake log (sunna#71): what a wake carried, and when it was read.
  defmodule ManifestWake do
    use Oneiroi.Command, fields: [:id, :wake_id, :channel, :causes, :household_id, :delivered]
  end

  defmodule ReadWake do
    use Oneiroi.Command, fields: [:id, :wake_id]
  end

  defmodule WakeForLetters do
    # `capped` false for a wake that carries no letter from another of her
    # conversations (sunna#72): only those can wake each other in a loop.
    # `spacing`: no two letter wakes closer than this many seconds
    # (sunna#73), the first after a quiet spell at once.
    # `held` (sunna#168): her work runs' held letters to her chat, each
    # `%{number, at}`, at their send; they join the set when their batch
    # is due (`quiet_line`, no run of hers with a turn running, or the
    # oldest held `bound` seconds) or when another letter is in it.
    use Oneiroi.Command,
      fields: [:id, :numbers, :limit, :capped, :spacing, :held, :quiet_line, :bound]
  end

  defmodule RemoveDate do
    use Oneiroi.Command, fields: [:id, :number]
  end

  # The resident's rounds (sunna#30): how often, in hours (0 off), and the
  # waking window they are drawn in, HH:MM-HH:MM; nil keeps the default.
  defmodule SetRounds do
    use Oneiroi.Command, fields: [:id, :every_hours, :waking]
  end

  # Her plan for the next free-time slot (sunna#31), written in the
  # planning turn at the end of one.
  defmodule PlanFreeTime do
    use Oneiroi.Command, fields: [:id, :text]
  end

  defmodule RecordPlanningTurn do
    use Oneiroi.Command, fields: [:id, :session_key, :cost_nanos]
  end

  # The work line (sunna#33, #86), on `work-<resident_id>`; the old
  # queue's item commands retired (sunna#102).

  # A run of a house queue activity on her work line (sunna#86): the
  # household, the task and the activity, in its conversation, on her day.
  # A run's claim (sunna#265, #163): its run id and what it runs, with
  # what the claim is held to, read at the command's edge: the ceiling on
  # N in force (sunna#179), the day's cap, and the household's M and its live runs,
  # counted under the household's lock.
  defmodule StartActivityRun do
    use Oneiroi.Command,
      fields: [
        :id,
        :run_id,
        :household,
        :task,
        :act,
        :session_key,
        :day,
        :ceiling,
        :day_cap,
        :household_max,
        :household_live
      ]
  end

  # Her task session opened (sunna#188), and released at the task's close.
  defmodule OpenWorkSession do
    use Oneiroi.Command, fields: [:id, :session_key, :space, :task, :act]
  end

  defmodule ReleaseWorkSession do
    use Oneiroi.Command, fields: [:id, :session_key, :space, :task, :reason]
  end

  # A run's end, by its run id (sunna#163); by its activity (and queue)
  # where the caller holds no run id, as a review's decision does (sunna#170).
  defmodule EndActivityRun do
    use Oneiroi.Command,
      fields: [
        :id,
        :run_id,
        :household,
        :act,
        :stopped,
        :cut,
        :moved,
        :stopped_by,
        :touched,
        :failure
      ]
  end

  # A live run's turn begun (sunna#163): nothing unless the run is live.
  defmodule TurnActivityRun do
    use Oneiroi.Command, fields: [:id, :run_id, :turn]
  end

  # A live run's turn ended, and why (sunna#210): nothing unless the run
  # is live.
  defmodule EndActivityRunTurn do
    use Oneiroi.Command, fields: [:id, :run_id, :turn, :cause]
  end

  # The turn a paused run waits to take (sunna#165): nothing unless paused.
  defmodule HoldActivityRun do
    use Oneiroi.Command, fields: [:id, :run_id, :turn]
  end

  # Her N (sunna#265): the witness's, with a note, held to the ceiling in
  # force, read at the command's edge; `ceiling_of` says whose the ceiling
  # is, her household's M (`:house`) or the platform's default
  # (`:platform`, sunna#179).
  defmodule SetWorkParallel do
    use Oneiroi.Command, fields: [:id, :runs, :ceiling, :ceiling_of], decision: true
  end

  # Her Claude Code's code and docs caps (sunna#215): the witness's,
  # with a note, both at once, each a whole number from 1.
  defmodule SetClaudeCodeCaps do
    use Oneiroi.Command, fields: [:id, :code, :docs], decision: true
  end

  # A bell her coder owes her witness (sunna#218, #219): the platform's.
  defmodule RecordCoderNotice do
    use Oneiroi.Command, fields: [:id, :kind, :ref, :about]
  end

  defmodule ResetWorkRuns do
    use Oneiroi.Command, fields: [:id], decision: true
  end

  # One activity's runs given back, on its task (sunna#106).
  defmodule ResetActivityRuns do
    use Oneiroi.Command, fields: [:id, :act], decision: true
  end

  # A new round of an activity starts its count over (sunna#135): the
  # platform's, after the queue move that began it.
  defmodule RenewActivityRuns do
    use Oneiroi.Command, fields: [:id, :act, :household, :task, :moved]
  end

  # A line rested by a stopped run taken up again (sunna#109), with a note.
  defmodule ResumeWork do
    use Oneiroi.Command, fields: [:id], decision: true
  end

  # The witness skips the free-time wait (sunna#76), with a note.
  defmodule SkipCareWait do
    use Oneiroi.Command, fields: [:id], decision: true
  end

  defmodule HoldRunStep do
    # The held step of the run `run_id` (its activity `act`) found a hold
    # (sunna#175, #186): `holds`, the ones that apply now (`"quiet"`,
    # `"care"` or both), and `until`, quiet hours' end while they apply,
    # nil otherwise.
    use Oneiroi.Command, fields: [:id, :run_id, :act, :holds, :until]
  end

  defmodule LiftRunHold do
    # The held step of the run `run_id` found neither hold (sunna#186).
    use Oneiroi.Command, fields: [:id, :run_id, :act]
  end

  defmodule RestWork do
    use Oneiroi.Command, fields: [:id, :reason]
  end

  # Her own words for a house check-in (sunna#65), by its key.
  defmodule SetHousePrompt do
    use Oneiroi.Command, fields: [:id, :key, :prompt, :parts], bounds: [key: 64, prompt: 4_000]
  end

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Commands.Errors.all()
end
