defmodule Oneiroi.Sunna.Work.Loop do
  @moduledoc """
  The resident's work line: the loop that runs her house queue
  activities (sunna#86), its reads and the witness's few levers
  (sunna#33's loop; the old work queue's items retired, sunna#102).

  The loop is the schedule: there is no calendar. A check reads her
  house queue and either starts the first activity of hers that is
  ready, or rests and says why, a state like any other. A run is a
  conversation of kind `work`, a turn at a time on the `work` budget
  line, carried on while a turn runs out of tool rounds, up to
  `SUNNA_WORK_TURNS`, then a closing turn. The run's end buys the next
  check at once, and the minute tick checks too, so a loop paused for
  care resumes after it.

  Her hours come before work, two holds read apart, each fresh every time
  (sunna#174, #175): her quiet hours, while her witness has her work in
  quiet hours held (sunna#173), and her free time while a pass is live
  (#75, #96). The check's order is `WorkDecision`'s: a run left behind
  is ended, a run going on is left, a stopped line waits, then the holds,
  then the paused queue and the rest of the brakes. A held check starts
  nothing and rests once, naming every hold that applies. A live run's
  turn in flight finishes; its next turn or closing turn is the held
  step, the same job put off (`{:snooze, seconds}`), never a second job:
  to quiet hours' end while they hold, ten minutes at a time while only
  her free time does. The stale bound counts only the time not under the
  run's one hold, opened by quiet hours or her free time, whichever comes
  first, and closed when neither holds (#176, #186); the dead-run bound
  is unchanged. A change to her setting or her quiet hours asks the check
  at once and moves the job of a step whose hold currently includes
  quiet hours to now (#177, #186). With the setting on, quiet hours hold
  nothing and nothing of a quiet hold is recorded (#77); a care hold is
  recorded under either setting (#186).

  The house queue speeds her drafting, never the witness's deciding: the
  run's note says so, and nothing here acts on the platform.
  """
  alias Oneiroi.Sunna.Coder
  alias Oneiroi.Sunna.FreeTime
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work.Projector

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Work.Brief
  alias Oneiroi.Sunna.Work.Consent
  alias Oneiroi.Sunna.Work.Gap
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.QueueGuidance
  alias Oneiroi.Sunna.Work.Rest
  alias Oneiroi.Sunna.Work.Sessions
  alias Oneiroi.Sunna.Work.StepRun
  alias Oneiroi.Sunna.Work.Title
  alias Oneiroi.Sunna.Work.TurnLease
  alias Oneiroi.Sunna.Work.WaitingAnswers

  @actor Actor.new(:job, "sunna_work")

  @stopped_what "Stopped mid-run: the run ended at a stop, and her work line rests until it is resumed."

  # How long a free-time pass is taken to be underway at most, when its
  # planning turn never closed it.
  @free_time_window 3 * 3600
  # How long a work turn waits when care comes first.
  @care_wait 600
  # How long a work turn waits while her session still runs or holds a
  # turn (sunna#193): a turn that outlasted its wait runs on, and the
  # next note waits for it rather than queuing behind it.
  @busy_wait 60
  # The refusals a run's turn answers by putting its job off @busy_wait
  # seconds and reading everything again (sunna#193, sunna/work#13): a busy
  # session, a lease another turn holds, a start that could not be
  # recorded or read. None ends, fails or counts against the run.
  @put_off ~w(brain_session_busy sunna_work_turn_leased sunna_work_turn_lease_fault sunna_work_turn_start_fault sunna_dispatch_failed)a
  # The refusals after which the job carries nothing (sunna/work#13): the run
  # ended, cut or followed by a later run; paused, its hold recorded by the
  # session; out of her hands, ended as moved by the session; or the turn
  # stopped by its own node for its lease, the run left to the check.
  @nothing_left ~w(sunna_work_run_ended sunna_work_turn_moved brain_turn_lease_lost)a

  # The steps no work line runs (sunna#161). A question is no step at all
  # (sunna#197), so nothing runs one (sunna#265).

  # ---- the witness's levers ----

  @doc "The witness gives the runs back (sunna#53, #101), with a note; the loop checks at once."
  def reset_runs_by(resident_id, note, %Actor{} = actor) do
    command = %Commands.ResetWorkRuns{actor: actor, at: Clock.now(), id: resident_id, note: note}

    with {:ok, _} <- Commands.work_dispatch(command) do
      worker().enqueue_check(resident_id)
      :ok
    end
  end

  @doc """
  The witness gives one activity's runs back, on its task (sunna#106):
  its holder's count for it starts over, and if it was blocked for running
  out it is opened again, with the note. The holder's loop checks at once.
  """
  def runs_back(household_id, task, act, note, %Actor{} = actor) do
    with {:ok, a, command} <- runs_back_ok(household_id, task, act, note, actor),
         {:ok, _} <- Commands.work_dispatch(command),
         :ok <- reopen_spent(household_id, task, a, note, actor) do
      worker().enqueue_check(command.id)
      :ok
    end
  end

  @doc """
  The give-back's one check (sunna/queue#22, sunna/work#7, #8), run by
  `runs_back/5` before it writes and by the task's read for its caller,
  with nothing written: `:ok` or the refusal.
  """
  def runs_back_check(household_id, task, act, %Actor{} = actor) do
    with {:ok, _a, _command} <- runs_back_ok(household_id, task, act, "check", actor), do: :ok
  end

  # The activity, held by a resident, given back by a witness (the line's
  # own decision, run on no state), and with runs to give back: some
  # counted since it last moved, or a block for running out (sunna/work#8).
  defp runs_back_ok(household_id, task, act, note, actor) do
    with {:ok, a} <- queue_activity(household_id, task, act),
         {:ok, resident_id} <- resident_holder(a),
         command = %Commands.ResetActivityRuns{
           actor: actor,
           at: Clock.now(),
           id: resident_id,
           act: act,
           note: note
         },
         :ok <- line_decides(command),
         :ok <- runs_to_give(resident_id, a) do
      {:ok, a, command}
    end
  end

  defp line_decides(command) do
    case Line.execute(%Line{}, command) do
      {:error, _} = refused -> refused
      _events -> :ok
    end
  end

  defp runs_to_give(resident_id, a) do
    runs = Map.get(Scope.resident(resident_id, fn -> Store.work_activity_runs() end), a.act_id, 0)

    if runs > 0 or (a.status == "blocked" and Rules.out_of_runs?(a.reason)),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_runs_not_given_back, :sunna_work_runs_back_none,
           named:
             "#{a.act_id} has no runs counted since it last moved and is not blocked for running out: there are no runs to give back"
         )}
  end

  defp queue_activity(household_id, task, act) do
    found =
      case Queue.task(household_id, task) do
        %{layers: layers} -> layers |> List.flatten() |> Enum.find(&(&1.act_id == act))
        nil -> nil
      end

    if found,
      do: {:ok, found},
      else: {:error, Error.new(:sunna_queue_no_such_activity, :sunna_work_runs_back_absent)}
  end

  defp resident_holder(%{assignee: assignee}) do
    case Rules.assignee_parse(assignee) do
      {:ok, %Assignee{kind: :resident, id: id}} -> {:ok, id}
      _other -> {:error, Error.new(:sunna_queue_invalid, :sunna_work_runs_back_not_a_resident)}
    end
  end

  # Opened again only when running out is what blocked it: another block
  # is a person's, and theirs to clear.
  # The give-back's own reopen, the one way a step blocked out of runs
  # opens again (sunna/work#7).
  defp reopen_spent(household_id, task, %{status: "blocked", reason: reason} = a, note, actor)
       when is_binary(reason) do
    if Rules.out_of_runs?(reason),
      do: Queue.reopen_given_back(household_id, task, a.act_id, note, actor),
      else: :ok
  end

  defp reopen_spent(_household_id, _task, _a, _note, _actor), do: :ok

  @doc """
  The witness skips the free-time wait (sunna#76), with a note: a pass
  begun before now no longer holds the line, and the loop checks at once.
  Any pass begun later holds it again.
  """
  def skip_care_by(resident_id, note, %Actor{} = actor) do
    command = %Commands.SkipCareWait{actor: actor, at: Clock.now(), id: resident_id, note: note}

    with {:ok, _} <- Commands.work_dispatch(command) do
      worker().enqueue_check(resident_id)
      :ok
    end
  end

  @doc """
  Takes up a line a stopped run rested (sunna#109), and checks at once.
  Every run the stop paused is taken up with it (sunna#165): the step
  each one's hold recorded, as its resume event carries it, is queued in
  its own conversation before the check can claim anything new, counting
  no new run; a run with nothing held is carried by its own job or its
  turn's carry-on, which finds its hold not recorded; one whose activity
  left her hands while it was paused ends, as any run does when its
  activity moves.
  """
  def resume_by(resident_id, note, %Actor{} = actor) do
    command = %Commands.ResumeWork{actor: actor, at: Clock.now(), id: resident_id, note: note}

    with {:ok, events} <- Commands.work_dispatch(command) do
      for %Events.ActivityRunResumed{run_id: run_id, held_turn: held} <- events,
          do: take_up(resident_id, run_id, held)

      worker().enqueue_check(resident_id)
      :ok
    end
  end

  # The resume's event decides (sunna#165): the step it carries, spent by
  # it, is queued here; with none, whatever carries the step (its job, or
  # its turn's carry-on) finds its hold not recorded and carries it
  # itself. The run's shown held turn decides nothing.
  defp take_up(resident_id, run_id, held) do
    case live_run(resident_id, run_id) do
      %{household: h, task: task, act: act} = run when is_binary(h) and is_integer(task) ->
        cond do
          not still_hers?(resident_id, h, task, act) ->
            activity_close(resident_id, run_id, act, {:ok, :recorded})

          is_nil(held) ->
            :ok

          true ->
            worker().enqueue_held(resident_id, run_id, run, held)
        end

      _gone ->
        :ok
    end
  end

  @doc """
  Takes up every resident line a stopped run rested among `members`
  (sunna#111): letting the house queue run again is letting them run,
  for the witness, or for a resident her own line. Always `:ok`: a line
  not stopped, or not the actor's to take up, is left as it is.
  """
  def resume_stopped(members, note, %Actor{} = actor) do
    for %{kind: "resident", id: id} <- members,
        actor.kind == :witness or actor.id == id,
        stopped(id) != nil do
      resume_by(id, note || "the house queue runs again", actor)
    end

    :ok
  end

  @doc """
  The run a stop ended, while it rests her line (sunna#109); nil
  otherwise. With it, every stop resting the line, oldest first, and
  every run they paused (sunna#165, brain#167).
  """
  def stopped(resident_id) do
    s = Scope.resident(resident_id, fn -> Store.work_line() end)

    if stopped?(s),
      do: %{
        act: s.stopped_act,
        task: s.stopped_task,
        household: s.stopped_household,
        session_key: s.stopped_key,
        by: s.stopped_by,
        at: s.rested_at,
        stops: Enum.map(s.stops || [], &stop/1),
        paused: for(%{state: :paused} = r <- runs(resident_id), do: r)
      }
  end

  defp stop(stop) do
    %{
      run_id: stop["run_id"],
      key: stop["key"],
      act: stop["act"],
      task: stop["task"],
      household: stop["household"],
      by: stop["by"],
      title: Title.title(stop["household"], stop["task"])
    }
  end

  @doc """
  A stop on a paused run (sunna#165, brain#167): no turn runs in it to
  stop, so the stop ends it here, failed as a stopped run is, joining the
  stops that rest her line. Nothing when the key is no paused run of hers.
  """
  def stop_paused(resident_id, key, by) do
    case live_run_at(resident_id, key) do
      %{state: "paused", run_id: run_id, household: h, task: task, act: act} ->
        activity_carry_on(resident_id, run_id, {h, task, act}, nil, %{stopped: by})

      _not_paused ->
        {:error, Error.new(:sunna_work_not_paused, :sunna_work_stop_not_paused)}
    end
  end

  @doc "Sets her N (sunna#265): the witness's, with a note; refused above the ceiling in force (her household's M when its witness set it, else the platform's default, sunna#179), naming which. The loop checks at once."
  def set_parallel_by(resident_id, runs, note, %Actor{} = actor) do
    {ceiling, of} = ceiling_of(home(resident_id))

    command = %Commands.SetWorkParallel{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      runs: runs,
      ceiling: ceiling,
      ceiling_of: of,
      note: note
    }

    with {:ok, _} <- Commands.work_dispatch(command) do
      worker().enqueue_check(resident_id)
      {:ok, parallel(resident_id)}
    end
  end

  @doc """
  Sets her Claude Code's code and docs caps (sunna#215): the witness's,
  each a whole number from 1 with no ceiling, both at once, with an
  optional note (a blank one says what was set). Raising either readies
  the next waiting steps at once: the line checks now, as it does when
  N changes. Answers her caps as `caps/1` reads them.
  """
  def set_caps_by(resident_id, code, docs, note, %Actor{} = actor) do
    note =
      case note && String.trim(note) do
        blank when blank in [nil, ""] -> "code cap #{code}, docs cap #{docs}"
        given -> given
      end

    command = %Commands.SetClaudeCodeCaps{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      code: code,
      docs: docs,
      note: note
    }

    with {:ok, _} <- Commands.work_dispatch(command) do
      worker().enqueue_check(resident_id)
      {:ok, caps(resident_id)}
    end
  end

  @doc """
  Her Claude Code's read (sunna#215): per class, `code` and `docs`, its
  cap, its count and the steps counted, and the steps waiting for its
  slot in order, each named by its act id (a queue other than her
  household's before it); and `words`, the same in one line, `code: 3
  of 4 (120.8, 123.8, 124.8); docs: 1 of 4 (126.5); waiting for code:
  125.8`. What her `work_list` and Work, beneath her N, show.
  """
  def caps(resident_id) do
    holdings = Queue.coder_holdings(resident_id)
    name = &step_name(resident_id, &1)

    for {class, h} <- holdings, into: %{words: Rules.slots_line(holdings, name)} do
      {class,
       %{
         cap: h.cap,
         count: h.count,
         counted: Enum.map(h.counted, name),
         input: Enum.map(h.input, name),
         waiting: Enum.map(h.waiting, name)
       }}
    end
  end

  # A step as her read names it: its act id, in a queue other than her
  # household's after that queue's space (sunna#163).
  defp step_name(resident_id, %{queue: key, act: act}) do
    case space(resident_id, key) do
      "house" -> act
      other -> "#{other} #{act}"
    end
  end

  @doc "Sets her household's M (sunna#265, #179): a witness of the household's, with a note, within its bounds; nil clears it."
  def set_household_runs(household_id, runs, note, %Actor{} = actor),
    do: Queue.set_household_runs(household_id, runs, note, actor)

  @doc """
  Her N, the ceiling in force on it (her household's M when its witness
  set it, else the platform's default, sunna#179), the platform's default,
  her household's M (nil when unset) and its live runs now (sunna#265).
  """
  def parallel(resident_id) do
    h = home(resident_id)

    n =
      case Scope.resident(resident_id, fn -> Store.work_line() end) do
        %{parallel: n} when is_integer(n) -> n
        _none -> 1
      end

    %{
      n: n,
      ceiling: ceiling(resident_id),
      platform_ceiling: platform_ceiling(),
      m: Queue.state_work_runs(h),
      household_live: household_live(h)
    }
  end

  @doc """
  A household's M and its bounds (sunna#265, #179): M (nil when unset),
  the platform's default (the least M may be, and the ceiling on N while
  M is unset), its resident count (the least M may be too), the most M
  may be, and its live runs now.
  """
  def household_parallel(household_id) do
    %{
      m: Queue.state_work_runs(household_id),
      platform_ceiling: platform_ceiling(),
      residents: length(Queue.household_residents(household_id)),
      house_max: Config.fetch!(:sunna, :work_parallel_runs_house_max),
      household_live: household_live(household_id)
    }
  end

  # The ceiling on her N in force (sunna#179): her household's M when its
  # witness set it, else the platform's default.
  defp ceiling(resident_id), do: resident_id |> home() |> ceiling_of() |> elem(0)

  defp ceiling_of(h) do
    case Queue.state_work_runs(h) do
      m when is_integer(m) -> {m, :house}
      nil -> {platform_ceiling(), :platform}
    end
  end

  defp platform_ceiling, do: Config.fetch!(:sunna, :work_parallel_runs)

  # Her household's id: whose M she is held to.
  defp home(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} -> h
      _none -> nil
    end
  end

  # The household's live runs, across its residents (sunna#265).
  defp household_live(nil), do: 0

  defp household_live(h) do
    ids = for %{kind: "resident", id: id} <- Oneiroi.Gaia.household_members(h), do: id

    if ids == [],
      do: 0,
      else:
        Scope.platform(fn -> length(Store.work_runs_of(ids)) end) +
          Enum.sum(Enum.map(ids, &plugin_live/1))
  end

  # Her plugin steps of tasks with a backlog place, live now: each takes
  # a place as a run of her line's does (sunna/work#9).
  defp plugin_live(resident_id), do: StepRun.counted_live(step_runs().work(resident_id))

  # Her places taken: her line's live runs and her counted plugin runs.
  defp places_taken(resident_id, live), do: length(live) + plugin_live(resident_id)

  @doc """
  The line as both parties read it: what runs, why it rests, and its
  runs; her work in quiet hours, on or held (sunna#173), and while a step
  of a live run is held, the words naming every hold that applies
  (sunna#175), as a rest names them.
  """
  def line(resident_id) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)

    %{
      work_in_quiet_hours: Schedules.work_in_quiet_hours_of(Schedules.settings(resident_id)),
      held: held(resident_id),
      # The last run the check ended rather than she (sunna#100).
      cut: cut(state),
      runs_today: runs_today(resident_id, state),
      runs_a_day: Config.fetch!(:sunna, :work_runs_a_day),
      # Her runs of each activity since it last moved (sunna#101).
      activity_runs:
        Scope.resident(resident_id, fn -> Store.work_activity_runs() end)
        |> Enum.map(fn {act, runs} -> %{act: act, runs: runs} end)
        |> Enum.sort_by(& &1.act),
      runs_an_activity: Config.fetch!(:sunna, :work_runs_an_activity),
      budget: budget(resident_id),
      # Each live run apart (sunna#169), and her N and M (sunna#265).
      runs: runs(resident_id),
      parallel: parallel(resident_id),
      # Her Claude Code's caps and what it holds against each (sunna#215).
      caps: caps(resident_id),
      # The overrun past the cap, as recorded (sunna#166).
      money: %{overrun_nanos: overrun(budget(resident_id))},
      # Her yes to her witness reading her work sessions (sunna/work#3).
      consent: Consent.of(resident_id)
    }
    |> Map.merge(line_state(state))
  end

  defp overrun(%{spent: spent, cap: cap}) when spent > cap, do: spent - cap
  defp overrun(_line), do: 0

  @doc """
  Her live work runs, oldest first (sunna#169): each by its run id and its
  conversation's key, her task session's for a house task (sunna#188),
  with its queue space and task, its activity,
  since when it runs and whether it is running or paused (sunna#165).
  """
  def runs(resident_id) do
    stale = Config.fetch!(:sunna, :work_run_stale_minutes) * 60

    for r <- live_runs(resident_id) do
      space = space(resident_id, r.household)
      page = r.household && r.task && Queue.task(r.household, r.task)

      %{
        run_id: r.run_id,
        key: r.key,
        household: r.household,
        task: r.task,
        act: r.act,
        space: space,
        title: Title.title(r.household, r.task),
        task_title: page && page.task.title,
        since: r.since,
        turn: turn(r.turn),
        state: if(r.state == "paused", do: :paused, else: :running),
        paused_at: r.paused_at,
        # Paused past the stale bound (sunna#165): the run keeps its place,
        # and its stale clock starts again only at the resume.
        stale:
          r.state == "paused" and is_struct(r.paused_at, DateTime) and
            DateTime.diff(Clock.now(), r.paused_at, :second) > stale
      }
    end
  end

  defp turn(nil), do: nil

  defp turn(turn) do
    case Integer.parse(turn) do
      {n, ""} -> n
      _wrap -> nil
    end
  end

  defp live_runs(resident_id), do: Scope.resident(resident_id, fn -> Store.work_runs() end)

  defp live_run(resident_id, run_id),
    do: Enum.find(live_runs(resident_id), &(&1.run_id == run_id))

  @doc "The conversation a live run's turns go to (sunna#188), or nil once it has ended."
  def conversation_of(resident_id, run_id) do
    case live_run(resident_id, run_id) do
      %{key: key} -> key
      nil -> nil
    end
  end

  # A live run named by its run id or by its conversation's key: a task
  # session holds one live run at a time (sunna#163, #188), so a stop
  # that names the conversation names the run in it.
  defp live_run_at(resident_id, id),
    do: live_run(resident_id, id) || Enum.find(live_runs(resident_id), &(&1.key == id))

  @doc """
  A queue key as a run names its space (sunna#163, kumbukumbu#136): `house`
  for her household's queue, `succession:<her slug>-<episode>` for a
  succession workspace's, the key itself for anything else.
  """
  def space(resident_id, key) when is_binary(key) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: ^key} -> "house"
      _other -> succession_space(key)
    end
  end

  def space(_resident_id, key), do: key

  defp succession_space(key) do
    with {:ok, _uuid} <- Ecto.UUID.cast(key),
         %{kind: "succession", episode: episode, resident_id: owner} <-
           Oneiroi.Gaia.workspace(key),
         {:ok, %{slug: slug}} when is_binary(slug) <- AgathosDaimon.fetch(owner) do
      "succession:#{slug}-#{episode}"
    else
      _other -> key
    end
  end

  defp line_state(nil),
    do: %{
      running_since: nil,
      running_act: nil,
      running_task: nil,
      running_key: nil,
      rested: nil,
      rested_at: nil
    }

  defp line_state(state),
    do: %{
      running_since: if(state.running_act, do: state.running_since),
      # The house queue activity running on the line (sunna#86): its id and task.
      running_act: state.running_act,
      running_task: state.running_task,
      # The run's conversation, so a view can ask where its turn is (brain#119).
      running_key: if(state.running_act, do: state.running_key),
      rested: state.rested_reason,
      rested_at: state.rested_at
    }

  # ---- the loop ----

  @doc """
  The check: every live run read for its own edges first, whether or not
  her places are full (sunna#164), each one left behind ended as cut;
  then her free places filled in the one order (sunna#265, #163), each by
  its own claim, passing over an activity whose task has a live run; or,
  with nothing live and nothing claimed, the line rests and says why.
  Nothing while care comes first (the tick and the run's end ask again).
  """
  def check(resident_id) do
    # What needs no agent is done first, whatever her line is doing (sunna#104).
    _ = mechanical(resident_id)
    _ = TurnLease.sweep(resident_id)
    live = live_runs(resident_id)
    leased = TurnLease.leased_runs(resident_id)
    _ = ask_stop(resident_id, live, leased)

    case Enum.filter(live, &left_behind?(&1, leased)) do
      [] -> fill(resident_id, MapSet.new(), [])
      left -> end_stalled(resident_id, left)
    end
  end

  # A run past the stale bound whose turn still holds its lease is never
  # cut (sunna/work#13): its turn is asked to stop, and once the lease is gone
  # a later check cuts the run.
  defp ask_stop(resident_id, live, leased) do
    for run <- live,
        MapSet.member?(leased, run.run_id),
        stalled?(run),
        do: TurnLease.ask_stop(resident_id, run.run_id)
  end

  # Her free places filled, one claim at a time, each claimed run counted
  # before the next is decided. `passed`: activities a racing claim took
  # first, passed over for the next (sunna#163).
  defp fill(resident_id, passed, started) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)
    live = live_runs(resident_id)

    case Rules.work_decision_decide(facts(resident_id, state, live, passed)) do
      {:start, card} ->
        filled(resident_id, card, recheck_and_start(resident_id, card), live, passed, started)

      action ->
        settle(resident_id, action, live, started)
    end
  end

  # One claim's outcome: the next place filled, the activity passed over,
  # or the check settled.
  defp filled(id, _card, {:started, act}, _live, passed, started),
    do: fill(id, passed, started ++ [act])

  defp filled(_id, _card, {:passed, _act} = passed_on, _live, _passed, []), do: passed_on
  defp filled(id, _card, {:passed, _act}, _live, passed, started), do: fill(id, passed, started)

  defp filled(id, card, :next, _live, passed, started),
    do: fill(id, MapSet.put(passed, card.act), started)

  defp filled(id, _card, {:refused, reason}, live, _passed, started),
    do: settle(id, {:rest, reason}, live, started)

  defp filled(_id, _card, other, _live, _passed, []), do: other
  defp filled(_id, _card, _other, _live, _passed, started), do: claimed(started)

  defp claimed([act]), do: {:started, act}
  defp claimed(acts), do: {:started, acts}

  # What the check does when it claims no more: what it claimed, or the
  # line's state. A line with runs live says it runs, never a rest: as
  # one running run did (sunna#86), the rest is for a line with none.
  defp settle(_resident_id, _action, _live, [_ | _] = started), do: claimed(started)
  defp settle(_resident_id, :running, _live, []), do: :running
  defp settle(_resident_id, :stopped, _live, []), do: :stopped

  # Out of runs is blocked (sunna#106; the witness, 2026-11-25: "A task
  # that's out of runs should be blocked"): on the queue, said why, given
  # back on its task; the line goes on to the next.
  defp settle(resident_id, {:block_spent, spent}, _live, []) do
    Enum.each(spent, &block_spent(resident_id, &1))
    worker().enqueue_check(resident_id)
    :blocked_spent
  end

  defp settle(_resident_id, {:rest, _reason}, [_ | _], []), do: :running

  # Said, not silent (sunna#75): a line waiting on care shows why.
  defp settle(resident_id, {:rest, :care}, [], []) do
    _ = rest(resident_id, :care)
    :care
  end

  # Held in her quiet hours (sunna#174): said once, naming every hold.
  defp settle(resident_id, {:rest, {:quiet, _until, _care} = quiet}, [], []) do
    _ = rest(resident_id, quiet)
    :quiet
  end

  # Nothing to run: rested, and a check that rests over a step the
  # house shows as waiting on her recorded as a fault (sunna#224).
  defp settle(resident_id, {:rest, reason}, [], [])
       when reason == :nothing_ready or (is_tuple(reason) and elem(reason, 0) == :held_back) do
    rested = rest(resident_id, reason)
    _ = disagreed(resident_id, reason)
    rested
  end

  defp settle(resident_id, {:rest, reason}, [], []), do: rest(resident_id, reason)

  @doc """
  A check that rested for want of a step to run, with `reason` its rest,
  held against her waiting view (sunna#224): each ready step of her
  coder's the view's first group lists (sunna#191) that is offered (no
  slot wait, #215; its task waiting on none, #144; its backlog entry
  open, #143; no run of hers on its task, #163; not handed off, #117) is
  recorded as the check's disagreement, naming the step and the rest,
  once a step a day in her zone for her witness's bell; a second that
  day is recorded and rings nothing new. It moves nothing. The steps
  recorded, by act.
  """
  @spec disagreed(String.t(), Rest.reason()) :: [String.t()]
  def disagreed(resident_id, reason) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} -> disagreed(resident_id, h, reason)
      _none -> []
    end
  end

  defp disagreed(resident_id, h, reason) do
    coder = Rules.assignee_print(Rules.assignee_coder(resident_id))
    live = live_runs(resident_id)
    day = resident_id |> Schedules.local_now() |> Oneiroi.Sunna.Clock.local_day()

    for c <- Queue.waiting_now(h, her(resident_id)),
        c.assignee == coder and c.view == "ready" and Map.get(c, :handed_off) != true,
        c.order.open and not live_task?(live, h, c.task) do
      :ok =
        Coder.coder_notice(resident_id, "work_check_disagreed", "#{h}:#{c.act}@#{day}", %{
          "household_id" => h,
          "task" => c.task,
          "step" => c.act,
          "rest" => Rest.text(reason),
          "day" => day
        })

      c.act
    end
  end

  # What the check reads for its decision (`WorkDecision`). The line
  # runs her house queue: her ready or active activities in Waiting-on-me
  # order (blocking-most, then oldest ready), each taken at its run's
  # start and run a turn at a time in its own `work` conversation, under
  # the same line, care, budget and cap. One switch for the house
  # (sunna#94): her line claims while the house queue runs. Nothing ready
  # is no reason to stop (sunna#92, #94): the house's work arrives any
  # time, and the tick starts it once it is ready.
  defp facts(resident_id, state, live, passed, only \\ nil) do
    {card, spent, resting} = activities(resident_id, live, passed, only)
    h = home(resident_id)
    m = Queue.state_work_runs(h)

    %{
      left_behind?: false,
      running?: places_taken(resident_id, live) >= places(resident_id, state),
      stopped?: stopped?(state),
      quiet: quiet_words(resident_id),
      care?: care_first?(resident_id),
      house_running?: house_running?(resident_id),
      household_full:
        if(is_integer(m) and household_live(h) + owed(h, resident_id, card) >= m, do: m),
      card: card,
      held: if(is_nil(card), do: held_back(resident_id, live, only)),
      spent: spent,
      resting: resting,
      line: budget(resident_id),
      runs_today: runs_today(resident_id, state),
      cap: Config.fetch!(:sunna, :work_runs_a_day)
    }
  end

  @doc "Her places (sunna#265): her N under the ceiling in force (sunna#179), read for her runner's slots (brain#171)."
  def places_of(resident_id),
    do: places(resident_id, Scope.resident(resident_id, fn -> Store.work_line() end))

  # Her places (sunna#265): her N, never above the ceiling in force, her
  # household's M or the platform's default (sunna#179).
  defp places(resident_id, %{parallel: n}) when is_integer(n), do: min(n, ceiling(resident_id))
  defp places(resident_id, _state), do: min(1, ceiling(resident_id))

  defp waits?({:error, _}), do: true
  defp waits?({:ok, :outlasted}), do: true
  defp waits?(_ok), do: false

  @doc "Whether the tick should ask for a check: a live run left behind, an overlong run whose turn's lease is not yet marked, a mechanical step waiting, or a free place with work of hers ready while the house queue runs."
  def due?(resident_id) do
    leased = TurnLease.leased_runs(resident_id)
    unmarked = TurnLease.unmarked_runs(resident_id)

    Scope.resident(resident_id, fn ->
      state = Store.work_line()
      live = Store.work_runs()

      # A run left behind is asked about whatever else holds (sunna#41,
      # #164): the check is the only place that ends it. So is an overlong
      # run whose turn holds its lease, until the check has marked it
      # (sunna/work#13): the check is the only place that asks it to stop.
      Enum.any?(live, &(left_behind?(&1, leased) or stop_owed?(&1, unmarked))) or
        mechanical_waiting?(resident_id) or
        (house_running?(resident_id) and
           places_taken(resident_id, live) < places(resident_id, state) and
           not stopped?(state) and not household_full?(resident_id) and
           activity_waiting?(resident_id, live))
    end)
  end

  # Read as her claim would read it (sunna#265): a ready session of hers is
  # what her line claims first, so it gives way only to sessions ready
  # before it; with none, every owed place counts.
  defp household_full?(resident_id) do
    h = home(resident_id)

    case Queue.state_work_runs(h) do
      m when is_integer(m) ->
        household_live(h) + owed(h, resident_id, Sessions.first_ready(h, resident_id)) >= m

      nil ->
        false
    end
  end

  # The household's free places owed to ready sessions of other
  # residents, each while her line could claim it (sunna#265): none for a
  # session's own claim, none with M unset.
  defp owed(nil, _resident_id, _card), do: 0

  defp owed(h, resident_id, card),
    do: Sessions.owed(h, resident_id, card, &place_free?/1)

  # Whether her line would claim now: a place free under her own N, the
  # house queue running, no stop, no care first and outside her quiet
  # hours.
  defp place_free?(resident_id) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)

    places_taken(resident_id, live_runs(resident_id)) < places(resident_id, state) and
      not stopped?(state) and
      house_running?(resident_id) and not care_first?(resident_id) and
      is_nil(quiet_words(resident_id))
  end

  # A row kept under the rest's earlier words reads as stopped too
  # (sunna#109, #111): `Rest.stopped?/1`.
  defp stopped?(%{rested_reason: reason}), do: Rest.stopped?(reason)
  defp stopped?(_state), do: false

  # A run whose end was never recorded (sunna#37): its job died (a deploy
  # restart, a crash past its one attempt), so nothing would ever end it
  # and the loop would say it runs forever. Past
  # `SUNNA_WORK_RUN_STALE_MINUTES` the check ends it, and goes on. Its
  # clock starts at its claim, or again at its resume (sunna#164). Only
  # its time not under the run's one hold counts, quiet hours or her free
  # time, whichever held it (sunna#176, #186): the held time its closed
  # holds recorded, and an open hold's time since it began (or since the
  # resume that carried it), are taken off.
  defp stalled?(%{clock_at: %DateTime{} = since} = run) do
    stale = Config.fetch!(:sunna, :work_run_stale_minutes) * 60
    now = Clock.now()
    DateTime.diff(now, since, :second) - held_so_far(run, now) > stale
  end

  defp stalled?(_run), do: false

  defp held_so_far(run, now) do
    closed = Map.get(run, :held_seconds) || 0

    case Map.get(run, :held_since) do
      %DateTime{} = open -> closed + max(DateTime.diff(now, open, :second), 0)
      nil -> closed
    end
  end

  # A run the check ends rather than waits on: stalled past the bound
  # (#37), or no job left to carry it (#70, #100). A paused run is never
  # left behind (sunna#164, #165): it waits for the resume. Nor is a run
  # whose turn holds its step's lease (sunna/work#13), whatever its job rows
  # say: a node cut off but alive may still be running it.
  defp left_behind?(%{state: "paused"}, _leased), do: false

  defp left_behind?(run, leased),
    do: not MapSet.member?(leased, run.run_id) and (stalled?(run) or dead?(run))

  # A live, unpaused run past the stale bound whose turn's lease the check
  # has not yet marked (sunna/work#13): the check is owed, to ask it to stop.
  defp stop_owed?(%{state: "paused"}, _unmarked), do: false
  defp stop_owed?(run, unmarked), do: MapSet.member?(unmarked, run.run_id) and stalled?(run)

  # A run with no job left to carry it (sunna#70): a restart killed its
  # turn mid-call, and a work job has one attempt, so nothing will end
  # it before the stale bound, three hours on (2026-11-18: item #60, its
  # first turn killed by a deploy a minute after it started). Every live
  # run has a turn, a wrap or a snoozed one waiting or executing; past a
  # short grace for the start's own enqueue, none means the run is gone,
  # and the check ends it so its activity runs again.
  @dead_grace 120
  defp dead?(%{run_id: run_id, clock_at: %DateTime{} = since} = run) when is_binary(run_id) do
    DateTime.diff(Clock.now(), since, :second) > @dead_grace and
      not Enum.any?(run_attempts(run.resident_id, run), &carrying?/1)
  end

  defp dead?(_run), do: false

  @doc """
  The work jobs of a live run, newest first, each its state and when last
  attempted: by its run id (sunna#188, a task session's runs share its
  conversation), and for a run from before task sessions, whose run id is
  its conversation's key, the jobs that named the key alone.
  """
  def run_attempts(resident_id, %{run_id: run_id, key: key}) do
    Scope.resident(resident_id, fn ->
      by_run = Jobs.attempts(worker(), %{"run_id" => run_id})

      if key == run_id,
        do: by_run ++ Jobs.attempts(worker(), %{"session_key" => key}),
        else: by_run
    end)
  end

  # A job that can still carry the run: waiting, or executing since
  # recently. One executing longer than any turn takes was left so by a
  # node that died without stopping (sunna#100): a deploy's stop marks
  # its killed job discarded, a crash leaves it executing until Lifeline
  # nine hours on, and the run with it.
  defp carrying?({state, _at}) when state in ~w(available scheduled retryable), do: true

  defp carrying?({"executing", %DateTime{} = at}),
    do:
      DateTime.diff(Clock.now(), at, :second) <=
        Config.fetch!(:sunna, :work_job_orphaned_minutes) * 60

  defp carrying?({"executing", nil}), do: true
  defp carrying?(_done), do: false

  # Each run left behind ended as cut, by its run id, touching no other
  # (sunna#164). Checks again only when an end was recorded: a record
  # that ends nothing must not be asked about forever.
  defp end_stalled(resident_id, left) do
    ended =
      for run <- left do
        Commands.work_dispatch(%Commands.EndActivityRun{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          run_id: run.run_id,
          act: run.act,
          cut: true,
          # The last started turn this judgment saw (sunna/work#13): one
          # started since refuses the cut.
          seen_turn: run.turn,
          touched: touched?(resident_id, run),
          failure: "its turn ended without finishing the run (a restart or a crash)"
        })
      end

    case Enum.find(ended, &(not match?({:ok, _}, &1))) do
      nil ->
        if Enum.any?(ended, &match?({:ok, [_ | _]}, &1)),
          do: worker().enqueue_check(resident_id)

        :stalled

      failed ->
        failed
    end
  end

  # ---- the house queue's activities (sunna#86) ----

  # A document already in the house needs no sharing (the witness,
  # 2026-11-23: a doc that starts in the house): her optional share step
  # on a house document passes itself, said so, and the line looks again.
  # ---- mechanical activities (sunna#104) ----

  # A step that needs no agent is done by the platform the moment it is
  # hers and ready (the witness, 2026-11-25: "promoting from a resident
  # workspace to a house workspace shouldn't need an agent, it could just
  # happen"; and "for mechanical steps like promote doc, it shouldn't need
  # to wait on a resident being free", sunna#107): a promote-to-house of
  # her own document in what is open, through the wake port, as hers,
  # whatever her line is doing; one of a house
  # document passes itself (sunna#95); one whose document is a template
  # slot nobody has filled waits for it. One the platform cannot do is
  # blocked, the library's refusal its reason, for a person to fix and
  # reopen; never handed to her line.
  defp mechanical(resident_id) do
    if house_running?(resident_id),
      do: resident_id |> mechanical_cards() |> Enum.map(&mechanically(resident_id, &1)),
      else: []
  end

  defp mechanical_waiting?(resident_id),
    do: house_running?(resident_id) and mechanical_cards(resident_id) != []

  defp mechanical_cards(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} ->
        # Active too: one taken for her line before this (a refusal then
        # handed it to her run) is the platform's again, unless her line
        # is running it now. What is open, in the one order (sunna#264,
        # #143): the backlog decides what moves, a mechanical step as
        # much as any (the witness, 2026-11-25: "I don't want to promote
        # regardless of batch").
        h
        |> Queue.activities(%{who: her(resident_id), views: ["ready", "active"]})
        # A task waiting on another is promoted by nothing (sunna/queue#56).
        |> Enum.filter(&(Rules.plugins_close(&1) == :promotion and &1.task_waits == []))
        |> Enum.reject(&(slot?(&1.artifact) or &1.act in running_acts(resident_id, h)))
        |> Queue.queue_order()
        |> Map.fetch!(:scheduled)
        |> Enum.map(&Map.put(&1, :household, h))

      _none ->
        []
    end
  end

  # One on a workspace's citation is the one decision's (sunna#214): a
  # house document passes itself (sunna#95), a house copy is skipped,
  # refreshed or blocked; one on her own document is promoted as before.
  # Its task's waits read again before any copy is made or refreshed
  # (sunna/queue#56): a wait set since holds it; her own promote by hand
  # stays hers.
  defp mechanically(resident_id, card) do
    if Queue.waits_on(card.household, card.task) == [] do
      case decided(resident_id, card) do
        :own -> promote_own(resident_id, card)
        done -> done
      end
    else
      :waits
    end
  end

  defp promote_own(resident_id, card) do
    port = Config.fetch!(:sunna, :wake)

    result =
      if function_exported?(port, :promote_activity, 4),
        do: port.promote_activity(resident_id, card.household, card.task, card.act),
        else: :no_port

    case result do
      :ok ->
        :ok

      refused ->
        _ =
          Queue.block(
            card.household,
            card.task,
            card.act,
            "the platform could not promote it: #{refused_words(refused)}; fix it and reopen it",
            nil,
            Actor.new(:resident, resident_id)
          )

        :blocked
    end
  end

  defp running_acts(resident_id, h),
    do: for(%{household: ^h, act: act} <- live_runs(resident_id), do: act)

  defp slot?("slot:" <> _), do: true
  defp slot?(_artifact), do: false

  # What failed named first (sunna#130), then the rule.
  defp refused_words({:error, %{meaning: meaning} = e}) when is_binary(meaning) do
    case named(e) do
      named when is_binary(named) -> "#{named} (#{meaning})"
      _unnamed -> meaning
    end
  end

  defp refused_words(:no_port), do: "this deployment has no promotion port"
  defp refused_words(other), do: inspect(other)

  defp named(%{details: details}) when is_list(details), do: Keyword.get(details, :named)
  defp named(_e), do: nil

  # Her line's door makes the same decision as the platform's (sunna#214):
  # what it skips, refreshes or blocks is passed, and the line looks
  # again; one not hers to move, or on her own document, is started as
  # before.
  defp recheck_and_start(resident_id, card) do
    with %{} = fresh <-
           Enum.find(
             Queue.activities(card.household, %{task: card.task}),
             &(&1.act == card.act)
           ),
         nil <- Rules.work_decision_step_hold(fresh),
         true <- line_runs?(resident_id, fresh) and not settling?(fresh),
         true <- Queue.state_running?(card.household),
         false <- live_task?(live_runs(resident_id), card.household, card.task) do
      start_or_pass(resident_id, Map.put(fresh, :household, card.household))
    else
      _held -> :next
    end
  end

  # A step its plugin closes by the promotion (sunna/queue#27). A
  # plugin's own step of hers (influencer's pass, a check-in opened by
  # hand) is started with its plugin's one run order (sunna/work#10), the
  # same whoever starts it; her line only chooses when (sunna/work#9).
  defp start_or_pass(resident_id, card) do
    if plugin_run?(card),
      do: start_plugin_step(card),
      else: start_or_promote(resident_id, card)
  end

  defp start_plugin_step(card) do
    case step_runs().start_from_line(card.household, card.task, card.act) do
      :ok -> {:started, card.act}
      _not_started -> :next
    end
  end

  # Named at the call: the step runs read this module for a built-in's
  # note, so an alias here would be a cycle `mix xref graph --format
  # cycles` counts.
  defp step_runs, do: :"Elixir.Oneiroi.Sunna.Work.StepRuns"

  defp start_or_promote(resident_id, card) do
    with :promotion <- Rules.plugins_close(card),
         :ok <- decided(resident_id, card) do
      worker().enqueue_check(resident_id)
      {:passed, card.act}
    else
      _own_or_not_hers -> start_activity(resident_id, card)
    end
  end

  # A step the platform settles is not run (sunna#161): its plugin's close
  # rule says so (sunna/queue#27). A plugin's own step of hers that its
  # run ends is hers to start while it is ready; once taken, its run is
  # its plugin's, never a line's run (sunna/work#9).
  defp not_run?(card) do
    if plugin_run?(card),
      do: not (card.view == "ready" or step_run_cut?(card)),
      else: Rules.plugins_close(card) == :platform
  end

  # Taken, its last run cut before it reached her: retried by a new claim
  # (sunna/work#10).
  defp step_run_cut?(card) do
    case Rules.assignee_resident_id(card.assignee) do
      nil ->
        false

      id ->
        h = Map.get(card, :household) || home(id)
        match?(%{state: "cut"}, h && step_runs().latest(id, h, card.act))
    end
  end

  # A step of an activity plugin other than the queue's own, run by turns
  # of hers (sunna/queue#43): the plugin's run order starts it.
  defp plugin_run?(card) do
    case Rules.plugins_resolve(card) do
      %{plugin: unit, run: %{turns_to: to}} when unit != "queue" -> to != :platform
      _builtin_or_none -> false
    end
  end

  # sunna#214's one decision, asked through the wake port as the holder,
  # and done: `:own` for her own document (each door's own path), `:ok`
  # once the step is skipped, refreshed or blocked, `:not_hers` when the
  # queue refused the move.
  defp decided(resident_id, %{artifact: artifact} = card) when is_binary(artifact) do
    if workspace_citation?(artifact),
      do: act_on(resident_id, card, decision(resident_id, card)),
      else: :own
  end

  defp decided(_resident_id, _card), do: :own

  defp workspace_citation?(artifact),
    do: String.starts_with?(artifact, "house/") or String.starts_with?(artifact, "succession/")

  defp decision(resident_id, card) do
    port = Config.fetch!(:sunna, :wake)

    cond do
      function_exported?(port, :promote_decision, 4) ->
        port.promote_decision(resident_id, card.household, card.task, card.act)

      # With no port, a house document still passes itself (sunna#95);
      # a copy, which only the decision can prove, waits blocked.
      not String.contains?(card.artifact, ":doc/shared/") ->
        {:house_document, "the document is already in the house; nothing to share"}

      true ->
        {:block, refused_words(:no_port)}
    end
  end

  defp act_on(_resident_id, _card, :own), do: :own

  defp act_on(resident_id, card, {skip, note}) when skip in [:skip, :house_document],
    do: moved(Queue.skip(card.household, card.task, card.act, note, her_actor(resident_id)))

  defp act_on(resident_id, card, {:block, note}), do: block(resident_id, card, note)

  defp act_on(resident_id, card, {:refresh, refresh}) do
    port = Config.fetch!(:sunna, :wake)

    case port.promote_refresh(resident_id, card.household, card.task, card.act, refresh) do
      :ok ->
        :ok

      {:block, note} ->
        block(resident_id, card, note)

      refused ->
        block(
          resident_id,
          card,
          "the platform could not promote it: #{refused_words(refused)}; fix it and reopen it"
        )
    end
  end

  defp block(resident_id, card, note),
    do: moved(Queue.block(card.household, card.task, card.act, note, nil, her_actor(resident_id)))

  defp moved(:ok), do: :ok
  defp moved(_refused), do: :not_hers

  defp her_actor(resident_id), do: Actor.new(:resident, resident_id)

  # Past its retries (sunna#172): how many times the platform failed it,
  # and the last failure's words; nil while it has retries left.
  defp failed_out(failures, act, retries) do
    case Map.get(failures, act) do
      {n, words} when n > retries -> {n, words}
      _left -> nil
    end
  end

  # The platform failed its runs past the retries (sunna#172): blocked,
  # the failure named, for a person to reopen once it is fixed; a reopen
  # starts its count over.
  defp block_spent(resident_id, %{failed: {n, words}} = card) do
    Queue.block(
      card.household,
      card.task,
      card.act,
      "the platform failed #{n} runs of this before any reached its holder (#{n - 1} retries): #{words || "no failure recorded"}. Reopen it once that is fixed",
      nil,
      Actor.new(:resident, resident_id)
    )
  end

  defp block_spent(resident_id, card) do
    bound = Config.fetch!(:sunna, :work_runs_an_activity)

    Queue.block(
      card.household,
      card.task,
      card.act,
      "#{Rules.out_of_runs()}: #{bound} runs with nothing moving; your witness gives them back on its task",
      nil,
      Actor.new(:resident, resident_id)
    )
  end

  defp house_running?(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} -> Queue.state_running?(h)
      _none -> false
    end
  end

  defp activity_waiting?(resident_id, live),
    do: not is_nil(elem(activities(resident_id, live, MapSet.new()), 0))

  # Her first ready or active activity with runs left (sunna#101) whose
  # task has no live run of hers (sunna#163), and the ones passed by for
  # having had their runs with nothing moving. A task is its queue's key
  # and its number: a house task and a succession workspace's task of one
  # number are two tasks. `passed`: activities a racing claim took.
  defp activities(resident_id, live, passed, only \\ nil) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} ->
        bound = Config.fetch!(:sunna, :work_runs_an_activity)
        retries = Config.fetch!(:sunna, :work_run_retries)

        {runs, failures} =
          Scope.resident(resident_id, fn ->
            {Store.work_activity_runs(), Store.work_activity_failures()}
          end)

        # Hers, and her Claude Code's waiting on her handoff (sunna#117),
        # in the one order (sunna#265): open entries only, a step of hers
        # already active in a closed one after them (the queue drains), a
        # step of a task waiting on another never offered (sunna#144).
        cards =
          Queue.activities(h, %{
            who: [her(resident_id), Rules.assignee_print(Rules.assignee_coder(resident_id))],
            views: ["ready", "active"]
          })

        # A release is the platform's to settle (sunna#161): it is not
        # run; nor a review approved and awaiting its merge (sunna#171), which
        # the platform settles too.
        # A step resting on its own open questions (sunna#225) is in
        # the order's waiting group, offered to no line: kept apart, for
        # the rest's words.
        order =
          cards
          |> Enum.reject(&(not_run?(&1) or settling?(&1)))
          |> Enum.filter(&(of_task?(&1, only) and line_runs?(resident_id, &1)))
          |> Enum.reject(&(live_task?(live, h, &1.task) or MapSet.member?(passed, &1.act)))
          |> sessions_switched(resident_id)
          |> Queue.queue_order()

        # Her coder's steps of tasks with no backlog place (sunna/coder#4):
        # offered for her handoff ahead of every backlog step, after a
        # ready session step of hers, each held by what holds any step
        # besides the backlog (questions, a task's wait, a slot).
        scheduled_handoffs =
          for c <- order.not_scheduled,
              Map.get(c, :scheduled_checkin) == true,
              handoff?(resident_id, c),
              is_nil(Rules.work_decision_step_hold(Map.drop(c, [:scheduled_checkin, :order]))),
              do: c

        {spent, left} =
          order.scheduled
          |> handoffs_first(resident_id, scheduled_handoffs)
          |> Enum.map(&Map.put(&1, :failed, failed_out(failures, &1.act, retries)))
          |> Enum.split_with(&(Map.get(runs, &1.act, 0) >= bound or &1.failed != nil))

        card = List.first(left)

        {card && Map.put(card, :household, h), Enum.map(spent, &Map.put(&1, :household, h)),
         Enum.filter(order.waiting, &Queue.resting?/1)}

      _none ->
        {nil, [], []}
    end
  end

  # What holds her ready steps back (sunna#94, task #181): of hers and
  # her coder's steps ready in their tasks' open layers and offered to
  # her line, those only held back, in the one order (sunna#265): a run
  # of hers going on its task (#163), then a closed backlog entry (#143),
  # then a task's wait (#144) or a coder class's slot (#215). The first,
  # and how many more; nil when none is.
  defp held_back(resident_id, live, only) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} ->
        order =
          h
          |> Queue.activities(%{
            who: [her(resident_id), Rules.assignee_print(Rules.assignee_coder(resident_id))],
            views: ["ready"]
          })
          |> Enum.reject(&(not_run?(&1) or settling?(&1)))
          |> Enum.filter(&(of_task?(&1, only) and line_runs?(resident_id, &1)))
          |> sessions_switched(resident_id)
          |> Queue.queue_order()

        running = for c <- order.scheduled, live_task?(live, h, c.task), do: {:live_run, c.act}
        closed = for c <- order.not_scheduled, do: {:closed, c.act}

        waiting =
          order.waiting
          |> Enum.reject(&Queue.resting?/1)
          |> Enum.map(&Rules.work_decision_step_hold/1)

        case running ++ closed ++ waiting do
          [] -> nil
          [first | rest] -> {first, length(rest)}
        end

      _none ->
        nil
    end
  end

  # Her coder's handoffs before her own steps (sunna#265, amended
  # 2026-12-15): a handoff is one short turn that starts work on another
  # worker, so it never waits behind her own runs; each part keeps the
  # one order within it.
  # A ready delegated session of hers comes before both (sunna#265).
  defp handoffs_first(cards, resident_id, scheduled_handoffs) do
    {sessions, rest} =
      Enum.split_with(cards, &(Map.get(&1, :session) == true and &1.view == "ready"))

    {handoffs, hers} = Enum.split_with(rest, &handoff?(resident_id, &1))
    sessions ++ scheduled_handoffs ++ handoffs ++ hers
  end

  # While her agreement has delegated sessions off, no session step of
  # hers is claimed (agathos-daimon#75, sunna#267).
  defp sessions_switched(cards, resident_id) do
    if Enum.any?(cards, &(Map.get(&1, :session) == true)) and not Sessions.on?(resident_id),
      do: Enum.reject(cards, &(Map.get(&1, :session) == true)),
      else: cards
  end

  @doc """
  A delegated session's live run ended by the platform (sunna#267): at
  the switch moving off, after its step was blocked; no stop, no actor,
  her line not rested and her other runs not paused.
  """
  def end_session_run(resident_id, run_id, act),
    do: activity_close(resident_id, run_id, act, {:ok, :recorded})

  # Every task's, or the one task's a post wakes her on (sunna#189).
  defp of_task?(_card, nil), do: true
  defp of_task?(card, only), do: card.task == only

  defp line_runs?(resident_id, card),
    do: card.assignee == her(resident_id) or handoff?(resident_id, card)

  @doc """
  The step her line's check would start next, of every task (sunna#265,
  sunna/coder#4), or nil.
  """
  def next_card(resident_id) do
    {card, _spent, _resting} = activities(resident_id, [], MapSet.new())
    card
  end

  @doc """
  Her step on one task of her household's queue her line would run now
  (sunna#189): the first of hers, or her Claude Code's waiting on her
  handoff, ready or active, with runs left; nil when none.
  """
  def task_card(resident_id, task) do
    {card, _spent, _resting} = activities(resident_id, [], MapSet.new(), task)
    card
  end

  @doc """
  A run of her task session started now for a post that wakes her
  (sunna#189, the witness's answer to 50.15): her step on the task, read
  as the check reads it and claimed as the check claims it, so it counts
  against her line's claim, her N and her household's M, the day's runs
  and the activity's, and waits on every hold the check waits on. Not
  started, it says why: `{:held, action}`, the check's own action; the
  post waits in her task session for her next run of it.
  """
  def start_for_task(resident_id, h, task) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)
    live = live_runs(resident_id)

    if live_task?(live, h, task) do
      {:held, :running}
    else
      case Rules.work_decision_decide(facts(resident_id, state, live, MapSet.new(), task)) do
        {:start, card} -> start_or_pass(resident_id, card)
        action -> {:held, action}
      end
    end
  end

  @doc "Her live run on a task (sunna#163: a task has one), or nil."
  def task_run(resident_id, h, task),
    do: Enum.find(live_runs(resident_id), &(&1.household == h and &1.task == task))

  defp live_task?(live, h, task), do: Enum.any?(live, &(&1.household == h and &1.task == task))

  # The work session named for what proc'd it (sunna#109): the task by
  # number and title, and the activity, in the Sessions list.
  defp run_label(card),
    do: "##{card.task} #{card.task_title} · #{card.name || card.type}"

  # A run's claim (sunna#265, #163): her ready activity taken, the
  # conversation it runs in found or opened, then one claim on her stream
  # naming its run id and that conversation's key. A house task runs in
  # her one session for it (sunna#188), each run a fresh run id; a
  # succession workspace's queue keeps its own runs, a conversation each,
  # the run id its key. A claim a racing check beat to the activity or
  # its task goes on to the next candidate; one refused for her places,
  # her household's or the day's rests the check.
  defp start_activity(resident_id, card) do
    her = Actor.new(:resident, resident_id)

    with {:ok, row} <- resident(resident_id),
         :ok <- unwaited(card),
         :ok <- taken(card, her),
         {:ok, run_id, key} <- conversation(resident_id, row, card),
         {:ok, [_started]} <- claim(resident_id, card, run_id, key) do
      worker().enqueue_activity(resident_id, run_id, card, 1)
      {:started, card.act}
    else
      {:error, %{kind: kind}}
      when kind in [:sunna_work_claim_activity_live, :sunna_work_claim_task_live] ->
        :next

      {:error, %{kind: :sunna_work_claim_runs_full}} ->
        :running

      # A wait landed since the check read the card (sunna/queue#56):
      # claimed for nothing; the line goes on to the next.
      :waits ->
        :next

      {:error, %{kind: :sunna_work_claim_household_full} = e} ->
        {:refused, {:household_full, Keyword.get(e.details, :household_max)}}

      {:error, %{kind: :sunna_work_claim_day_spent}} ->
        {:refused, {:runs_spent, Config.fetch!(:sunna, :work_runs_a_day)}}

      other ->
        other
    end
  end

  # The claim, with her household's live runs counted under its lock when
  # its witness set its M (sunna#265, #179, D3): a transaction-scoped advisory lock
  # on the household, so two residents' claims for its last place take
  # turns, and the second counts the first's run, which the strong
  # projection has written before the first's dispatch returns. With M
  # unset, nothing is counted and nothing is locked.
  defp claim(resident_id, card, run_id, key) do
    h = home(resident_id)

    command = %Commands.StartActivityRun{
      actor: @actor,
      at: Clock.now(),
      id: resident_id,
      run_id: run_id,
      household: card.household,
      task: card.task,
      act: card.act,
      session_key: key,
      day: Oneiroi.Sunna.Clock.local_day(Schedules.local_now(resident_id)),
      ceiling: ceiling(resident_id),
      day_cap: Config.fetch!(:sunna, :work_runs_a_day)
    }

    case Queue.state_work_runs(h) do
      m when is_integer(m) ->
        Scope.platform(fn ->
          :ok = Store.lock_household(h)

          # The places owed to ready sessions count as taken for any
          # other claim (sunna#265), read under the same lock.
          Commands.work_dispatch(%{
            command
            | household_max: m,
              household_live: household_live(h) + owed(h, resident_id, card)
          })
        end)

      nil ->
        Commands.work_dispatch(command)
    end
  end

  # The conversation a run goes in, and its run id (sunna#188): for her
  # household's queue, her open session for the task, opened at her first
  # step on it, and a fresh run id; for any other queue, a conversation of
  # its own whose key is the run id.
  defp conversation(resident_id, row, card) do
    if card.household == home(resident_id) do
      with {:ok, key} <- task_session(resident_id, row, card),
           do: {:ok, Ecto.UUID.generate(), key}
    else
      with {:ok, key} <- open_conversation(resident_id, row, card), do: {:ok, key, key}
    end
  end

  @doc """
  Her open work session for a task of her household's queue (sunna#188),
  opened now at `card`'s step when she has none: `{:ok, key}`. Two
  racing opens keep one session, the second taking the first's key.
  """
  def task_session(resident_id, row, card) do
    case open_session(resident_id, card.household, card.task) do
      %{session_key: key} ->
        {:ok, key}

      nil ->
        # Private to her witness unless her yes came first (sunna/work#3).
        private = not Consent.reads?(resident_id, Clock.now())

        with {:ok, key} <- open_conversation(resident_id, row, card, private: private) do
          command = %Commands.OpenWorkSession{
            actor: @actor,
            at: Clock.now(),
            id: resident_id,
            session_key: key,
            space: card.household,
            task: card.task,
            act: card.act
          }

          command |> Commands.work_dispatch() |> session_opened(key)
        end
    end
  end

  # Opened, or a racing run opened hers first: the key it holds.
  defp session_opened({:ok, _}, key), do: {:ok, key}

  defp session_opened({:error, %{kind: :sunna_work_session_open} = e}, _key),
    do: {:ok, Keyword.fetch!(e.details, :session_key)}

  defp session_opened(failed, _key), do: failed

  @doc """
  Her work session for a task she is on with no step of hers to open it
  at (sunna/work#3, "One session"): a round, a mention or her witness's
  message first reaching her there. Her open one if she has one, else
  opened now: `{:ok, key}`. Two racing opens keep one session.
  """
  def task_session_for(resident_id, h, task, title) do
    with {:ok, row} <- resident(resident_id) do
      card = %{
        household: h,
        task: task,
        act: nil,
        task_title: title,
        name: "conversation",
        type: "conversation"
      }

      task_session(resident_id, row, card)
    end
  end

  @doc """
  What holds a conversation turn of her task session (a round's or a
  mention's, sunna/work#5) as work is held: the witness's stop resting
  her line, her quiet hours, her free time, and her work line spent.
  Nil when nothing does; else the seconds to wait, the job waiting and
  nothing lost.
  """
  def conversation_hold(resident_id) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)
    quiet = Schedules.quiet_hold_until(resident_id)

    cond do
      stopped?(state) -> @care_wait
      quiet -> wait(quiet)
      care_first?(resident_id) -> @care_wait
      allowance(resident_id) == :spent -> @care_wait
      true -> nil
    end
  end

  @doc """
  The seconds a turn in her session waits while a turn runs or waits
  there (sunna#193), or nil when it is free.
  """
  def session_busy(resident_id, key), do: busy_wait(resident_id, key)

  @doc "Her open work session for a task (sunna#188), or nil."
  def open_session(resident_id, space, task),
    do: Scope.resident(resident_id, fn -> Store.work_session(space, task) end)

  # Her work conversation, titled for its task (kumbukumbu#136); a house
  # task's private to her witness until her yes (sunna/work#3).
  defp open_conversation(resident_id, row, card, opts \\ []),
    do:
      Kumbukumbu.open_session(
        resident_id,
        "work",
        "brain",
        List.wrap(row.account_id),
        @actor,
        label: run_label(card),
        work: Title.session_work(card),
        private: Keyword.get(opts, :private, false)
      )

  # The task's waits read as the claim acts, never as the card read them
  # (sunna/queue#56): a ready step of a task set waiting since, and her
  # coder's handoff of one, are claimed for nothing.
  defp unwaited(%{view: "ready"} = card) do
    if Queue.waits_on(card.household, card.task) == [], do: :ok, else: :waits
  end

  defp unwaited(_card), do: :ok

  # A ready activity is hers once her run starts; an active one already is.
  # Her Claude Code's is handed off, never taken (sunna#117). The line's
  # take is refused by the task itself when a wait landed between this
  # read and the take (sunna/queue#56).
  defp taken(%{view: "active"}, _her), do: :ok

  defp taken(card, her) do
    case Rules.assignee_parse(card.assignee) do
      {:ok, %Assignee{kind: :coder}} ->
        :ok

      _other ->
        line_take(card, her)
    end
  end

  defp line_take(card, her) do
    case Queue.take(card.household, card.task, card.act, her, line: true) do
      {:error, %{details: details}} = refused ->
        if Keyword.get(details, :waits) == true, do: :waits, else: refused

      other ->
        other
    end
  end

  @doc """
  Turn `n` of an activity's run (sunna#86): the first opens on the
  activity, its task and what came before it; the rest carry on. The run
  ends as soon as the activity is no longer hers to work (she finished,
  skipped, blocked or failed it, or it went to someone else); spent
  turns or money bring the closing turn. It acts only while its run, by
  its run id (its conversation's key), is live (sunna#163). Whether it is
  paused is never read: the turn's hold is its pause check, and its
  answer decides (sunna#165): recorded, the resume carries the turn;
  not, the turn goes on here.
  """
  def activity_turn(resident_id, id, h, task, act, n) do
    case live_run_at(resident_id, id) do
      %{act: ^act, run_id: run_id, key: key} ->
        case hold(resident_id, run_id, n) do
          :not_held -> turn(resident_id, {run_id, key}, {h, task, act}, n)
          # This turn began already (sunna/work#13): read how it stands.
          :started -> activity_carry_on(resident_id, run_id, {h, task, act}, n, :outlasted)
          held_or_failed -> held_or_failed
        end

      _ended ->
        :ok
    end
  end

  # Each turn reads what is left of the work line at its start (sunna#166):
  # with nothing left, the run goes to its closing turn on the planning line.
  # The run's turn goes to its conversation (`key`, her task session's
  # for a house task, sunna#188); everything else names the run.
  defp turn(resident_id, {run_id, key}, {h, task, act}, n) do
    with nil <- hold_wait(resident_id, run_id, act),
         nil <- busy_wait(resident_id, key),
         true <- still_hers?(resident_id, h, task, act) || :moved,
         {:ok, left} <- allowance(resident_id),
         true <- n <= Config.fetch!(:sunna, :work_turns),
         :ok <- session_turn({h, task, act}, run_id, n),
         {note, recall} = activity_note(resident_id, {run_id, key}, {h, task, act}, n, left),
         {:ok, result} <-
           wake(
             resident_id,
             key,
             note,
             :work,
             Queue.activity_surface_additions(h, act),
             run_refs({h, task, act}, run_id, n, resident_id),
             recall
           ) do
      activity_carry_on(resident_id, run_id, {h, task, act}, n, result)
    else
      wait when is_integer(wait) ->
        {:snooze, wait}

      # Moved out of her hands while the turn waited (sunna#193): blocked,
      # decided, finished or handed on. The run ends without waking her
      # again to carry on work that is no longer hers.
      :moved ->
        activity_close(resident_id, run_id, act, {:ok, :recorded})

      # Outlasted (brain#97): its own result (sunna#210), carried on as
      # spent rounds are.
      {:error, %{kind: :brain_wake_outlasted}} ->
        activity_carry_on(resident_id, run_id, {h, task, act}, n, :outlasted)

      # Refused at its start, or busy (sunna/work#13): put off, or nothing
      # left to carry; a turn that began already is read as outlasted.
      {:error, %{kind: kind}} when kind in @put_off ->
        {:snooze, @busy_wait}

      {:error, %{kind: kind}} when kind in @nothing_left ->
        :ok

      {:error, %{kind: :sunna_work_turn_paused}} ->
        reheld(resident_id, run_id, n)

      {:error, %{kind: :sunna_work_turn_started}} ->
        activity_carry_on(resident_id, run_id, {h, task, act}, n, :outlasted)

      {:error, _} = failed ->
        activity_close(resident_id, run_id, act, failed)

      :out_of_turns ->
        out_of_turns(resident_id, run_id, {h, task, act})

      _spent ->
        worker().enqueue_activity_wrap(resident_id, run_id, h, task, act)
    end
  end

  # A delegated session's turn counted against its total ceiling, its
  # closing turn included (sunna#267); any other step's turn is no count.
  defp session_turn({h, task, act}, run_id, n) do
    case Sessions.count_turn(h, task, act, run_id, n) do
      :not_session -> :ok
      other -> other
    end
  end

  # At the ceiling the platform blocks the step, out of turns, and ends
  # the run with no further turn (sunna#267).
  defp out_of_turns(resident_id, run_id, {h, task, act}) do
    _ = Sessions.block_out_of_turns(h, task, act)
    activity_close(resident_id, run_id, act, {:ok, :recorded})
  end

  # A run's turn's wake refs: its task, step and space, and the run and
  # turn the session starts it under (sunna/work#13), with the step's queue.
  defp run_refs({h, task, act}, run_id, turn, resident_id),
    do: %{
      task: task,
      act: act,
      space: space(resident_id, h),
      work_run: run_id,
      work_turn: turn,
      work_household: h
    }

  @doc false
  # The loop's holder check, for the session's start (sunna/work#13).
  def hers?(resident_id, h, task, act), do: still_hers?(resident_id, h, task, act)

  @doc false
  # A start refused because the step left her hands (sunna/work#13): the run
  # ends as moved, and the next check is asked for.
  def end_moved(resident_id, run_id, act),
    do: activity_close(resident_id, run_id, act, {:ok, :recorded})

  # Why a turn ended (sunna#210): its own result, whatever comes next.
  defp turn_cause(:outlasted), do: "outlasted"
  defp turn_cause(%{rounds_spent: true}), do: "rounds_spent"
  defp turn_cause(_other), do: "other"

  # A run's turn ended, and why (sunna#210), before its next step is
  # chosen: the continuing note's cause anchor.
  defp turn_ended(resident_id, key, turn, cause),
    do:
      Commands.work_dispatch(%Commands.EndActivityRunTurn{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        run_id: key,
        turn: turn,
        cause: cause
      })

  # A step's pause check, which is its hold (sunna#165), her stream's
  # answer deciding who carries the step: `:ok` when it recorded the hold,
  # the run paused, and the resume will carry it; `:not_held` when the run
  # is running, and the caller carries it as a running run's; `:ok` too
  # when the run has ended, and nothing carries it.
  defp hold(resident_id, key, turn) do
    case Commands.work_dispatch(%Commands.HoldActivityRun{
           actor: @actor,
           at: Clock.now(),
           id: resident_id,
           run_id: key,
           turn: turn
         }) do
      {:ok, [%Events.ActivityRunHeld{} | _]} -> :ok
      {:ok, []} -> :not_held
      {:error, %{kind: :sunna_work_run_ended}} -> :ok
      # The turn began already (sunna/work#13): no hold is recorded for it.
      {:error, %{kind: :sunna_work_turn_started}} -> :started
      {:error, _} = failed -> failed
    end
  end

  # A stopped run (brain#61, sunna#109, #165): the run ends, who stopped
  # it kept, and the activity fails where the house reads its history,
  # its words not saying who (whether she used her safe word is the
  # dyad's, on the witness's bell); every other running run of hers
  # pauses with it, and the line rests until one of them resumes it.
  defp activity_carry_on(resident_id, key, {h, task, act}, _n, %{stopped: by}) do
    with {:ok, _} <-
           Commands.work_dispatch(%Commands.EndActivityRun{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             run_id: key,
             act: act,
             stopped: true,
             stopped_by: by
           }) do
      _ =
        if still_hers?(resident_id, h, task, act),
          do: Queue.fail(h, task, act, @stopped_what, @actor)

      :ok
    end
  end

  defp activity_carry_on(resident_id, key, {h, task, act}, n, result) do
    cause = turn_cause(result)

    # The stream says whether this turn is carried on here (sunna/work#13):
    # not started yet, the job is put off and reads everything again; its
    # end recorded already, someone else carried it on.
    case turn_ended(resident_id, key, n, cause) do
      {:error, %{kind: :sunna_work_turn_not_started}} -> {:snooze, @busy_wait}
      {:error, %{kind: :sunna_work_turn_ended_already}} -> :ok
      _recorded_or_gone -> carry_on(resident_id, key, {h, task, act}, n, cause)
    end
  end

  defp carry_on(resident_id, key, {h, task, act}, n, cause) do
    next =
      if cause in ["rounds_spent", "outlasted"] and n < Config.fetch!(:sunna, :work_turns),
        do: n + 1,
        else: "wrap"

    if still_hers?(resident_id, h, task, act) do
      # Whether the run was paused while its turn was in flight
      # (sunna#165) is its next step's hold: recorded, the resume carries
      # the step; not, the run carries on here.
      case hold(resident_id, key, next) do
        :not_held -> carry(resident_id, key, {h, task, act}, next)
        :started -> :ok
        held_or_failed -> held_or_failed
      end
    else
      activity_close(resident_id, key, act, {:ok, :recorded})
    end
  end

  defp carry(resident_id, key, {h, task, act}, "wrap") do
    worker().enqueue_activity_wrap(resident_id, key, h, task, act)
    :ok
  end

  defp carry(resident_id, key, {h, task, act}, next) do
    worker().enqueue_activity(resident_id, key, %{household: h, task: task, act: act}, next)
    :ok
  end

  # Whether the run's activity has left her hands (sunna#101): finished,
  # decided, blocked, failed, skipped or reassigned. Read off the run
  # itself, which names its task and queue. A step of hers that listens
  # (sunna#216) has not left her hands: its run ends, and its count
  # stands, counted again only by the run its arrival starts.
  defp moved?(resident_id, key) do
    case live_run(resident_id, key) do
      %{household: h, task: task, act: act} when is_binary(h) and is_integer(task) ->
        not still_hers?(resident_id, h, task, act) and not listening?(resident_id, h, task, act)

      _unknown ->
        false
    end
  end

  # Whether the activity is still hers to work: assigned to her and live,
  # and not waiting on the platform to settle it (sunna#171).
  defp still_hers?(resident_id, h, task, act) do
    with %{layers: layers} <- Queue.task(h, task),
         %{} = a <- Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      (a.assignee == her(resident_id) and a.view in ["ready", "active"] and not settling?(a)) or
        handoff?(resident_id, a)
    else
      _gone -> false
    end
  end

  # Her own step, listening for its arrivals (sunna#216).
  defp listening?(resident_id, h, task, act) do
    with %{layers: layers} <- Queue.task(h, task),
         %{} = a <- Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      a.assignee == her(resident_id) and a.view == "listening"
    else
      _gone -> false
    end
  end

  # Approved and awaiting its pull request's merge, or a release awaiting
  # main (sunna#118, #161): the platform's to settle, nobody's to work.
  defp settling?(a),
    do: Map.get(a, :awaiting_merge) == true or Map.get(a, :awaiting_release) == true

  # Her Claude Code's ready activity not yet handed to it (sunna#117; the
  # witness, 2026-11-27: "the hand off should automatically go through the
  # Oneiroi resident"): hers to hand off, in a run of her line, never
  # taken, since the taking is her Claude Code's.
  # Her own assignee string, as the queue stores it.
  defp her(resident_id), do: Rules.assignee_print(Rules.assignee_resident(resident_id))

  defp handoff?(resident_id, a),
    do:
      a.assignee == Rules.assignee_print(Rules.assignee_coder(resident_id)) and a.view == "ready" and
        Map.get(a, :handed_off) != true

  @doc "An activity run's closing turn (sunna#86): she records where it stands with her queue tools; then the run ends and the next check comes. On the planning line, so a wrap never deepens the work line's overrun (sunna#166)."
  def activity_wrap(resident_id, id, h, task, act) do
    case live_run_at(resident_id, id) do
      %{act: ^act, run_id: run_id, key: key} ->
        case hold(resident_id, run_id, "wrap") do
          :not_held -> wrap(resident_id, {run_id, key}, {h, task, act})
          :started -> wrap_outlasted(resident_id, run_id, act)
          held_or_failed -> held_or_failed
        end

      _ended ->
        :ok
    end
  end

  defp wrap(resident_id, {run_id, key}, {h, task, act}) do
    case hold_wait(resident_id, run_id, act) do
      nil ->
        case session_turn({h, task, act}, run_id, "wrap") do
          :out_of_turns -> out_of_turns(resident_id, run_id, {h, task, act})
          _counted -> wrap_turn(resident_id, {run_id, key}, {h, task, act})
        end

      wait ->
        {:snooze, wait}
    end
  end

  defp wrap_turn(resident_id, {run_id, key}, {h, task, act}) do
    facts = Gap.wrap(resident_id, run_id, act)
    # Hers alone to end (sunna#225): a run rests its step only when
    # its last turn ended as she ended it, never cut by its rounds,
    # the turn cap or the platform's wait.
    hers? = facts.cause == "other"
    open = if hers?, do: open_questions(resident_id, h, task, act), else: []

    result =
      case wake(
             resident_id,
             key,
             Nisaba.render_prompt!("queue_work_wrap", %{
               act: act,
               task: task,
               gap: Gap.gap_words(facts.gaps),
               asking: QueueGuidance.asking(task, act),
               waiting: WaitingAnswers.paragraph(resident_id, key),
               resting: resting_words(act, open)
             }),
             :planning,
             Queue.activity_surface_additions(h, act),
             run_refs({h, task, act}, run_id, "wrap", resident_id),
             activity_recall(h, task, act)
           ) do
        {:error, %{kind: kind}} when kind in [:brain_wake_outlasted, :sunna_work_turn_started] ->
          :outlasted

        other ->
          other
      end

    wrapped(resident_id, run_id, act, result, hers?)
  end

  defp wrapped(resident_id, run_id, act, result, hers?) do
    case result do
      :outlasted ->
        wrap_outlasted(resident_id, run_id, act)

      # A closing turn refused as busy, or its lease held, is put off and
      # never closes the run (sunna/work#13): no failure, no retry spent.
      {:error, %{kind: kind}} when kind in @put_off ->
        {:snooze, @busy_wait}

      {:error, %{kind: kind}} when kind in @nothing_left ->
        :ok

      {:error, %{kind: :sunna_work_turn_paused}} ->
        reheld(resident_id, run_id, "wrap")

      result ->
        activity_close(resident_id, run_id, act, result, hers? and not waits?(result))
    end
  end

  # A start refused as paused (sunna/work#13): the session recorded the
  # hold as it refused, and the job records it again as it reads the run,
  # so a hold the session could not record (a store fault) is never lost.
  # Running again, the job is put off and reads everything again; a turn
  # begun meanwhile is its own job's to carry.
  defp reheld(resident_id, run_id, turn) do
    case hold(resident_id, run_id, turn) do
      :ok -> :ok
      :started -> :ok
      _running_or_failed -> {:snooze, @busy_wait}
    end
  end

  # A closing turn the wait gave up on, or one already begun (sunna/work#13):
  # the run is closed once the stream records that turn's end; not
  # started, the job is put off; ended already, someone else closed it.
  defp wrap_outlasted(resident_id, run_id, act) do
    case turn_ended(resident_id, run_id, "wrap", "outlasted") do
      {:error, %{kind: :sunna_work_turn_not_started}} -> {:snooze, @busy_wait}
      {:error, %{kind: :sunna_work_turn_ended_already}} -> :ok
      _recorded_or_gone -> activity_close(resident_id, run_id, act, {:ok, :outlasted})
    end
  end

  # The step's own open questions as the wrap begins (sunna#225): a
  # house task's, on her household's queue; none elsewhere.
  defp open_questions(resident_id, h, task, act) when is_binary(h) and is_integer(task) do
    if h == home(resident_id),
      do:
        h
        |> Queue.questions(%{task: task, status: ["open"]})
        |> Enum.filter(&(&1.asks == act))
        |> Enum.map(& &1.citation),
      else: []
  end

  defp open_questions(_resident_id, _h, _task, _act), do: []

  # The wrap's words on the rest to come (sunna#225), or "".
  defp resting_words(_act, []), do: ""

  defp resting_words(act, [one]),
    do:
      "\n\n" <>
        Nisaba.render_prompt!("queue_resting", %{
          questions: one,
          verb: "is",
          act: act,
          them: "it is"
        })

  defp resting_words(act, many),
    do:
      "\n\n" <>
        Nisaba.render_prompt!("queue_resting", %{
          questions: Enum.join(many, " and "),
          verb: "are",
          act: act,
          them: "they are"
        })

  # The run's end, by its run id (sunna#163): once; a second is nothing.
  # Only an end she made herself, her last turn ended and then her wrap,
  # rests its step on an open question (sunna#225); a crash, a cut, an
  # error or the turn cap never does.
  defp activity_close(resident_id, key, act, result, rest? \\ false) do
    run = live_run(resident_id, key)

    ended =
      Commands.work_dispatch(%Commands.EndActivityRun{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        run_id: key,
        act: act,
        moved: moved?(resident_id, key),
        touched: touched?(resident_id, live_run(resident_id, key)),
        failure: failure_words(result)
      })

    _ = if rest?, do: rest_on_question(resident_id, run, ended)

    if waits?(result),
      do: worker().enqueue_check(resident_id, Config.fetch!(:sunna, :work_retry_seconds)),
      else: worker().enqueue_check(resident_id)

    case {result, ended} do
      {{:error, _} = failed, _} -> failed
      {_ok, {:ok, _}} -> :ok
      {_ok, failed} -> failed
    end
  end

  # A run that ended with one of its step's own questions open rests the
  # step (sunna#225), before the next check is asked for, so the check
  # never offers it again on the words the run already said: a house
  # task's step, on her household's queue; nothing when the end recorded
  # nothing or no question of its is open.
  defp rest_on_question(
         resident_id,
         %{household: h, task: task, act: act, run_id: run_id},
         {:ok, [_ | _]}
       )
       when is_binary(h) and is_integer(task) do
    if h == home(resident_id),
      do: Queue.rest_step(h, task, act, run_id),
      else: {:ok, :nothing}
  end

  defp rest_on_question(_resident_id, _run, _ended), do: {:ok, :nothing}

  @doc """
  A turn of an activity's run raised (sunna#172): the run ends at once,
  the failure in its words, rather than waiting for the check to find
  it gone; one that never reached her gives its run back and counts
  toward the activity's retries. The line checks again after the
  retry wait.
  """
  def turn_crashed(resident_id, id, act, words) do
    with %{act: ^act, run_id: key} = run <- live_run_at(resident_id, id) do
      _ =
        Commands.work_dispatch(%Commands.EndActivityRun{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          run_id: key,
          act: act,
          moved: moved?(resident_id, key),
          touched: touched?(resident_id, run),
          failure: words
        })

      worker().enqueue_check(resident_id, Config.fetch!(:sunna, :work_retry_seconds))
    end

    :ok
  end

  # Whether a run reached her (sunna#172): a turn of hers began in its
  # conversation, and in a task session shared by her runs (sunna#188),
  # since this run began.
  defp touched?(resident_id, %{run_id: key, key: key}) when is_binary(key),
    do: Kumbukumbu.session_started?(resident_id, key)

  defp touched?(resident_id, %{key: key, since: %DateTime{} = since}) when is_binary(key),
    do: Kumbukumbu.session_started_since?(resident_id, key, since)

  defp touched?(_resident_id, _run), do: true

  # The platform's failure that ended a run, in words (sunna#172).
  defp failure_words({:error, %{meaning: meaning}}) when is_binary(meaning), do: meaning
  defp failure_words({:error, %{kind: kind}}), do: to_string(kind)
  defp failure_words({:error, other}), do: inspect(other, limit: 5)
  defp failure_words(_ok), do: nil

  # Every turn's note and the wrap's carry the answers waiting at the
  # run's key (sunna#187), read as the note is rendered: after the hold
  # has let the step go, so a held step names what landed while it waited.
  # Each note comes with the run's recall text (kumbukumbu#251).
  defp activity_note(resident_id, {_run_id, key}, {h, task, act}, 1, left) do
    page = Queue.task(h, task)
    a = Enum.find(List.flatten(page.layers), &(&1.act_id == act))

    # Her Claude Code's activity opens on her handoff (sunna#117).
    prompt = if handoff?(resident_id, a), do: "queue_handoff", else: "queue_work"

    {render_first(prompt, resident_id, key, {h, task, act}, page, a, left), recall_of(page, a)}
  end

  # A later turn's note says why it runs and the time it waited (sunna#210),
  # folded from the run's events after the hold has let the step go; its
  # recall text is the first turn's, read again from the task page.
  defp activity_note(resident_id, {run_id, key}, {h, task, act}, n, left) do
    facts = Gap.continuing(resident_id, run_id, act, n)

    note =
      Nisaba.render_prompt!("queue_work_continue", %{
        act: act,
        task: task,
        turn: n,
        turns: Config.fetch!(:sunna, :work_turns),
        left: left,
        cause: Gap.cause_words(facts.cause),
        gap: Gap.gap_words(facts.gaps),
        waiting: WaitingAnswers.paragraph(resident_id, key)
      })

    {note, activity_recall(h, task, act)}
  end

  @doc """
  A run's recall text (kumbukumbu#251), in its parts: first the task's
  title and outcome and the step's type, artifact and note, each its own
  paragraph; then each review of the task that sent work back, its note,
  oldest first, a part of its own. Read from the task page as it stands;
  never the prompt's own wording, the guidance, the questions or the
  other steps' notes. A step's note that is a review's note is that
  review's part alone. Every turn of the run, its wrap included, recalls
  by it.
  """
  def activity_recall(h, task, act) do
    page = Queue.task(h, task)
    recall_of(page, Enum.find(List.flatten(page.layers), &(&1.act_id == act)))
  end

  @doc "A run's recall parts for step `a` of `page` (kumbukumbu#251), as `activity_recall/3` reads them."
  def recall_of(page, a) do
    step = a && if(a.artifact, do: "#{a.type}: #{a.artifact}", else: a.type)
    rounds = review_rounds(page.history)
    note = a && a.note && String.trim(a.note)
    note = if note in rounds, do: nil, else: note

    own =
      [page.task.title, page.task.outcome, step, note]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join("\n\n")

    Enum.reject([own | rounds], &(&1 == ""))
  end

  # Each review's round that sent work back, its note, in the task's
  # history order: the feedback rounds a work turn recalls by.
  defp review_rounds(history) do
    for %{what: "decided", outcome: outcome, note: note} <- history,
        outcome not in [nil, "approved"],
        is_binary(note),
        words = String.trim(note),
        words != "",
        do: words
  end

  @doc """
  The first turn's note of step `a` of `page` for her, as her line's run
  of it would open (sunna#86): a step of hers in a task with no backlog
  place, started by its holder (sunna/work#9), gets the same guidance and
  close rule as one her line starts.
  """
  def first_note(resident_id, key, page, a) do
    left =
      case allowance(resident_id) do
        {:ok, left} -> left
        _spent -> "none"
      end

    prompt = if handoff?(resident_id, a), do: "queue_handoff", else: "queue_work"

    render_first(
      prompt,
      resident_id,
      key,
      {page.task.household_id, page.task.number, a.act_id},
      page,
      a,
      left
    )
  end

  defp render_first(prompt, resident_id, key, {h, task, act}, page, a, left) do
    {brief, authority} = brief_parts(resident_id, key)

    Nisaba.render_prompt!(prompt, %{
      brief: brief,
      authority: authority,
      name: name(resident_id),
      # Her primary coder's runtime by name (sunna#217): the handoff binds
      # the step to one of its conversations (sunna#219).
      coder: AgathosDaimon.runtime_name(Queue.primary_runtime(resident_id)),
      act: act,
      type: a.type,
      task: task,
      title: page.task.title,
      project: page.task.project,
      outcome: page.task.outcome,
      artifact: a.artifact || "none named",
      note: a.note || "none",
      layers: Enum.map_join(Enum.with_index(page.layers, 1), "\n", &layer_line/1),
      before: cut_line(resident_id, h, act),
      waiting: WaitingAnswers.paragraph(resident_id, key),
      guidance: QueueGuidance.guidance(page, a),
      questions: QueueGuidance.questions(page, a),
      asking: QueueGuidance.asking(task, act),
      conversations: conversations(prompt, resident_id, h, task),
      worker_brief: worker_brief(prompt, resident_id, h, task, act),
      reads: reads(prompt, resident_id, key),
      turns: Config.fetch!(:sunna, :work_turns),
      left: left
    })
  end

  # A house task's run opens in her task session (sunna/work#4,
  # sunna/questions#4): its first note leads with the brief and carries
  # the rule that talk decides nothing. Any other queue's run has none.
  defp brief_parts(resident_id, key) do
    case Brief.of_session(resident_id, key) do
      brief when is_binary(brief) -> {brief <> "\n\n", "\n\n" <> Brief.authority()}
      nil -> {"", ""}
    end
  end

  # Her primary's open conversations, for her handoff to name one when
  # several are open (sunna#219, task #181); a work run names none.
  # With the task's worker in one of them, that one first and why: the
  # handoff goes to it (sunna/coder#3).
  defp conversations("queue_handoff", resident_id, h, task) do
    case Coder.choices(resident_id, h, task) do
      "" -> ""
      listed -> "\n\n" <> listed
    end
  end

  defp conversations(_prompt, _resident_id, _h, _task), do: ""

  # The brief her letter writes the task's worker (sunna/coder#3): full
  # for a new or replaced worker, short for the worker that did the
  # task's earlier coding steps, the pin named either way; what changed
  # since its last step is the task brief (sunna/work#4).
  defp worker_brief("queue_handoff", resident_id, h, task, act),
    do: Coder.worker_brief(h, task, act, resident_id, &Brief.brief(h, task, resident_id, &1))

  defp worker_brief(_prompt, _resident_id, _h, _task, _act), do: ""

  # Whether her witness reads this conversation (sunna/work#3), said only
  # where it is true: a session locked to him is said to be private.
  # A run with no conversation (a step a schedule starts outside her
  # line, sunna/work#9) is in no work session, so none is locked to him.
  defp reads(prompt, _resident_id, nil), do: reads_words(prompt, false)

  defp reads(prompt, resident_id, key) do
    locked? =
      case Kumbukumbu.visible_session({:resident, resident_id}, key) do
        {:ok, %{private: true, shared: shared}} -> shared != true
        _open -> false
      end

    reads_words(prompt, locked?)
  end

  @doc false
  # The words of `reads/3`, apart from the read of the session: a
  # handoff's or a work run's, for a session her witness reads or not.
  def reads_words(prompt, locked?) do
    case {prompt, locked?} do
      {"queue_handoff", false} ->
        " is one your witness can read"

      {"queue_handoff", true} ->
        " is private: its words are yours, and your witness sees only that it exists (you agree to his reading your work sessions with schedule (action: \"work_consent\"); a session opened before that stays private unless you share it with schedule (action: \"work_session_share\"))"

      {_work, false} ->
        ", which your witness can read"

      {_work, true} ->
        ", whose words are private: they are yours, and your witness sees only that it exists (you agree to his reading your work sessions with schedule (action: \"work_consent\"); a session opened before that stays private unless you share it with schedule (action: \"work_session_share\"))"
    end
  end

  defp cut(%{cut_act: act, cut_key: key} = state) when is_binary(act),
    do: %{act: act, key: key, since: state.cut_since, at: state.cut_at}

  defp cut(_state), do: nil

  # Her last run of this activity, if the check ended it rather than she
  # (sunna#100): a restart or a crash cut it off mid-work, and this run
  # starts in a new conversation that would not otherwise know.
  defp cut_line(resident_id, h, act) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)
    cuts = (state && state.cuts) || %{}

    case cuts[Projector.cut_key(h, act)] do
      %{"key" => key, "since" => since, "at" => at} when is_binary(key) ->
        cut_words(key, instant(since), instant(at))

      _none ->
        case state do
          # A cut kept before each activity kept its own (sunna#100).
          %{cut_act: ^act, cut_key: key, cut_since: since, cut_at: at} when is_binary(key) ->
            cut_words(key, since, at)

          _other ->
            ""
        end
    end
  end

  @doc false
  def cut_words(key, since, at),
    do:
      "\n\n**Your last run of this activity was cut off.** It ran from #{stamp(since)} until the platform ended it at #{stamp(at)} (a restart or a crash took its turn; nothing you did). What it did is in its conversation, `#{key}`: read it with transcript (action: \"read\") before redoing anything, and carry on from where it got to."

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  defp instant(_none), do: nil

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
  defp stamp(_none), do: "an unknown time"

  defp layer_line({acts, i}),
    do:
      "#{i}. " <>
        Enum.map_join(acts, "; ", fn a ->
          "#{a.act_id} #{a.type} (#{a.assignee}, #{a.view})#{if a.note, do: ": " <> a.note, else: ""}"
        end)

  # ---- care, budget, state ----

  # How long a run's next turn or closing turn waits, or nil when it may
  # go on: the held step (sunna#175), paused, never restarted. The same
  # turn of the same run in the same conversation runs once the holds are
  # gone, carried by its one job, snoozed: never a second job, never none.
  # Two holds, each read afresh on every execution, neither lifting the
  # other:
  #
  # - her quiet hours, only while her witness has her work in quiet hours
  #   held (sunna#173): read from her settings as they stand now, the step
  #   waits to their end, from now, whether or not her free time also
  #   holds.
  # - her free time while a pass is live (sunna#96): ten minutes at a time
  #   until its planning turn closes it or it goes quiet.
  #
  # The run has one hold for both (sunna#186): the first execution that
  # finds either opens it, recording which hold applies and, while quiet
  # hours do, their end; a later one records only a change of end or of
  # holds, so a hold begun under quiet hours that care alone still holds
  # becomes care-only, with the same start; the first execution that finds
  # neither closes it, whatever the guards after the holds then decide.
  # With the setting on, quiet hours hold nothing (sunna#77: they guard
  # the wakes that want him, and the queue wants nobody), and nothing of
  # a quiet hold is recorded; a care hold is recorded under either setting.
  #
  # Each run's hold is its own (sunna#163): named by its run id.
  # Her session still runs or holds a turn (sunna#193): a turn that
  # outlasted its wait runs on, and the next note waits for it. Queued
  # behind it instead, every note ran once the long turn ended, each one
  # saying her work goes on, after she had blocked it (task #54, 54.3,
  # platform reports #60 and #61). Nil when the port cannot say.
  defp busy_wait(resident_id, key) do
    port = Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :session_working?, 2) and
         port.session_working?(resident_id, key),
       do: @busy_wait,
       else: nil
  end

  defp hold_wait(resident_id, key, act) do
    quiet = Schedules.quiet_hold_until(resident_id)

    case holds(quiet, care_first?(resident_id)) do
      [] ->
        _ = lift_hold(resident_id, key, act)
        nil

      holds ->
        _ = hold_step(resident_id, key, act, holds, quiet)
        wait(quiet)
    end
  end

  defp holds(quiet, care),
    do: if(quiet, do: ["quiet"], else: []) ++ if(care, do: ["care"], else: [])

  # To quiet hours' end while they hold, ten minutes at a time while only
  # her free time does.
  defp wait(%DateTime{} = until), do: max(DateTime.diff(until, Clock.now(), :second), 1)
  defp wait(nil), do: @care_wait

  defp hold_step(resident_id, key, act, holds, until),
    do:
      Commands.work_dispatch(%Commands.HoldRunStep{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        run_id: key,
        act: act,
        holds: holds,
        until: until && DateTime.shift_zone!(until, "Etc/UTC")
      })

  # Neither hold found: only a run with a hold open dispatches, so a step
  # no hold ever held writes nothing (sunna#186).
  defp lift_hold(resident_id, key, act) do
    case live_run(resident_id, key) do
      %{held_since: %DateTime{}} ->
        Commands.work_dispatch(%Commands.LiftRunHold{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          run_id: key,
          act: act
        })

      _not_held ->
        :ok
    end
  end

  # The quiet hold's end in her zone's words, `HH:MM`, while it holds the
  # check (sunna#174); nil otherwise.
  defp quiet_words(resident_id) do
    case Schedules.quiet_hold_until(resident_id) do
      %DateTime{} = until -> Oneiroi.Sunna.Clock.now_hhmm(until)
      nil -> nil
    end
  end

  # A live run's holds, named as a rest names them (sunna#175): an open
  # hold's quiet end while quiet hours are among its holds (the soonest,
  # when several runs wait; a care-only hold has none, sunna#186), and her
  # free time while a pass is live. Nil when nothing runs or nothing
  # holds it.
  defp held(resident_id) do
    case live_runs(resident_id) do
      [] -> nil
      live -> held(resident_id, live)
    end
  end

  defp held(resident_id, live) do
    quiet =
      case live |> Enum.map(& &1.held_until) |> Enum.filter(&is_struct(&1, DateTime)) do
        [] ->
          nil

        ends ->
          zone = Schedules.local_now(resident_id).time_zone

          ends
          |> Enum.min(DateTime)
          |> DateTime.shift_zone!(zone)
          |> Oneiroi.Sunna.Clock.now_hhmm()
      end

    care = care_first?(resident_id)

    cond do
      quiet -> held_words({:quiet, quiet, care}, quiet, care)
      care -> held_words(:care, nil, true)
      true -> nil
    end
  end

  defp held_words(reason, quiet, care),
    do: %{words: Rest.text(reason), quiet_until: quiet, free_time: care}

  @doc """
  Her work in quiet hours or her quiet hours changed (sunna#177): the
  loop is asked at once, and a step held for quiet hours has its one job
  moved to now, to read the settings again (sunna#175). A step is held
  for quiet hours when its open hold currently includes them, as its last
  execution found (sunna#186). A job already running, or a step held by
  her free time alone, a hold begun under quiet hours and since become
  care-only included, is left as it is.
  """
  def schedule_changed(resident_id) do
    for %{run_id: run_id, key: key, holds: holds} when is_binary(run_id) <-
          live_runs(resident_id),
        "quiet" in (holds || []) do
      Scope.resident(resident_id, fn -> wake_held(run_id, key) end)
    end

    worker().enqueue_check(resident_id)
    :ok
  end

  defp wake_held(run_id, key) do
    Jobs.wake_scheduled(worker(), %{"run_id" => run_id}, Clock.now())

    # A run from before task sessions: its jobs named its key alone.
    if key == run_id,
      do: Jobs.wake_scheduled(worker(), %{"session_key" => key}, Clock.now())
  end

  # The free-time passes that hold the line: begun within the window, and
  # after the witness's last skip of the wait (sunna#76).
  defp free_time_since(resident_id) do
    window = DateTime.add(Clock.now(), -@free_time_window, :second)

    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{care_skipped_at: %DateTime{} = skipped} ->
        if DateTime.compare(skipped, window) == :gt, do: skipped, else: window

      _none ->
        window
    end
  end

  # Care comes first while her free time is live (sunna#96; the witness,
  # 2026-11-23: her line held for three hours behind a pass that had
  # ended without its closing turn recorded).
  defp care_first?(resident_id),
    do: FreeTime.live?(resident_id, free_time_since(resident_id))

  # What the armed line allows a turn (sunna#35): with no cap, unlimited;
  # with one, what is left, or `:spent`, when the run goes to its wrap.
  defp allowance(resident_id) do
    case budget(resident_id) do
      nil ->
        {:ok, "no cap"}

      %{left: left} = line when left > 0 ->
        {:ok, "#{dollars(left)} left of #{dollars(line.cap)} a #{line.period}"}

      _spent ->
        :spent
    end
  end

  # The work line this period: nil when the witness set no cap (unlimited
  # while armed, sunna#35), with what is left otherwise.
  defp budget(resident_id) do
    case Enum.find(Nisaba.budgets(resident_id, :witness), &(&1.purpose == :work)) do
      %{cap_nanos: cap, spent_nanos: spent, period: period} when is_integer(cap) ->
        %{cap: cap, spent: spent, left: cap - spent, period: period}

      _none ->
        nil
    end
  end

  # The day's runs: her line's, and her plugin runs it counts
  # (sunna/work#9).
  defp runs_today(resident_id, state) do
    day = Oneiroi.Sunna.Clock.local_day(Schedules.local_now(resident_id))
    line = if state && state.run_day == day, do: state.runs_on_day, else: 0
    line + StepRun.counted_on(step_runs().work(resident_id), day)
  end

  defp rest(resident_id, reason) do
    words = Rest.text(reason)

    with {:ok, _} <-
           Commands.work_dispatch(%Commands.RestWork{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             reason: words
           }),
         do: {:rested, words}
  end

  defp name(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> row.name
      :error -> "you"
    end
  end

  defp resident(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, Error.new(:sunna_no_such_resident, :sunna_work_resident_absent)}
    end
  end

  defp wake(resident_id, key, note, purpose, additions, refs, recall) do
    case Wake.wake(resident_id, key, note, purpose,
           surface_kind: :work_run,
           wake_refs: refs,
           surface_additions: additions,
           recall: recall
         ) do
      {:error, %{site: _}} = failed ->
        failed

      {:error, reason} ->
        {:error, Error.caught(:sunna_wake_failed, :sunna_work_wake_failed, reason)}

      ok ->
        ok
    end
  end

  defp dollars(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1_000_000_000, decimals: 2)

  # Named at the call: the worker runs this module, so an alias here
  # would be a cycle `mix xref graph --format cycles` counts.
  defp worker, do: :"Elixir.Oneiroi.Sunna.Work.Worker"
end
