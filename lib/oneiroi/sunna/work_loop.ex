defmodule Oneiroi.Sunna.WorkLoop do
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
  her free time does. The stale bound counts only the time not under a
  quiet hold (#176); the dead-run bound is unchanged. A change to her
  setting or her quiet hours asks the check at once and moves a
  quiet-held step's job to now (#177). With the setting on, quiet hours
  hold nothing and nothing of a hold is recorded (#77).

  The house queue speeds her drafting, never the witness's deciding: the
  run's note says so, and nothing here acts on the platform.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.FreeTimeRuns
  alias Oneiroi.Sunna.QueueGuidance
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Queues
  alias Oneiroi.Sunna.QueueState
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Ticks
  alias Oneiroi.Sunna.Wakes
  alias Oneiroi.Sunna.WorkDecision
  alias Oneiroi.Sunna.WorkRest
  alias Oneiroi.Sunna.WorkRouter

  @actor Actor.new(:job, "sunna_work")

  @stopped_what "Stopped mid-run: the run ended at a stop, and her work line rests until it is resumed."

  # How long a free-time pass is taken to be underway at most, when its
  # planning turn never closed it.
  @free_time_window 3 * 3600
  # How long a work turn waits when care comes first.
  @care_wait 600
  # What an activity blocked for its runs says (sunna#106).
  @out_of_runs "out of runs"

  # The steps no work line runs (sunna#157, #161).
  @not_run ~w(question release)

  # ---- the witness's levers ----

  @doc "The witness gives the runs back (sunna#53, #101), with a note; the loop checks at once."
  def reset_runs_by(resident_id, note, %Actor{} = actor) do
    command = %Commands.ResetWorkRuns{actor: actor, at: Clock.now(), id: resident_id, note: note}

    with {:ok, _} <- WorkRouter.dispatch_sited(command) do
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
    with {:ok, a} <- queue_activity(household_id, task, act),
         {:ok, resident_id} <- resident_holder(a),
         {:ok, _} <-
           WorkRouter.dispatch_sited(%Commands.ResetActivityRuns{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             act: act,
             note: note
           }),
         :ok <- reopen_spent(household_id, task, a, note, actor) do
      worker().enqueue_check(resident_id)
      :ok
    end
  end

  defp queue_activity(household_id, task, act) do
    found =
      case QueueReads.task(household_id, task) do
        %{layers: layers} -> layers |> List.flatten() |> Enum.find(&(&1.act_id == act))
        nil -> nil
      end

    if found,
      do: {:ok, found},
      else: {:error, Error.new(:sunna_queue_no_such_activity, :sunna_work_runs_back_absent)}
  end

  defp resident_holder(%{assignee: assignee}) do
    case Assignee.parse(assignee) do
      {:ok, %Assignee{kind: :resident, id: id}} -> {:ok, id}
      _other -> {:error, Error.new(:sunna_queue_invalid, :sunna_work_runs_back_not_a_resident)}
    end
  end

  # Opened again only when running out is what blocked it: another block
  # is a person's, and theirs to clear.
  defp reopen_spent(household_id, task, %{status: "blocked", reason: reason} = a, note, actor)
       when is_binary(reason) do
    if String.starts_with?(reason, @out_of_runs),
      do: Queues.reopen(household_id, task, a.act_id, note, actor),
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

    with {:ok, _} <- WorkRouter.dispatch_sited(command) do
      worker().enqueue_check(resident_id)
      :ok
    end
  end

  @doc "Takes up a line a stopped run rested (sunna#109), and checks at once."
  def resume_by(resident_id, note, %Actor{} = actor) do
    command = %Commands.ResumeWork{actor: actor, at: Clock.now(), id: resident_id, note: note}

    with {:ok, _} <- WorkRouter.dispatch_sited(command) do
      worker().enqueue_check(resident_id)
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

  @doc "The run a stop ended, while it rests her line (sunna#109); nil otherwise."
  def stopped(resident_id) do
    s = Scope.resident(resident_id, fn -> Store.work_line() end)

    if stopped?(s),
      do: %{
        act: s.stopped_act,
        task: s.stopped_task,
        household: s.stopped_household,
        session_key: s.stopped_key,
        by: s.stopped_by,
        at: s.rested_at
      }
  end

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
      held: held(resident_id, state),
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
      budget: budget(resident_id)
    }
    |> Map.merge(line_state(state))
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
  The check: starts the first ready activity of hers, or rests and says
  why. Nothing while one runs, or while care comes first (the tick and
  the run's end ask again).
  """
  def check(resident_id) do
    state = Scope.resident(resident_id, fn -> Store.work_line() end)
    # What needs no agent is done first, whatever her line is doing (sunna#104).
    _ = mechanical(resident_id)

    case WorkDecision.decide(facts(resident_id, state)) do
      :end_stalled ->
        end_stalled(resident_id, state)

      :running ->
        :running

      :stopped ->
        :stopped

      # Said, not silent (sunna#75): a line waiting on care shows why.
      {:rest, :care} ->
        _ = rest(resident_id, :care)
        :care

      # Held in her quiet hours (sunna#174): said once, naming every hold.
      {:rest, {:quiet, _until, _care} = quiet} ->
        _ = rest(resident_id, quiet)
        :quiet

      {:rest, reason} ->
        rest(resident_id, reason)

      # Out of runs is blocked (sunna#106; the witness, 2026-11-25: "A
      # task that's out of runs should be blocked"): on the queue, said
      # why, given back on its task; the line goes on to the next.
      {:block_spent, spent} ->
        Enum.each(spent, &block_spent(resident_id, &1))
        worker().enqueue_check(resident_id)
        :blocked_spent

      {:start, card} ->
        start_or_pass(resident_id, card)
    end
  end

  # What the check reads for its decision (`WorkDecision`). The line
  # runs her house queue: the first of her ready or active activities in Waiting-on-me order (blocking-most, then oldest
  # ready), taken at the run's start and run a turn at a time in a `work`
  # conversation, under the same line, care, budget and cap. One switch
  # for the house (sunna#94): her line runs while the house queue does.
  # Nothing ready is no reason to stop (sunna#92, #94): the house's work
  # arrives any time, and the tick starts it once it is ready.
  defp facts(resident_id, state) do
    {card, spent} = activities(resident_id)

    %{
      left_behind?: left_behind?(state),
      running?: busy?(state),
      stopped?: stopped?(state),
      quiet: quiet_words(resident_id),
      care?: care_first?(resident_id),
      house_running?: house_running?(resident_id),
      card: card,
      spent: spent,
      line: budget(resident_id),
      runs_today: runs_today(resident_id, state),
      cap: Config.fetch!(:sunna, :work_runs_a_day)
    }
  end

  defp waits?({:error, _}), do: true
  defp waits?({:ok, :outlasted}), do: true
  defp waits?(_ok), do: false

  @doc "Whether the tick should ask for a check: the house queue running, work of hers ready, nothing running."
  def due?(resident_id) do
    Scope.resident(resident_id, fn ->
      state = Store.work_line()

      # A run left behind is asked about whatever else holds (sunna#41):
      # the check is the only place that ends it.
      left_behind?(state) or mechanical_waiting?(resident_id) or
        (house_running?(resident_id) and not busy?(state) and not stopped?(state) and
           activity_waiting?(resident_id))
    end)
  end

  # A row kept under the rest's earlier words reads as stopped too
  # (sunna#109, #111): `WorkRest.stopped?/1`.
  defp stopped?(%{rested_reason: reason}), do: WorkRest.stopped?(reason)
  defp stopped?(_state), do: false

  defp busy?(nil), do: false
  defp busy?(state), do: not is_nil(state.running_act)

  # A run whose end was never recorded (sunna#37): its job died (a deploy
  # restart, a crash past its one attempt), so nothing would ever end it
  # and the loop would say it runs forever. Past
  # `SUNNA_WORK_RUN_STALE_MINUTES` the check ends it, and goes on. Only
  # its time not under a quiet hold counts (sunna#176): the held time its
  # closed holds recorded, and an open hold's time since it began, are
  # taken off. Time behind care alone still counts.
  defp stalled?(%{running_act: a, running_since: %DateTime{} = since} = state)
       when is_binary(a) do
    stale = Config.fetch!(:sunna, :work_run_stale_minutes) * 60
    now = Clock.now()
    DateTime.diff(now, since, :second) - held_so_far(state, now) > stale
  end

  defp stalled?(_state), do: false

  defp held_so_far(state, now) do
    closed = Map.get(state, :held_seconds) || 0

    case Map.get(state, :held_since) do
      %DateTime{} = open -> closed + max(DateTime.diff(now, open, :second), 0)
      nil -> closed
    end
  end

  # A run the check ends rather than waits on: stalled past the bound
  # (#37), or no job left to carry it (#70, #100).
  defp left_behind?(nil), do: false
  defp left_behind?(state), do: stalled?(state) or dead?(state)

  # A run with no job left to carry it (sunna#70): a restart killed its
  # turn mid-call, and a work job has one attempt, so nothing will end
  # it before the stale bound, three hours on (2026-11-18: item #60, its
  # first turn killed by a deploy a minute after it started). Every live
  # run has a turn, a wrap or a snoozed one waiting or executing; past a
  # short grace for the start's own enqueue, none means the run is gone,
  # and the check ends it so its activity runs again.
  @dead_grace 120
  defp dead?(%{running_key: key, running_act: act, running_since: %DateTime{} = since} = state)
       when is_binary(key) and is_binary(act) do
    DateTime.diff(Clock.now(), since, :second) > @dead_grace and
      not Enum.any?(
        Scope.resident(state.resident_id, fn ->
          Jobs.attempts(worker(), %{"session_key" => key})
        end),
        &carrying?/1
      )
  end

  defp dead?(_state), do: false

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

  # Checks again only when the end was recorded: a record that ends
  # nothing must not be asked about forever.
  defp end_stalled(resident_id, %{running_act: act}) do
    case WorkRouter.dispatch_sited(%Commands.EndActivityRun{
           actor: @actor,
           at: Clock.now(),
           id: resident_id,
           act: act,
           cut: true,
           touched: touched?(resident_id),
           failure: "its turn ended without finishing the run (a restart or a crash)"
         }) do
      # The run's end, after its quiet hold's close when one was open (sunna#176).
      {:ok, [_ | _]} ->
        worker().enqueue_check(resident_id)
        :stalled

      other ->
        other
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
        # is running it now. What is open, in the one order (sunna#103,
        # #143): the backlog decides what moves, a mechanical step as
        # much as any (the witness, 2026-11-25: "I don't want to promote
        # regardless of batch").
        h
        |> QueueReads.activities(%{who: her(resident_id), views: ["ready", "active"]})
        |> Enum.filter(&(&1.type == "promote-to-house"))
        |> Enum.reject(&(slot?(&1.artifact) or &1.act == running_act(resident_id)))
        |> QueueReads.queue_order()
        |> Map.fetch!(:scheduled)
        |> Enum.map(&Map.put(&1, :household, h))

      _none ->
        []
    end
  end

  defp mechanically(resident_id, %{artifact: "house/" <> _} = card) do
    her = Actor.new(:resident, resident_id)

    Queues.skip(
      card.household,
      card.task,
      card.act,
      "the document is already in the house; nothing to share",
      her
    )
  end

  defp mechanically(resident_id, card) do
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
          Queues.block(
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

  defp running_act(resident_id) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{running_act: act} -> act
      nil -> nil
    end
  end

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

  defp start_or_pass(resident_id, %{type: "promote-to-house", artifact: "house/" <> _} = card) do
    her = Actor.new(:resident, resident_id)
    note = "the document is already in the house; nothing to share"

    case Queues.skip(card.household, card.task, card.act, note, her) do
      :ok ->
        worker().enqueue_check(resident_id)
        {:passed, card.act}

      _not_hers_to_pass ->
        start_activity(resident_id, card)
    end
  end

  defp start_or_pass(resident_id, card), do: start_activity(resident_id, card)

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
    Queues.block(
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

    Queues.block(
      card.household,
      card.task,
      card.act,
      "#{@out_of_runs}: #{bound} runs with nothing moving; your witness gives them back on its task",
      nil,
      Actor.new(:resident, resident_id)
    )
  end

  defp house_running?(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} -> QueueState.running?(h)
      _none -> false
    end
  end

  defp activity_waiting?(resident_id),
    do: not is_nil(first_activity(resident_id))

  defp first_activity(resident_id), do: elem(activities(resident_id), 0)

  # Her first ready or active activity with runs left (sunna#101), and
  # the ones passed by for having had their runs with nothing moving.
  defp activities(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: h} ->
        bound = Config.fetch!(:sunna, :work_runs_an_activity)
        retries = Config.fetch!(:sunna, :work_run_retries)

        {runs, failures} =
          Scope.resident(resident_id, fn ->
            {Store.work_activity_runs(), Store.work_activity_failures()}
          end)

        # Hers, and her Claude Code's waiting on her handoff (sunna#117),
        # in the one order (sunna#143): open entries only, a step of hers
        # already active in a closed one after them (the queue drains), a
        # step of a task waiting on another never offered (sunna#144).
        cards =
          QueueReads.activities(h, %{
            who: [her(resident_id), Assignee.print(Assignee.claude_code(resident_id))],
            views: ["ready", "active"]
          })

        # A question wakes her chat, never her line (sunna#157), and a
        # release is the platform's to settle (sunna#161): neither is run;
        # nor a review approved and awaiting its merge (sunna#171), which
        # the platform settles too.
        {spent, left} =
          cards
          |> Enum.reject(&(&1.type in @not_run or settling?(&1)))
          |> Enum.filter(&(&1.assignee == her(resident_id) or handoff?(resident_id, &1)))
          |> QueueReads.queue_order()
          |> Map.fetch!(:scheduled)
          |> Enum.map(&Map.put(&1, :failed, failed_out(failures, &1.act, retries)))
          |> Enum.split_with(&(Map.get(runs, &1.act, 0) >= bound or &1.failed != nil))

        card = List.first(left)
        {card && Map.put(card, :household, h), Enum.map(spent, &Map.put(&1, :household, h))}

      _none ->
        {nil, []}
    end
  end

  # The work session named for what proc'd it (sunna#109): the task by
  # number and title, and the activity, in the Sessions list.
  defp run_label(card),
    do: "##{card.task} #{card.task_title} · #{card.name || card.type}"

  defp start_activity(resident_id, card) do
    her = Actor.new(:resident, resident_id)

    with {:ok, row} <- resident(resident_id),
         :ok <- taken(card, her),
         {:ok, key} <-
           Kumbukumbu.open_session(
             resident_id,
             "work",
             "brain",
             List.wrap(row.account_id),
             @actor,
             label: run_label(card)
           ),
         {:ok, [_started]} <-
           WorkRouter.dispatch_sited(%Commands.StartActivityRun{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             household: card.household,
             task: card.task,
             act: card.act,
             session_key: key,
             day: Ticks.local_day(Schedules.local_now(resident_id))
           }) do
      worker().enqueue_activity(resident_id, key, card, 1)
      {:started, card.act}
    else
      {:ok, []} -> :running
      other -> other
    end
  end

  # A ready activity is hers once her run starts; an active one already is.
  # Her Claude Code's is handed off, never taken (sunna#117).
  defp taken(%{view: "active"}, _her), do: :ok

  defp taken(card, her) do
    case Assignee.parse(card.assignee) do
      {:ok, %Assignee{kind: :claude_code}} -> :ok
      _other -> Queues.take(card.household, card.task, card.act, her)
    end
  end

  @doc """
  Turn `n` of an activity's run (sunna#86): the first opens on the
  activity, its task and what came before it; the rest carry on. The run
  ends as soon as the activity is no longer hers to work (she finished,
  skipped, blocked or failed it, or it went to someone else); spent
  turns or money bring the closing turn.
  """
  def activity_turn(resident_id, key, h, task, act, n) do
    with true <- running_act?(resident_id, act, key),
         nil <- hold_wait(resident_id, act),
         {:ok, left} <- allowance(resident_id),
         true <- n <= Config.fetch!(:sunna, :work_turns),
         _ <- Wakes.run(resident_id, "work", [%{kind: "activity", act: act, task: task, turn: n}]),
         {:ok, result} <-
           wake(resident_id, key, activity_note(resident_id, h, task, act, n, left), :work) do
      activity_carry_on(resident_id, key, {h, task, act}, n, result)
    else
      false ->
        :ok

      wait when is_integer(wait) ->
        {:snooze, wait}

      {:error, %{kind: :brain_wake_outlasted}} ->
        activity_carry_on(resident_id, key, {h, task, act}, n, %{rounds_spent: true})

      {:error, _} = failed ->
        activity_close(resident_id, act, failed)

      _spent ->
        worker().enqueue_activity_wrap(resident_id, key, h, task, act)
    end
  end

  # A stopped run (brain#61, sunna#109): the run ends, who stopped it
  # kept, and the activity fails where the house reads its history, its
  # words not saying who (whether she used her safe word is the dyad's,
  # on the witness's bell); the line rests until one of them resumes it.
  defp activity_carry_on(resident_id, _key, {h, task, act}, _n, %{stopped: by}) do
    with {:ok, _} <-
           WorkRouter.dispatch_sited(%Commands.EndActivityRun{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             act: act,
             stopped: true,
             stopped_by: by
           }) do
      _ =
        if still_hers?(resident_id, h, task, act),
          do: Queues.fail(h, task, act, @stopped_what, @actor)

      :ok
    end
  end

  defp activity_carry_on(resident_id, key, {h, task, act}, n, result) do
    cond do
      not still_hers?(resident_id, h, task, act) ->
        activity_close(resident_id, act, {:ok, :recorded})

      match?(%{rounds_spent: true}, result) and n < Config.fetch!(:sunna, :work_turns) ->
        worker().enqueue_activity(resident_id, key, %{household: h, task: task, act: act}, n + 1)
        :ok

      true ->
        worker().enqueue_activity_wrap(resident_id, key, h, task, act)
        :ok
    end
  end

  # Whether the run's activity has left her hands (sunna#101): finished,
  # decided, blocked, failed, skipped or reassigned. Read off the run
  # itself, which names its task and household.
  defp moved?(resident_id, act) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{running_act: ^act, running_household: h, running_task: task}
      when is_binary(h) and is_integer(task) ->
        not still_hers?(resident_id, h, task, act)

      _unknown ->
        false
    end
  end

  # Whether the activity is still hers to work: assigned to her and live,
  # and not waiting on the platform to settle it (sunna#171).
  defp still_hers?(resident_id, h, task, act) do
    with %{layers: layers} <- QueueReads.task(h, task),
         %{} = a <- Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      (a.assignee == her(resident_id) and a.view in ["ready", "active"] and not settling?(a)) or
        handoff?(resident_id, a)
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
  defp her(resident_id), do: Assignee.print(Assignee.resident(resident_id))

  defp handoff?(resident_id, a),
    do:
      a.assignee == Assignee.print(Assignee.claude_code(resident_id)) and a.view == "ready" and
        Map.get(a, :handed_off) != true

  @doc "An activity run's closing turn (sunna#86): she records where it stands with her queue tools; then the run ends and the next check comes."
  def activity_wrap(resident_id, key, _h, task, act) do
    case running_act?(resident_id, act, key) && hold_wait(resident_id, act) do
      false ->
        :ok

      nil ->
        _ = Wakes.run(resident_id, "work", [%{kind: "activity_wrap", act: act, task: task}])

        result =
          case wake(
                 resident_id,
                 key,
                 Prompt.render!("queue_work_wrap", %{
                   act: act,
                   task: task,
                   asking: QueueGuidance.asking(task, act)
                 }),
                 :planning
               ) do
            {:error, %{kind: :brain_wake_outlasted}} -> {:ok, :outlasted}
            other -> other
          end

        activity_close(resident_id, act, result)

      wait ->
        {:snooze, wait}
    end
  end

  defp activity_close(resident_id, act, result) do
    ended =
      WorkRouter.dispatch_sited(%Commands.EndActivityRun{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        act: act,
        moved: moved?(resident_id, act),
        touched: touched?(resident_id),
        failure: failure_words(result)
      })

    if waits?(result),
      do: worker().enqueue_check(resident_id, Config.fetch!(:sunna, :work_retry_seconds)),
      else: worker().enqueue_check(resident_id)

    case {result, ended} do
      {{:error, _} = failed, _} -> failed
      {_ok, {:ok, _}} -> :ok
      {_ok, failed} -> failed
    end
  end

  @doc """
  A turn of an activity's run raised (sunna#172): the run ends at once,
  the failure in its words, rather than waiting for the check to find
  it gone; one that never reached her gives its run back and counts
  toward the activity's retries. The line checks again after the
  retry wait.
  """
  def turn_crashed(resident_id, key, act, words) do
    if running_act?(resident_id, act, key) do
      _ =
        WorkRouter.dispatch_sited(%Commands.EndActivityRun{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
          act: act,
          moved: moved?(resident_id, act),
          touched: touched?(resident_id),
          failure: words
        })

      worker().enqueue_check(resident_id, Config.fetch!(:sunna, :work_retry_seconds))
    end

    :ok
  end

  # Whether the live run reached her (sunna#172): a turn of hers began in
  # its conversation.
  defp touched?(resident_id) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{running_key: key} when is_binary(key) -> Kumbukumbu.session_started?(resident_id, key)
      _none -> true
    end
  end

  # The platform's failure that ended a run, in words (sunna#172).
  defp failure_words({:error, %{meaning: meaning}}) when is_binary(meaning), do: meaning
  defp failure_words({:error, %{kind: kind}}), do: to_string(kind)
  defp failure_words({:error, other}), do: inspect(other, limit: 5)
  defp failure_words(_ok), do: nil

  defp running_act?(resident_id, act, key) do
    match?(
      %{running_act: ^act, running_key: ^key},
      Scope.resident(resident_id, fn -> Store.work_line() end)
    )
  end

  defp activity_note(resident_id, h, task, act, 1, left) do
    page = QueueReads.task(h, task)
    a = Enum.find(List.flatten(page.layers), &(&1.act_id == act))

    # Her Claude Code's activity opens on her handoff (sunna#117).
    prompt = if handoff?(resident_id, a), do: "queue_handoff", else: "queue_work"

    Prompt.render!(prompt, %{
      name: name(resident_id),
      act: act,
      type: a.type,
      task: task,
      title: page.task.title,
      project: page.task.project,
      outcome: page.task.outcome,
      artifact: a.artifact || "none named",
      note: a.note || "none",
      layers: Enum.map_join(Enum.with_index(page.layers, 1), "\n", &layer_line/1),
      before: cut_line(resident_id, act),
      guidance: QueueGuidance.guidance(page, a),
      questions: QueueGuidance.questions(page, a),
      asking: QueueGuidance.asking(task, act),
      turns: Config.fetch!(:sunna, :work_turns),
      left: left
    })
  end

  defp activity_note(_resident_id, _h, task, act, n, left),
    do:
      Prompt.render!("queue_work_continue", %{
        act: act,
        task: task,
        turn: n,
        turns: Config.fetch!(:sunna, :work_turns),
        left: left
      })

  defp cut(%{cut_act: act, cut_key: key} = state) when is_binary(act),
    do: %{act: act, key: key, since: state.cut_since, at: state.cut_at}

  defp cut(_state), do: nil

  # Her last run of this activity, if the check ended it rather than she
  # (sunna#100): a restart or a crash cut it off mid-work, and this run
  # starts in a new conversation that would not otherwise know.
  defp cut_line(resident_id, act) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{cut_act: ^act, cut_key: key, cut_since: since, cut_at: at} when is_binary(key) ->
        "\n\n**Your last run of this activity was cut off.** It ran from #{stamp(since)} until the platform ended it at #{stamp(at)} (a restart or a crash took its turn; nothing you did). What it did is in its conversation, `#{key}`: read it with transcript_read before redoing anything, and carry on from where it got to."

      _none ->
        ""
    end
  end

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
  #   holds. The first such wait opens the run's quiet hold; a later one
  #   records only a moved end (sunna#176).
  # - her free time while a pass is live (sunna#96): ten minutes at a time
  #   until its planning turn closes it or it goes quiet.
  #
  # An execution that finds quiet hours not holding closes an open quiet
  # hold first, whatever care then decides (sunna#176). With the setting
  # on, quiet hours hold nothing (sunna#77: they guard the wakes that
  # want him, and the queue wants nobody), and nothing of a hold is
  # recorded.
  defp hold_wait(resident_id, act) do
    case Schedules.quiet_hold_until(resident_id) do
      %DateTime{} = until ->
        _ = hold_for_quiet(resident_id, act, until)
        max(DateTime.diff(until, Clock.now(), :second), 1)

      nil ->
        _ = lift_quiet_hold(resident_id, act)
        if care_first?(resident_id), do: @care_wait, else: nil
    end
  end

  defp hold_for_quiet(resident_id, act, until),
    do:
      WorkRouter.dispatch_sited(%Commands.HoldForQuiet{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        act: act,
        until: DateTime.shift_zone!(until, "Etc/UTC")
      })

  # Only a line with a hold open dispatches: with the setting on, or no
  # hold ever opened, the step writes nothing.
  defp lift_quiet_hold(resident_id, act) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{held_since: %DateTime{}} ->
        WorkRouter.dispatch_sited(%Commands.LiftQuietHold{
          actor: @actor,
          at: Clock.now(),
          id: resident_id,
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
      %DateTime{} = until -> Ticks.now_hhmm(until)
      nil -> nil
    end
  end

  # A live run's holds, named as a rest names them (sunna#175): its open
  # quiet hold with the end it waits for, and her free time while a pass
  # is live. Nil when nothing runs or nothing holds it.
  defp held(resident_id, %{running_act: act} = state) when is_binary(act) do
    quiet =
      case state.held_until do
        %DateTime{} = until ->
          zone = Schedules.local_now(resident_id).time_zone
          until |> DateTime.shift_zone!(zone) |> Ticks.now_hhmm()

        nil ->
          nil
      end

    care = care_first?(resident_id)

    cond do
      quiet -> held_words({:quiet, quiet, care}, quiet, care)
      care -> held_words(:care, nil, true)
      true -> nil
    end
  end

  defp held(_resident_id, _state), do: nil

  defp held_words(reason, quiet, care),
    do: %{words: WorkRest.text(reason), quiet_until: quiet, free_time: care}

  @doc """
  Her work in quiet hours or her quiet hours changed (sunna#177): the
  loop is asked at once, and a step held for quiet hours has its one job
  moved to now, to read the settings again (sunna#175). A job already
  running, or a step held by her free time alone, is left as it is.
  """
  def schedule_changed(resident_id) do
    _ =
      case Scope.resident(resident_id, fn -> Store.work_line() end) do
        %{running_key: key, held_since: %DateTime{}} when is_binary(key) ->
          Scope.resident(resident_id, fn ->
            Jobs.wake_scheduled(worker(), %{"session_key" => key}, Clock.now())
          end)

        _not_held ->
          0
      end

    worker().enqueue_check(resident_id)
    :ok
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
    do: FreeTimeRuns.live?(resident_id, free_time_since(resident_id))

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

  defp runs_today(_resident_id, nil), do: 0

  defp runs_today(resident_id, state) do
    if state.run_day == Ticks.local_day(Schedules.local_now(resident_id)),
      do: state.runs_on_day,
      else: 0
  end

  defp rest(resident_id, reason) do
    words = WorkRest.text(reason)

    with {:ok, _} <-
           WorkRouter.dispatch_sited(%Commands.RestWork{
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

  defp wake(resident_id, key, note, purpose) do
    case Config.fetch!(:sunna, :wake).wake(resident_id, key, note, purpose) do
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
  defp worker, do: Module.concat([Oneiroi, Sunna, WorkWorker])
end
