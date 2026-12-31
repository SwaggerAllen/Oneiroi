# The schedule and work line aggregates' commands; `id` is the resident's
# id. Apart from the facade (`Oneiroi.Sunna.Commands`), whose dispatch
# calls the routers that name these: one file holding both was a cycle.

defmodule Oneiroi.Sunna.Commands.SetCheckin do
  use Oneiroi.Command,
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
    ],
    bounds: [key: 64, label: 120, prompt: 4_000, template: 80, project: 64]
end

defmodule Oneiroi.Sunna.Commands.DeleteCheckin do
  use Oneiroi.Command, fields: [:id, :key]
end

defmodule Oneiroi.Sunna.Commands.CutOverCheckins do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Sunna.Commands.ConvertCheckins do
  # sunna/checkins#9: `schedules`, what each unconverted key is made with.
  use Oneiroi.Command, fields: [:id, :schedules]
end

defmodule Oneiroi.Sunna.Commands.ChangeCheckinRun do
  # `data`: what an `opened` action records on the run (sunna/checkins#8).
  use Oneiroi.Command,
    fields: [:id, :household, :task, :act, :run_id, :action, :turn, :reason, :data]
end

defmodule Oneiroi.Sunna.Commands.ChangeStepRun do
  # A step's run on the holder's work stream (sunna/work#10); `run_id`
  # on a claim is the run it follows, nil for the first.
  use Oneiroi.Command,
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
      :data
    ]
end

defmodule Oneiroi.Sunna.Commands.FireCheckin do
  use Oneiroi.Command, fields: [:id, :key, :day, :snapshot]
end

defmodule Oneiroi.Sunna.Commands.MissCheckin do
  use Oneiroi.Command, fields: [:id, :key, :day, :snapshot]
end

defmodule Oneiroi.Sunna.Commands.DeferWake do
  use Oneiroi.Command, fields: [:id, :key, :day, :until, :reason]
end

defmodule Oneiroi.Sunna.Commands.SetFreeTime do
  # `times`: the day's free-time slots as HH:MMs (sunna#22).
  use Oneiroi.Command, fields: [:id, :times, :surface_additions]
end

defmodule Oneiroi.Sunna.Commands.OpenDay do
  # The journal's day row, opened by the journal when it writes a day
  # the schedule has not yet (seshat#21); idempotent.
  use Oneiroi.Command, fields: [:id, :day]
end

defmodule Oneiroi.Sunna.Commands.RecordFreeTime do
  use Oneiroi.Command, fields: [:id, :day, :slot, :session_key, :reason]
end

defmodule Oneiroi.Sunna.Commands.RestFreeTime do
  use Oneiroi.Command, fields: [:id, :day, :slot, :reason]
end

defmodule Oneiroi.Sunna.Commands.RecordFreeTimeMissed do
  # The tick's candidates for missed slots (sunna/free_time#3), all at once:
  # `misses` a list of %{day, slot, due, reason}; `default_times` the
  # default list (config, which no event carries), the list in force
  # before her first FreeTimeScheduled.
  use Oneiroi.Command, fields: [:id, :misses, :default_times]
end

defmodule Oneiroi.Sunna.Commands.AddFreeTimeOnce do
  # A one-off free-time slot (sunna#45): a day and a time in her zone,
  # either party's, on top of the standing list.
  use Oneiroi.Command, fields: [:id, :day, :time, :surface_additions]
end

defmodule Oneiroi.Sunna.Commands.StartRound do
  # A thinking round (sunna#29), claimed before it runs, so the next
  # minute's tick cannot start the same round again while it thinks.
  use Oneiroi.Command, fields: [:id, :day, :slot]
end

defmodule Oneiroi.Sunna.Commands.RecordRound do
  # What became of a claimed round (sunna#39): the conversation it ran
  # in, or the kind of its failure, once.
  use Oneiroi.Command, fields: [:id, :day, :slot, :session_key, :reason]
end

defmodule Oneiroi.Sunna.Commands.SetQuietHours do
  use Oneiroi.Command, fields: [:id, :from, :to]
end

defmodule Oneiroi.Sunna.Commands.SetWorkInQuietHours do
  # `setting`: "on" or "held" (sunna#173).
  use Oneiroi.Command, fields: [:id, :setting]
end

defmodule Oneiroi.Sunna.Commands.SetDate do
  use Oneiroi.Command, fields: [:id, :number, :title, :on, :kind]
end

# The hour marker (spec §6.7, P20 as amended): `hour` is the local
# hour, `YYYY-MM-DDTHH`; marked once, no model call, no wake.
defmodule Oneiroi.Sunna.Commands.MarkHour do
  use Oneiroi.Command, fields: [:id, :hour]
end

# A letter's wake (sunna#24): the letters waiting for the Oneiroi
# chat that a conversation sent it; `limit` is how many such wakes an
# hour allows.
# The wake log (sunna#71): what a wake carried, and when it was read.
defmodule Oneiroi.Sunna.Commands.ManifestWake do
  use Oneiroi.Command, fields: [:id, :wake_id, :channel, :causes, :household_id, :delivered]
end

defmodule Oneiroi.Sunna.Commands.ReadWake do
  use Oneiroi.Command, fields: [:id, :wake_id]
end

# A wake whose turn failed (sunna/wake#3): its error's kind and meaning.
defmodule Oneiroi.Sunna.Commands.FailWake do
  use Oneiroi.Command, fields: [:id, :wake_id, :kind, :reason]
end

# A letter wake whose turn crashed or never ran (sunna/wakes#4): the
# failed wake, the letters it carried, and the wait before each retry,
# in seconds, one a retry a letter gets.
defmodule Oneiroi.Sunna.Commands.FailLettersWake do
  use Oneiroi.Command, fields: [:id, :wake_id, :numbers, :delays]
end

defmodule Oneiroi.Sunna.Commands.WakeForLetters do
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

defmodule Oneiroi.Sunna.Commands.RemoveDate do
  use Oneiroi.Command, fields: [:id, :number]
end

# The resident's rounds (sunna#30): how often, in hours (0 off), and the
# waking window they are drawn in, HH:MM-HH:MM; nil keeps the default.
defmodule Oneiroi.Sunna.Commands.SetRounds do
  use Oneiroi.Command, fields: [:id, :every_hours, :waking]
end

# Her plan for the next free-time slot (sunna#31), written in the
# planning turn at the end of one.
defmodule Oneiroi.Sunna.Commands.PlanFreeTime do
  use Oneiroi.Command, fields: [:id, :text]
end

defmodule Oneiroi.Sunna.Commands.RecordPlanningTurn do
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
defmodule Oneiroi.Sunna.Commands.StartActivityRun do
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
defmodule Oneiroi.Sunna.Commands.OpenWorkSession do
  use Oneiroi.Command, fields: [:id, :session_key, :space, :task, :act]
end

# A turn in her task session ended (sunna/work#4).
defmodule Oneiroi.Sunna.Commands.EndWorkSessionTurn do
  use Oneiroi.Command, fields: [:id, :session_key, :space, :task, :pins]
end

defmodule Oneiroi.Sunna.Commands.ReleaseWorkSession do
  use Oneiroi.Command, fields: [:id, :session_key, :space, :task, :reason]
end

# Her yes to her witness reading her work sessions (sunna/work#3): hers,
# or the platform's record of a yes she gave, with its citation.
defmodule Oneiroi.Sunna.Commands.AgreeWorkReads do
  use Oneiroi.Command, fields: [:id, :citation]
end

# A run's end, by its run id (sunna#163); by its activity (and queue)
# where the caller holds no run id, as a review's decision does (sunna#170).
defmodule Oneiroi.Sunna.Commands.EndActivityRun do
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
      :failure,
      :seen_turn
    ]
end

# A run's turn starting (sunna#163, sunna/work#13): sent from the session as the
# turn begins, refused by name unless the run is live and running and
# this turn comes after the last one started; `turn_ref` the turn's.
defmodule Oneiroi.Sunna.Commands.TurnActivityRun do
  use Oneiroi.Command, fields: [:id, :run_id, :turn, :turn_ref]
end

# A live run's turn ended, and why (sunna#210): only a turn that has
# started and whose end is not yet recorded (sunna/work#13), each refused
# by name; nothing once the run has ended.
defmodule Oneiroi.Sunna.Commands.EndActivityRunTurn do
  use Oneiroi.Command, fields: [:id, :run_id, :turn, :cause]
end

# The turn a paused run waits to take (sunna#165): nothing unless paused,
# and refused by name for a turn that has already started (sunna/work#13).
defmodule Oneiroi.Sunna.Commands.HoldActivityRun do
  use Oneiroi.Command, fields: [:id, :run_id, :turn]
end

# Whether a queue write from a run's turn may go through (sunna/work#13,
# brain#113 amended): nothing when the run is live or ended by her own
# move or decision; refused by name when it was cut or stopped or a later
# run has the step. Records nothing either way.
defmodule Oneiroi.Sunna.Commands.CheckActivityRunTurn do
  use Oneiroi.Command, fields: [:id, :run_id, :act]
end

# Her N (sunna#265): the witness's, with a note, held to the ceiling in
# force, read at the command's edge; `ceiling_of` says whose the ceiling
# is, her household's M (`:house`) or the platform's default
# (`:platform`, sunna#179).
defmodule Oneiroi.Sunna.Commands.SetWorkParallel do
  use Oneiroi.Command, fields: [:id, :runs, :ceiling, :ceiling_of], decision: true
end

# Her Claude Code's code and docs caps (sunna#215): the witness's,
# with a note, both at once, each a whole number from 1.
defmodule Oneiroi.Sunna.Commands.SetClaudeCodeCaps do
  use Oneiroi.Command, fields: [:id, :code, :docs], decision: true
end

# A bell her coder owes her witness (sunna#218, #219): the platform's.
defmodule Oneiroi.Sunna.Commands.RecordCoderNotice do
  use Oneiroi.Command, fields: [:id, :kind, :ref, :about]
end

defmodule Oneiroi.Sunna.Commands.ResetWorkRuns do
  use Oneiroi.Command, fields: [:id], decision: true
end

# One activity's runs given back, on its task (sunna#106).
defmodule Oneiroi.Sunna.Commands.ResetActivityRuns do
  use Oneiroi.Command, fields: [:id, :act], decision: true
end

# A new round of an activity starts its count over (sunna#135): the
# platform's, after the queue move that began it.
defmodule Oneiroi.Sunna.Commands.RenewActivityRuns do
  use Oneiroi.Command, fields: [:id, :act, :household, :task, :moved]
end

# A line rested by a stopped run taken up again (sunna#109), with a note.
defmodule Oneiroi.Sunna.Commands.ResumeWork do
  use Oneiroi.Command, fields: [:id], decision: true
end

# The witness skips the free-time wait (sunna#76), with a note.
defmodule Oneiroi.Sunna.Commands.SkipCareWait do
  use Oneiroi.Command, fields: [:id], decision: true
end

defmodule Oneiroi.Sunna.Commands.HoldRunStep do
  # The held step of the run `run_id` (its activity `act`) found a hold
  # (sunna#175, #186): `holds`, the ones that apply now (`"quiet"`,
  # `"care"` or both), and `until`, quiet hours' end while they apply,
  # nil otherwise.
  use Oneiroi.Command, fields: [:id, :run_id, :act, :holds, :until]
end

defmodule Oneiroi.Sunna.Commands.LiftRunHold do
  # The held step of the run `run_id` found neither hold (sunna#186).
  use Oneiroi.Command, fields: [:id, :run_id, :act]
end

defmodule Oneiroi.Sunna.Commands.RestWork do
  use Oneiroi.Command, fields: [:id, :reason]
end

# Her own words for a house check-in (sunna#65), by its key.
defmodule Oneiroi.Sunna.Commands.SetHousePrompt do
  use Oneiroi.Command, fields: [:id, :key, :prompt, :parts], bounds: [key: 64, prompt: 4_000]
end
