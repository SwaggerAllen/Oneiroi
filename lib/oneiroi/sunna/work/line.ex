defmodule Oneiroi.Sunna.Work.Line do
  @moduledoc """
  The work line's aggregate, on `work-<resident_id>` (sunna#33, #86): her
  live runs, each claimed once by its run id and ended once (sunna#265,
  #163), paused by a stop on another and taken up by the resume
  (sunna#165), each with its own one hold (sunna#175, #176, #186: when
  it opened, the holds that apply now, the quiet end it waits for, and
  its close, once); the loop's rest and
  its reason, said once per reason; and the witness's levers (her N, the
  runs given back, the free-time wait skipped).

  The old work queue's items lived here too, until it retired (sunna#102):
  nothing records an item, an arm or an item run any more, and their
  events stay on old streams, passed through on replay (sunna#122).
  """
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Work.CheckinRun
  alias Oneiroi.Sunna.Work.Rest
  alias Oneiroi.Sunna.Work.StepRun

  # `runs`: her live runs by run id (sunna#163, #169), each its queue's
  # key, task, activity and state (`:running` or `:paused`, sunna#165),
  # and its one hold (sunna#186): its start, the holds that apply now and
  # quiet hours' end while they do (`held_since`, `holds`, `held_until`);
  # and the step a pause held for its resume to carry (`held`, sunna#165);
  # `parallel`: her N (sunna#265); `run_day` and `day_runs`: the day's
  # runs, counted at each claim (sunna#163); `sessions`: her open task
  # sessions, each `{space, task}` to its conversation's key (sunna#188).
  # `disagreed`: the day's `work_check_disagreed` refs already recorded,
  # `{day, refs}`, only her latest day's kept (sunna#224: once a step a
  # day, so a check resting every minute records one notice, not one a tick).
  # `step_runs` and `step_latest`: every step run on this stream by its
  # id, and the latest of each step, `{household, act}` (sunna/work#9, #10).
  defstruct checkin_runs: %{},
            checkin_steps: %{},
            step_runs: %{},
            step_latest: %{},
            rested: nil,
            runs: %{},
            parallel: 1,
            run_day: nil,
            day_runs: 0,
            seq: 0,
            sessions: %{},
            disagreed: {nil, MapSet.new()},
            agreed: false

  def execute(s, %Commands.ChangeCheckinRun{} = c), do: CheckinRun.decide(s, c)
  def execute(s, %Commands.ChangeStepRun{} = c), do: StepRun.decide(s, c)

  # A run's claim (sunna#265, #163): one command, refused by name when a
  # live run of hers holds the activity or its task, when her N places
  # are full, when her household's M are, or when the day's runs are
  # spent. Her stream takes one command at a time, so of two racing
  # claims one is refused; the household's count is taken under its lock
  # at the command's edge (`WorkLoop`).
  def execute(%__MODULE__{} = s, %Commands.StartActivityRun{} = c) do
    case claim_refusal(s, c) do
      nil ->
        %Events.ActivityRunStarted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          run_id: c.run_id || c.session_key,
          household: c.household,
          task: c.task,
          act: c.act,
          session_key: c.session_key,
          day: c.day
        }

      %Error{} = error ->
        {:error, error}
    end
  end

  # Her task session (sunna#188): one a task, opened at her first step on
  # it; a second open of the same task is refused, naming the open one's
  # key, so a racing caller runs in it.
  def execute(%__MODULE__{sessions: sessions}, %Commands.OpenWorkSession{} = c) do
    case Map.get(sessions, {c.space, c.task}) do
      nil ->
        %Events.WorkSessionOpened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          session_key: c.session_key,
          space: c.space,
          task: c.task,
          act: c.act
        }

      open ->
        {:error, Error.new(:sunna_work_session_open, :sunna_work_session_open, session_key: open)}
    end
  end

  # A turn ended in her open task session (sunna/work#4); a session
  # not open, or released, records nothing.
  def execute(%__MODULE__{sessions: sessions}, %Commands.EndWorkSessionTurn{} = c) do
    case Map.get(sessions, {c.space, c.task}) do
      key when key == c.session_key ->
        %Events.WorkSessionTurnEnded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          session_key: key,
          space: c.space,
          task: c.task,
          pins: c.pins || %{}
        }

      _other ->
        []
    end
  end

  # Released once, at the task's close (sunna#188): a session not open,
  # or already released, releases nothing.
  def execute(%__MODULE__{sessions: sessions}, %Commands.ReleaseWorkSession{} = c) do
    case Map.get(sessions, {c.space, c.task}) do
      key when is_binary(key) ->
        %Events.WorkSessionReleased{
          actor: c.actor,
          at: c.at,
          id: c.id,
          session_key: key,
          space: c.space,
          task: c.task,
          reason: c.reason
        }

      nil ->
        []
    end
  end

  # A run's end (sunna#163): once. Named by its run id, or, where the
  # caller holds none, by its activity (and queue); a second end of an
  # ended run is nothing. A stop's end pauses every other running run of
  # hers (sunna#165): the stopped run alone ends.
  def execute(%__MODULE__{} = s, %Commands.EndActivityRun{} = c) do
    case live(s, c) do
      nil ->
        []

      {run_id, run} ->
        ended = %Events.ActivityRunEnded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          run_id: run_id,
          act: run.act,
          stopped: c.stopped == true,
          cut: c.cut == true,
          moved: c.moved == true,
          stopped_by: if(c.stopped == true, do: c.stopped_by && to_string(c.stopped_by)),
          touched: c.touched != false,
          failure: c.failure,
          session_key: run.key,
          household: run.household,
          task: run.task
        }

        # A run's end by any path closes its hold first, whatever held it
        # (sunna#176, #186).
        closed(run, c) ++
          if c.stopped == true, do: [ended | pauses(s, run_id, c)], else: [ended]
    end
  end

  # A live, running run's turn begun (sunna#163, brain#119).
  def execute(%__MODULE__{runs: runs}, %Commands.TurnActivityRun{run_id: id} = c) do
    case runs do
      %{^id => %{state: :running}} ->
        %Events.ActivityRunTurned{actor: c.actor, at: c.at, id: c.id, run_id: id, turn: c.turn}

      _not_running ->
        []
    end
  end

  # A live run's turn ended, and why (sunna#210): running or paused, since
  # a stop pauses a run while its turn is in flight.
  def execute(%__MODULE__{runs: runs}, %Commands.EndActivityRunTurn{run_id: id} = c) do
    case runs do
      %{^id => %{}} ->
        %Events.ActivityRunTurnEnded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          run_id: id,
          turn: c.turn,
          cause: c.cause
        }

      _gone ->
        []
    end
  end

  # A step's pause check is its hold (sunna#165), and its answer decides:
  # recorded while the run is paused, and the resume carries the step;
  # nothing while it runs, and the caller carries it; refused by name once
  # it has ended, and nothing does. Her stream takes one command at a
  # time, so the hold and the resume are ordered and each step has one
  # carrier, whichever lands first.
  def execute(%__MODULE__{runs: runs}, %Commands.HoldActivityRun{run_id: id} = c) do
    case runs do
      %{^id => %{state: :paused}} ->
        %Events.ActivityRunHeld{actor: c.actor, at: c.at, id: c.id, run_id: id, turn: c.turn}

      %{^id => _running} ->
        []

      _ended ->
        {:error, Error.new(:sunna_work_run_ended, :sunna_work_hold_run_ended)}
    end
  end

  # Her yes to her witness reading her work sessions (sunna/work#3): hers
  # by her own act, or her yes already given, recorded by the platform
  # only with the citation of where she gave it; never her witness's,
  # anyone else's or a default's. Once: a second yes records nothing, and
  # nothing takes it back.
  def execute(%__MODULE__{agreed: true}, %Commands.AgreeWorkReads{}), do: []

  def execute(%__MODULE__{}, %Commands.AgreeWorkReads{actor: %{kind: :resident, id: id}} = c)
      when id == c.id,
      do: agreed(c, citation(c.citation))

  def execute(%__MODULE__{}, %Commands.AgreeWorkReads{actor: %{kind: :platform}} = c) do
    case citation(c.citation) do
      nil ->
        {:error,
         Error.new(:sunna_work_reads_citation_required, :sunna_work_reads_citation_required)}

      cited ->
        agreed(c, cited)
    end
  end

  def execute(%__MODULE__{}, %Commands.AgreeWorkReads{}),
    do: {:error, Error.new(:sunna_work_reads_not_hers, :sunna_work_reads_not_hers)}

  # Her N (sunna#265): the witness's, a whole number of runs from 1, never
  # above the ceiling in force, refused by name: her household's M when
  # its witness set it, else the platform's default, and the refusal says
  # which (sunna#179). Lowering it ends no live run.
  def execute(%__MODULE__{}, %Commands.SetWorkParallel{actor: %{kind: :witness}} = c) do
    case parallel_refusal(c) do
      nil ->
        %Events.WorkParallelSet{actor: c.actor, at: c.at, id: c.id, runs: c.runs, note: c.note}

      %Error{} = error ->
        {:error, error}
    end
  end

  def execute(%__MODULE__{}, %Commands.SetWorkParallel{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_parallel_witness_only)}

  # Her Claude Code's caps (sunna#215): the witness's, each a whole number
  # of steps from 1 with no ceiling, the cap refused named.
  def execute(%__MODULE__{}, %Commands.SetClaudeCodeCaps{actor: %{kind: :witness}} = c) do
    case Enum.reject([code: c.code, docs: c.docs], fn {_cap, n} -> is_integer(n) and n >= 1 end) do
      [] ->
        %Events.ClaudeCodeCapsSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          code: c.code,
          docs: c.docs,
          note: c.note
        }

      [{cap, _n} | _rest] ->
        {:error, Error.new(:sunna_work_caps_invalid, :sunna_work_caps_invalid, cap: cap)}
    end
  end

  def execute(%__MODULE__{}, %Commands.SetClaudeCodeCaps{}),
    do: {:error, Error.new(:sunna_work_not_a_party, :sunna_work_caps_witness_only)}

  # A bell her coder owes (sunna#218, #219, #224): the platform's, of a kind it
  # names; the projection keeps one a ref. A `work_check_disagreed` already
  # recorded on its day records nothing (sunna#224): the minute tick
  # rechecks a resting line, and a lasting fault would otherwise write an
  # event a tick for a bell that rings once.
  def execute(%__MODULE__{} = s, %Commands.RecordCoderNotice{kind: "work_check_disagreed"} = c)
      when is_binary(c.ref) do
    if disagreed?(s, c.ref), do: [], else: notice(c)
  end

  def execute(%__MODULE__{}, %Commands.RecordCoderNotice{} = c)
      when c.kind in ~w(coder_limit delegation_orphaned coder_superseded) and is_binary(c.ref),
      do: notice(c)

  def execute(%__MODULE__{}, %Commands.RecordCoderNotice{}),
    do: {:error, Error.new(:sunna_work_invalid, :sunna_work_coder_notice_invalid)}

  # A run's held step found a hold (sunna#175, #186): the run's one hold
  # opens at the first, whichever hold it is; a later one records only a
  # change, a different quiet end or different holds, and an execution
  # that finds the same records nothing.
  def execute(%__MODULE__{} = s, %Commands.HoldRunStep{} = c) do
    case live(s, c) do
      {_id, %{held_since: nil} = run} ->
        %Events.QuietHoldOpened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          act: run.act,
          until: c.until,
          holds: c.holds
        }

      {_id, run} ->
        if same_instant?(run.held_until, c.until) and run.holds == c.holds,
          do: [],
          else: %Events.QuietHoldMoved{
            actor: c.actor,
            at: c.at,
            id: c.id,
            act: run.act,
            until: c.until,
            holds: c.holds
          }

      nil ->
        []
    end
  end

  # The held step found neither hold (sunna#186): the hold closes, its
  # time counted once.
  def execute(%__MODULE__{} = s, %Commands.LiftRunHold{} = c) do
    case live(s, c) do
      {_id, run} -> closed(run, c)
      nil -> []
    end
  end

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
  # (`Rest.stopped?/1`, sunna#111): a line a stop rested under
  # earlier words was refused nothing and resumed nothing.
  # Every run the stop paused is taken up with it (sunna#165): there is no
  # resume of one run alone. Each carries the step its hold recorded, if
  # any, and spends it.
  def execute(%__MODULE__{rested: rested} = s, %Commands.ResumeWork{actor: %{kind: kind}} = c)
      when kind in [:witness, :resident] do
    if Rest.stopped?(rested),
      do: [
        %Events.WorkResumed{actor: c.actor, at: c.at, id: c.id, note: c.note}
        | for(
            {run_id, %{state: :paused} = run} <- oldest(s.runs),
            do: %Events.ActivityRunResumed{
              actor: c.actor,
              at: c.at,
              id: c.id,
              run_id: run_id,
              held_turn: Map.get(run, :held)
            }
          )
      ],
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

  def apply(s, %Events.CheckinRunChanged{} = e), do: CheckinRun.fold(s, e)
  def apply(s, %Events.StepRunChanged{} = e), do: StepRun.fold(s, e)

  def apply(%__MODULE__{} = s, %event{}) when event in @retired, do: s

  def apply(%__MODULE__{} = s, %Events.WorkRested{reason: reason}), do: %{s | rested: reason}

  def apply(%__MODULE__{} = s, %Events.ActivityRunStarted{} = e) do
    run = %{
      act: e.act,
      household: e.household,
      task: e.task,
      key: e.session_key,
      state: :running,
      n: s.seq + 1,
      held_since: nil,
      held_until: nil,
      holds: [],
      held: nil
    }

    %{
      s
      | runs: Map.put(s.runs, e.run_id || e.session_key, run),
        rested: nil,
        seq: s.seq + 1,
        run_day: e.day,
        day_runs: if(s.run_day == e.day, do: s.day_runs + 1, else: 1)
    }
  end

  def apply(%__MODULE__{} = s, %Events.ActivityRunEnded{} = e) do
    runs =
      case ended_id(s, e) do
        nil -> s.runs
        id -> Map.delete(s.runs, id)
      end

    # A run that never reached her gives the day's run back (sunna#172).
    day_runs =
      if e.touched == false and s.day_runs > 0, do: s.day_runs - 1, else: s.day_runs

    %{
      s
      | runs: runs,
        day_runs: day_runs,
        rested: if(e.stopped, do: Rest.text(:stopped), else: s.rested)
    }
  end

  def apply(%__MODULE__{} = s, %Events.ActivityRunPaused{run_id: id}), do: state(s, id, :paused)
  # The resume's fresh hold baseline (sunna#186): a hold open at the pause
  # goes on from the resume's instant. The held step is spent here, once
  # (sunna#165), whether or not this event carried it.
  def apply(%__MODULE__{} = s, %Events.ActivityRunResumed{run_id: id} = e),
    do: s |> state(id, :running) |> rebase(id, e.at) |> held(id, nil)

  def apply(%__MODULE__{} = s, %Events.ActivityRunTurned{}), do: s

  def apply(%__MODULE__{} = s, %Events.ActivityRunHeld{run_id: id, turn: turn}),
    do: held(s, id, turn)

  def apply(%__MODULE__{} = s, %Events.ActivityRunTurnEnded{}), do: s
  def apply(%__MODULE__{} = s, %Events.WorkParallelSet{runs: n}), do: %{s | parallel: n}
  def apply(%__MODULE__{} = s, %Events.WorkReadsAgreed{}), do: %{s | agreed: true}
  # Read from the projection, never the aggregate (sunna#215).
  def apply(%__MODULE__{} = s, %Events.ClaudeCodeCapsSet{}), do: s
  # Its `work_check_disagreed` refs alone are kept, the latest day's
  # (sunna#224), so a repeat records nothing.
  def apply(%__MODULE__{} = s, %Events.CoderNoticed{kind: "work_check_disagreed", ref: ref}) do
    day = ref_day(ref)

    refs =
      case s.disagreed do
        {^day, refs} -> refs
        _other -> MapSet.new()
      end

    %{s | disagreed: {day, MapSet.put(refs, ref)}}
  end

  # The rest are read from the projection, never the aggregate (sunna#218).
  def apply(%__MODULE__{} = s, %Events.CoderNoticed{}), do: s

  def apply(%__MODULE__{} = s, %Events.WorkSessionOpened{} = e),
    do: %{s | sessions: Map.put(s.sessions, {e.space, e.task}, e.session_key)}

  def apply(%__MODULE__{} = s, %Events.WorkSessionTurnEnded{}), do: s

  def apply(%__MODULE__{} = s, %Events.WorkSessionReleased{} = e),
    do: %{s | sessions: Map.delete(s.sessions, {e.space, e.task})}

  # A run's one hold (sunna#176, #186), on the live run of its activity:
  # the events name the activity, and a run holds its activity alone.
  def apply(%__MODULE__{} = s, %Events.QuietHoldOpened{} = e),
    do: hold(s, e.act, held_since: e.at, held_until: e.until, holds: e.holds)

  def apply(%__MODULE__{} = s, %Events.QuietHoldMoved{} = e),
    do: hold(s, e.act, held_until: e.until, holds: e.holds)

  def apply(%__MODULE__{} = s, %Events.QuietHoldClosed{} = e),
    do: hold(s, e.act, held_since: nil, held_until: nil, holds: [])

  # The count lives in the projection; the stream keeps the act and its note.
  def apply(%__MODULE__{} = s, %Events.WorkRunsReset{}), do: %{s | day_runs: 0}
  def apply(%__MODULE__{} = s, %Events.ActivityRunsReset{}), do: s
  def apply(%__MODULE__{} = s, %Events.ActivityRunsRenewed{}), do: s
  def apply(%__MODULE__{} = s, %Events.WorkCareSkipped{}), do: %{s | rested: nil}
  def apply(%__MODULE__{} = s, %Events.WorkResumed{}), do: %{s | rested: nil}

  # Her places (sunna#265): her N, never above the ceiling in force, her
  # house's runs at once or the platform's default (sunna#179).
  # The check that refuses a claim, in order, or nil.
  defp claim_refusal(s, c) do
    cond do
      holds?(s, c, :act) ->
        Error.new(:sunna_work_claim_activity_live, :sunna_work_claim_activity_live)

      holds?(s, c, :task) ->
        Error.new(:sunna_work_claim_task_live, :sunna_work_claim_task_live)

      map_size(s.runs) + StepRun.counted_live(s) >= places(s, c.ceiling) ->
        Error.new(:sunna_work_claim_runs_full, :sunna_work_claim_runs_full)

      household_full?(c) ->
        Error.new(:sunna_work_claim_household_full, :sunna_work_claim_household_full,
          household_max: c.household_max
        )

      day_spent?(s, c) ->
        Error.new(:sunna_work_claim_day_spent, :sunna_work_claim_day_spent)

      true ->
        nil
    end
  end

  # The check that refuses her N, in order, or nil: above the house's
  # runs at once when its witness set them, else above the platform's
  # default (sunna#265, #179), each named.
  defp parallel_refusal(c) do
    cond do
      not (is_integer(c.runs) and c.runs >= 1) ->
        Error.new(:sunna_work_invalid, :sunna_work_parallel_invalid)

      above?(c.runs, c.ceiling) and c.ceiling_of == :house ->
        Error.new(:sunna_work_parallel_above_household, :sunna_work_parallel_above_household,
          household_max: c.ceiling
        )

      above?(c.runs, c.ceiling) ->
        Error.new(:sunna_work_parallel_above_ceiling, :sunna_work_parallel_above_ceiling,
          ceiling: c.ceiling
        )

      true ->
        nil
    end
  end

  defp above?(runs, limit), do: is_integer(limit) and runs > limit

  defp holds?(s, c, field),
    do:
      Enum.any?(s.runs, fn {_id, r} ->
        r.household == c.household and Map.get(r, field) == Map.get(c, field)
      end)

  defp household_full?(c),
    do: is_integer(c.household_max) and (c.household_live || 0) >= c.household_max

  defp day_spent?(s, c),
    do:
      is_integer(c.day_cap) and
        if(s.run_day == c.day, do: s.day_runs, else: 0) + StepRun.counted_on(s, c.day) >=
          c.day_cap

  defp places(%__MODULE__{parallel: n}, ceiling) when is_integer(ceiling), do: min(n, ceiling)
  defp places(%__MODULE__{parallel: n}, _ceiling), do: n

  # The live run an end names: by its run id, else by its activity (and
  # queue, when named); an end from before run ids named its activity
  # alone, with one run live (sunna#169).
  defp live(%__MODULE__{runs: runs}, %{run_id: id}) when is_binary(id) do
    case runs do
      %{^id => run} -> {id, run}
      _ended -> nil
    end
  end

  defp live(%__MODULE__{runs: runs}, %{act: act} = c) when is_binary(act) do
    Enum.find(oldest(runs), fn {_id, r} ->
      r.act == act and (is_nil(Map.get(c, :household)) or r.household == c.household)
    end)
  end

  defp live(_s, _c), do: nil

  defp ended_id(%__MODULE__{runs: runs}, %{run_id: id}) when is_binary(id),
    do: if(Map.has_key?(runs, id), do: id)

  defp ended_id(s, %{act: act}) do
    case live(s, %{act: act}) do
      {id, _run} -> id
      nil -> nil
    end
  end

  # Every other running run of hers, paused by a stop (sunna#165).
  defp pauses(s, stopped_id, c) do
    for {id, %{state: :running}} <- oldest(s.runs),
        id != stopped_id,
        do: %Events.ActivityRunPaused{actor: c.actor, at: c.at, id: c.id, run_id: id}
  end

  defp state(%__MODULE__{runs: runs} = s, id, to) do
    case runs do
      %{^id => run} -> %{s | runs: Map.put(runs, id, %{run | state: to})}
      _gone -> s
    end
  end

  # Runs in the order they were claimed.
  defp oldest(runs), do: Enum.sort_by(runs, fn {_id, r} -> r.n end)

  # A run's held step (sunna#165): set by its hold, spent by its resume.
  defp held(%__MODULE__{runs: runs} = s, id, turn) do
    case runs do
      %{^id => run} -> %{s | runs: Map.put(runs, id, Map.put(run, :held, turn))}
      _gone -> s
    end
  end

  defp hold(s, act, set) do
    case live(s, %{act: act}) do
      {id, run} -> %{s | runs: Map.put(s.runs, id, Map.merge(run, Map.new(set)))}
      nil -> s
    end
  end

  defp rebase(%__MODULE__{runs: runs} = s, id, at) do
    case runs do
      %{^id => %{held_since: %DateTime{}} = run} ->
        %{s | runs: Map.put(runs, id, %{run | held_since: at})}

      _not_held ->
        s
    end
  end

  defp closed(%{held_since: nil}, _c), do: []

  defp closed(%{held_since: %DateTime{} = since, act: act}, c),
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

  defp closed(_run, _c), do: []

  defp same_instant?(%DateTime{} = a, %DateTime{} = b), do: DateTime.compare(a, b) == :eq
  defp same_instant?(nil, nil), do: true
  defp same_instant?(_a, _b), do: false

  defp words?(text, max),
    do: is_binary(text) and String.trim(text) != "" and String.length(text) <= max

  # The notice a RecordCoderNotice records (sunna#218, #219, #224).
  defp notice(c),
    do: %Events.CoderNoticed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      kind: c.kind,
      ref: c.ref,
      about: c.about || %{}
    }

  defp disagreed?(%__MODULE__{disagreed: {day, refs}}, ref),
    do: day == ref_day(ref) and MapSet.member?(refs, ref)

  # The day a `work_check_disagreed` ref names: `<household>:<step>@<day>`.
  defp ref_day(ref), do: ref |> String.split("@") |> List.last()

  defp agreed(c, citation),
    do: %Events.WorkReadsAgreed{actor: c.actor, at: c.at, id: c.id, citation: citation}

  # Where she gave it, trimmed; nil for none.
  defp citation(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      cited -> String.slice(cited, 0, 500)
    end
  end

  defp citation(_none), do: nil
end
