defmodule Oneiroi.Sunna.Work do
  @moduledoc """
  The work line's aggregate, on `work-<resident_id>` (sunna#33, #86): a
  house queue activity's run claimed and ended (one at a time, so two
  checks cannot start two), the loop's rest and its reason, said once
  per reason, and the witness's levers (the runs given back, the
  free-time wait skipped); and a run's quiet hold (sunna#175, #176): when
  it opened, the end it waits for, and its close, once.

  The old work queue's items lived here too, until it retired (sunna#102):
  nothing records an item, an arm or an item run any more, and their
  events stay on old streams, passed through on replay (sunna#122).
  """

  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.WorkRest

  defstruct rested: nil, running_act: nil, held_since: nil, held_until: nil

  # A house queue activity's run (sunna#86): a claim, only when nothing
  # else runs on her line.
  def execute(%__MODULE__{running_act: nil}, %Commands.StartActivityRun{} = c),
    do: %Events.ActivityRunStarted{
      actor: c.actor,
      at: c.at,
      id: c.id,
      household: c.household,
      task: c.task,
      act: c.act,
      session_key: c.session_key,
      day: c.day
    }

  def execute(%__MODULE__{}, %Commands.StartActivityRun{}), do: []

  # A run's end by any path closes its quiet hold first (sunna#176).
  def execute(%__MODULE__{running_act: act} = s, %Commands.EndActivityRun{act: act} = c)
      when not is_nil(act),
      do:
        closed(s, c) ++
          [
            %Events.ActivityRunEnded{
              actor: c.actor,
              at: c.at,
              id: c.id,
              act: act,
              stopped: c.stopped == true,
              cut: c.cut == true,
              moved: c.moved == true,
              stopped_by: if(c.stopped == true, do: c.stopped_by && to_string(c.stopped_by)),
              touched: c.touched != false,
              failure: c.failure
            }
          ]

  def execute(%__MODULE__{}, %Commands.EndActivityRun{}), do: []

  # The running step put off for quiet hours (sunna#175, #176): the hold
  # opens at the first, and a later one records only a moved end.
  def execute(
        %__MODULE__{running_act: act, held_since: nil},
        %Commands.HoldForQuiet{act: act} = c
      )
      when not is_nil(act),
      do: %Events.QuietHoldOpened{actor: c.actor, at: c.at, id: c.id, act: act, until: c.until}

  def execute(%__MODULE__{running_act: act} = s, %Commands.HoldForQuiet{act: act} = c)
      when not is_nil(act) do
    if same_instant?(s.held_until, c.until),
      do: [],
      else: %Events.QuietHoldMoved{actor: c.actor, at: c.at, id: c.id, act: act, until: c.until}
  end

  def execute(%__MODULE__{}, %Commands.HoldForQuiet{}), do: []

  # The held step found quiet hours not holding (sunna#176): the hold
  # closes, its time counted once.
  def execute(%__MODULE__{running_act: act} = s, %Commands.LiftQuietHold{act: act} = c)
      when not is_nil(act),
      do: closed(s, c)

  def execute(%__MODULE__{}, %Commands.LiftQuietHold{}), do: []

  # The day's runs given back (sunna#53): the witness's, with a note.
  def execute(%__MODULE__{}, %Commands.ResetWorkRuns{actor: %{kind: :witness}} = c),
    do: %Events.WorkRunsReset{actor: c.actor, at: c.at, id: c.id, note: c.note}

  def execute(%__MODULE__{}, %Commands.ResetWorkRuns{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_reset_witness_only)}

  # One activity's runs given back (sunna#106): the witness's, with a note.
  def execute(%__MODULE__{}, %Commands.ResetActivityRuns{actor: %{kind: :witness}} = c),
    do: %Events.ActivityRunsReset{actor: c.actor, at: c.at, id: c.id, act: c.act, note: c.note}

  def execute(%__MODULE__{}, %Commands.ResetActivityRuns{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_runs_back_witness_only)}

  # A new round of an activity (sunna#135): the platform's alone, after the
  # queue's move; nothing else on her line changes.
  def execute(%__MODULE__{}, %Commands.RenewActivityRuns{actor: %{kind: :platform}} = c),
    do: %Events.ActivityRunsRenewed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      act: c.act,
      household: c.household,
      task: c.task,
      moved: c.moved
    }

  def execute(%__MODULE__{}, %Commands.RenewActivityRuns{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_renew_platform_only)}

  # The free-time wait skipped (sunna#76): the witness's alone, never hers,
  # since care outranking work is what keeps her hour from her queue.
  def execute(%__MODULE__{}, %Commands.SkipCareWait{actor: %{kind: :witness}} = c),
    do: %Events.WorkCareSkipped{actor: c.actor, at: c.at, id: c.id, note: c.note}

  def execute(%__MODULE__{}, %Commands.SkipCareWait{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_skip_care_witness_only)}

  # A stopped line taken up again (sunna#109): either party's, with a
  # note, and only while a stop rests it, read as the loop reads it
  # (`WorkRest.stopped?/1`, sunna#111): a line a stop rested under
  # earlier words was refused nothing and resumed nothing.
  def execute(%__MODULE__{rested: rested}, %Commands.ResumeWork{actor: %{kind: kind}} = c)
      when kind in [:witness, :resident] do
    if WorkRest.stopped?(rested),
      do: %Events.WorkResumed{actor: c.actor, at: c.at, id: c.id, note: c.note},
      else: []
  end

  def execute(%__MODULE__{}, %Commands.ResumeWork{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_resume_not_a_party)}

  def execute(%__MODULE__{rested: rested}, %Commands.RestWork{} = c) do
    if c.reason == rested or not words?(c.reason, 300),
      do: [],
      else: %Events.WorkRested{actor: c.actor, at: c.at, id: c.id, reason: c.reason}
  end

  def execute(%__MODULE__{}, %Commands.RestWork{}), do: []

  # ---- the history, applied ----

  # The retired items (sunna#102, #122): kept on old streams and passed
  # through, since nothing reads what they once set.
  @retired [
    Events.WorkAdded,
    Events.WorkMoved,
    Events.WorkHeld,
    Events.WorkOrdered,
    Events.WorkWrapped,
    Events.WorkStarted,
    Events.WorkRunEnded,
    Events.WorkArmed,
    Events.WorkDisarmed
  ]

  def apply(%__MODULE__{} = s, %event{}) when event in @retired, do: s

  def apply(%__MODULE__{} = s, %Events.WorkRested{reason: reason}), do: %{s | rested: reason}

  def apply(%__MODULE__{} = s, %Events.ActivityRunStarted{act: act}),
    do: %{s | running_act: act, rested: nil, held_since: nil, held_until: nil}

  def apply(%__MODULE__{} = s, %Events.ActivityRunEnded{} = e),
    do: %{
      s
      | running_act: nil,
        held_since: nil,
        held_until: nil,
        rested: if(e.stopped, do: WorkRest.text(:stopped), else: s.rested)
    }

  def apply(%__MODULE__{} = s, %Events.QuietHoldOpened{} = e),
    do: %{s | held_since: e.at, held_until: e.until}

  def apply(%__MODULE__{} = s, %Events.QuietHoldMoved{} = e), do: %{s | held_until: e.until}

  def apply(%__MODULE__{} = s, %Events.QuietHoldClosed{}),
    do: %{s | held_since: nil, held_until: nil}

  # The count lives in the projection; the stream keeps the act and its note.
  def apply(%__MODULE__{} = s, %Events.WorkRunsReset{}), do: s
  def apply(%__MODULE__{} = s, %Events.ActivityRunsReset{}), do: s
  def apply(%__MODULE__{} = s, %Events.ActivityRunsRenewed{}), do: s
  def apply(%__MODULE__{} = s, %Events.WorkCareSkipped{}), do: %{s | rested: nil}
  def apply(%__MODULE__{} = s, %Events.WorkResumed{}), do: %{s | rested: nil}

  defp closed(%__MODULE__{held_since: nil}, _c), do: []

  defp closed(%__MODULE__{held_since: since, running_act: act}, c),
    do: [
      %Events.QuietHoldClosed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        act: act,
        since: since,
        held_seconds: max(DateTime.diff(c.at, since, :second), 0)
      }
    ]

  defp same_instant?(%DateTime{} = a, %DateTime{} = b), do: DateTime.compare(a, b) == :eq
  defp same_instant?(_a, _b), do: false

  defp words?(text, max),
    do: is_binary(text) and String.trim(text) != "" and String.length(text) <= max
end
