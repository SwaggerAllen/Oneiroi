defmodule Oneiroi.Sunna.Checkins.Steps do
  @moduledoc """
  The steps of a task a schedule opened (sunna/checkins#5): started by
  who holds each, in place of the lines. A step whose plugin's run is one
  turn of her chat or the platform's own (sunna/queue#43) is run here,
  under the run fence: each run its id on the holder's work stream, one
  live run a step, one turn a run, a cut only before any turn, a retry
  reading the previous run first. Its delivery is its plugin's (the
  manifest's `impl`, called by name); any other step is started on its
  holder's line (`Oneiroi.Sunna.Work.start_step/3`).

  Line serializes the decision. Task moves reflect that decision and are
  repairable from it on a tick. The household lock orders opening,
  expiry and repair with task moves. Nothing here names a plugin, a
  step's type, a template or a project.
  """
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Clock, as: SunnaClock
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.ChangeCheckinRun
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work
  alias Oneiroi.Sunna.Work.Line

  @job Actor.new(:job, "schedule")
  @worker :"Elixir.Oneiroi.Sunna.Work.Worker"
  # A step queued before the one worker took every step (one release).
  @older :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"

  def work(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Line, "work-#{id}")

  defp manifest(a), do: Rules.plugins_resolve(a)
  defp platform?(a), do: Rules.platform_run?(a)

  # Run here: a plugin whose run is one turn or the platform's, whose
  # delivery is its own (its impl runs the step) and which has no opening;
  # a step with an opening (influencer's review and delivery) runs by the
  # plugins' one run order (sunna/work#10), in any task.
  defp one_turn?(a) do
    case manifest(a) do
      %{impl: impl, run: %{turns_to: to}, opening: false}
      when is_atom(impl) and not is_nil(impl) ->
        to in [:main_chat, :platform] and Code.ensure_loaded?(impl) and
          function_exported?(impl, :run_step, 1)

      _ ->
        false
    end
  end

  @doc """
  Whether a step's run is this module's (a plugin whose run is one turn
  of her chat or the platform's own, delivered by its impl), in any task.
  """
  def runs?(a), do: one_turn?(a)

  # Whose work stream a step's runs live on: the household's for a step
  # the platform runs, else its holder's.
  defp holder(h, a) do
    if platform?(a), do: h, else: Rules.assignee_resident_id(a.assignee)
  end

  defp latest(h, a) do
    case holder(h, a) do
      nil ->
        nil

      id ->
        s = work(id)
        s.checkin_runs[s.checkin_steps[{h, a.act_id}]]
    end
  end

  defp change(r, action, turn, reason, actor \\ @job, data \\ nil) do
    Commands.work_dispatch(%ChangeCheckinRun{
      actor: actor,
      at: Clock.now(),
      id: r.id,
      household: r.household,
      task: r.task,
      act: r.act,
      run_id: r.run_id,
      action: action,
      turn: turn,
      reason: reason,
      data: data
    })
  end

  def start(id, run_id, turn) do
    case work(id).checkin_runs[run_id] do
      nil -> unreadable(run_id)
      r -> Queue.locked(r.household, fn -> start_turn(r, turn) end)
    end
  end

  defp start_turn(r, turn) do
    with {:ok, [_]} <- change(r, "start", turn, nil) do
      # Only the winning turn delivered the note (sunna#71, #261).
      _ = record_wake(r, ctx_of(r))
      :ok
    end
  end

  defp record_wake(r, %{slots: %{"thread" => thread}} = ctx) when is_binary(thread),
    do:
      Wake.log_run(r.id, "checkin", [%{kind: "post", thread: thread}],
        household_id: ctx.household_id
      )

  defp record_wake(r, %{act: %{settings: s}, task: %{timing: t}}),
    do: Wake.log_run(r.id, "checkin", [%{kind: "checkin", key: s["name"], day: local(t).day}])

  defp record_wake(_, _), do: :ok

  def ended(id, run_id, turn, result) do
    state = if match?({:ok, _}, result), do: "completed", else: "failed"
    finish(work(id).checkin_runs[run_id], state, turn, failure(result))
  end

  defp failure({:error, %{kind: k}}), do: to_string(k)
  defp failure({:error, why}) when is_binary(why), do: why
  defp failure({:error, _}), do: "wake failed"
  defp failure(_), do: nil

  defp finish(r, state, turn, note) do
    with {:ok, [_]} <- change(r, state, turn, note) do
      Queue.locked(r.household, fn -> advance(Queue.task(r.household, r.task)) end)
    end
  end

  # A task waiting on another starts nothing here until the last wait
  # clears (sunna/queue#56).
  def advance(%{waits_on: [_ | _]}), do: :ok

  def advance(%{task: %{status: "open", household_id: h} = task, layers: layers}) do
    backlog? = Queue.backlog_place?(task)

    for a <- List.flatten(layers), a.view in ["ready", "active", "blocked", "failed"] do
      cond do
        # In a task with a backlog place only the platform's own steps
        # start here; her steps are her line's (sunna/work#9).
        backlog? and not (one_turn?(a) and platform?(a)) -> :ok
        one_turn?(a) -> reconcile(task, a, latest(h, a))
        true -> start_on_line(task, a)
      end
    end

    :ok
  end

  def advance(_), do: :ok

  @doc """
  Starts one step of this module's, as its holder's line chose it in a
  task with a backlog place (sunna/work#9): the same run as `advance/1`
  gives it in a task without one. The caller holds the household lock.
  """
  def start_one(%{task: %{status: "open", household_id: h} = task}, a) do
    if one_turn?(a), do: reconcile(task, a, latest(h, a))
    :ok
  end

  def start_one(_page, _a), do: :ok

  # A step whose run is its holder's line's (a draft, a review) is started
  # there, by who holds it (sunna/work#9).
  defp start_on_line(t, %{view: "ready"} = a) do
    Work.start_step(t.household_id, t.number, a.act_id)
  end

  defp start_on_line(_, _), do: :ok

  defp reconcile(t, %{view: "ready"} = a, nil), do: claim(t, a, nil, @job, "Scheduled step")
  defp reconcile(_, _, nil), do: :ok

  defp reconcile(t, a, %{state: "claimed"} = r) do
    activate(t, a, r.reason)
    if abandoned?(r), do: cut(r, "job left behind")
  end

  defp reconcile(_, _, %{state: "running"}), do: :ok
  defp reconcile(t, a, %{state: "cut"} = r), do: claim(t, a, r, @job, "Retry after #{r.run_id}")

  # A step put back to waiting after its run ended (a reopen, a review's
  # return, or an earlier step's reopen, sunna/queue#47) starts again
  # under a new run, never moved again by the run that ended
  # (sunna/checkins#14): one that failed or was blocked, or the
  # platform's, which takes no turn, done or skipped.
  defp reconcile(t, %{view: "ready"} = a, %{state: state} = r)
       when state in ["failed", "blocked"],
       do: claim(t, a, r, @job, "Again after #{r.run_id}")

  defp reconcile(t, %{view: "ready"} = a, %{state: state, turn: nil} = r)
       when state in ["done", "thread", "skipped"] do
    if platform?(a),
      do: claim(t, a, r, @job, "Again after #{r.run_id}"),
      else: moved_by_run(t, a, r)
  end

  defp reconcile(_, %{status: status}, %{state: status}), do: :ok
  defp reconcile(t, a, r), do: moved_by_run(t, a, r)

  # The step moved as its live run ended.
  defp moved_by_run(t, a, r) do
    note = "#{Work.checkin_run_describe(r)} #{r.reason}"

    case r.state do
      "failed" ->
        move(t, a, C.FailActivity, what: note)

      "blocked" ->
        move(t, a, C.BlockActivity, reason: note)

      "skipped" ->
        move(t, a, C.SkipActivity, note: note)

      # A run with no turn that ended with its result ("thread" on a run
      # recorded before the generic name).
      done when done in ["done", "thread"] ->
        with :ok <- move(t, a, C.FinishActivity, note: note),
             :ok <- fill_result(t, a, r),
             do: advance(Queue.task(t.household_id, t.number))

      # Finished, the next layer's steps start by who holds them
      # (sunna/work#9).
      _ ->
        with :ok <- move(t, a, C.FinishActivity, note: note),
             do: advance(Queue.task(t.household_id, t.number))
    end
  end

  # A run with no turn finishes with its result in the slot its artifact
  # names (sunna/checkins#8: the thread, in the slot `thread`): every
  # step of the task left on that open slot is given it, so a review a
  # gate act added on it reads it and may be decided.
  defp fill_result(t, a, %{reason: result}) when is_binary(result) do
    with %{artifact: kind} when is_atom(kind) and kind not in [nil, :none] <- manifest(a),
         slot = Atom.to_string(kind),
         true <- open_slot?(Queue.task(t.household_id, t.number), slot) do
      c = %C.FillSlot{
        actor: @job,
        at: Clock.now(),
        id: t.household_id,
        task: t.number,
        slot: slot,
        artifact: result
      }

      with {:ok, _} <- Queue.dispatch_move(c), do: :ok
    else
      _ -> :ok
    end
  end

  defp fill_result(_t, _a, _r), do: :ok

  defp open_slot?(%{layers: layers}, slot),
    do: Enum.any?(List.flatten(layers), &(&1.artifact == "slot:" <> slot))

  defp open_slot?(_page, _slot), do: false

  defp abandoned?(r) do
    DateTime.diff(Clock.now(), r.at) > 120 and
      not Scope.platform(fn ->
        Enum.any?([@worker, @older], fn w ->
          Enum.any?(Jobs.attempts(w, %{"run_id" => r.run_id}), &carrying?/1)
        end)
      end)
  end

  defp carrying?({"executing", %DateTime{} = at}),
    do: DateTime.diff(Clock.now(), at) <= Config.fetch!(:sunna, :work_job_orphaned_minutes) * 60

  defp carrying?({state, _}), do: state in ~w(available scheduled retryable executing)

  @doc "End a run that failed before reaching the resident, subject to the same start fence."
  def cut(r, why),
    do:
      finish(
        r,
        if(r.retries >= Config.fetch!(:sunna, :work_run_retries), do: "blocked", else: "cut"),
        nil,
        why
      )

  defp claim(t, a, prior, actor, note) do
    h = t.household_id

    ref = %{
      id: holder(h, a),
      household: h,
      task: t.number,
      act: a.act_id,
      run_id: prior && prior.run_id
    }

    with {:ok, [r]} <- change(ref, "claim", nil, note, actor, counted(t, a)),
         :ok <- activate(t, a, note),
         {:ok, _} <- Jobs.enqueue(@worker, %{"checkin_step" => r.id, "run_id" => r.run_id}) do
      :ok
    end
  end

  # Her run of a check-in in a task with a backlog place, which only her
  # line starts (a check-in opened by hand), is counted as any run of her
  # line's (sunna/work#9): against her places, her household's and the
  # day's runs, the day her local one at the claim. A scheduled task's,
  # and the platform's, run outside them.
  defp counted(t, a) do
    with true <- Queue.backlog_place?(t),
         false <- platform?(a),
         id when is_binary(id) <- Rules.assignee_resident_id(a.assignee) do
      %{"counted" => true, "day" => id |> Schedules.local_now() |> SunnaClock.local_day()}
    else
      _ -> nil
    end
  end

  defp activate(_, %{status: "active"}, _), do: :ok

  defp activate(t, %{status: s} = a, note) when s in ["blocked", "failed"] do
    with :ok <- move(t, a, C.ReopenActivity, note: note), do: move(t, a, C.TakeActivity, [])
  end

  defp activate(t, a, _), do: move(t, a, C.TakeActivity, [])

  defp move(t, a, type, attrs) do
    c =
      struct!(
        type,
        [actor: @job, id: t.household_id, task: t.number, act: a.act_id, at: Clock.now()] ++ attrs
      )

    with {:ok, _} <- Queue.dispatch_move(c), do: :ok
  end

  @doc """
  Expiry (sunna/checkins#5): each run still live with no turn started is
  cut, then the task is settled and dropped as the platform, the drop's
  note naming the occurrence whose claim expired it. Each part can run
  again.
  """
  def expire(t, why) do
    h = t.household_id
    page = Queue.task(h, t.number)

    with :ok <- stop_unstarted(page, "cut", why), do: drop(h, t.number, why)
  end

  # Settlement then drop (sunna/queue#37).
  defp drop(h, n, why), do: Queue.drop_settled(h, n, @job, why)

  defp stop_unstarted(page, action, why) do
    Enum.reduce_while(List.flatten(page.layers), :ok, fn a, _ ->
      case latest(page.task.household_id, a) do
        %{state: "claimed"} = r -> stop_run(r, action, why)
        _ -> {:cont, :ok}
      end
    end)
  end

  defp stop_run(r, action, why) do
    case change(r, action, nil, why) do
      {:ok, [_]} -> {:cont, :ok}
      {:error, %{site: :sunna_checkin_run_fence}} -> {:cont, :ok}
      err -> {:halt, err}
    end
  end

  @doc """
  A skip, block or drop on a task a schedule opened, by the queue's
  ordinary rules (sunna/checkins#9): the step's live run is ended first,
  which its fence refuses once a turn has started under it.
  """
  def manual(h, c) do
    if Oneiroi.Commanded.Middleware.Actor.problems(c) == [] do
      Queue.locked(h, fn -> manual_move(Queue.task(h, c.task), c) end)
    else
      refused("A decision needs a note")
    end
  end

  @doc """
  What `manual/2` checks before it ends a run or moves the task
  (sunna/queue#22), with nothing written: `:ok` when the move would go on
  to the task's own check, else the refusal it would give.
  """
  def manual_check(h, c) do
    if Oneiroi.Commanded.Middleware.Actor.problems(c) == [],
      do: manual_ok(Queue.task(h, c.task), c),
      else: refused("A decision needs a note")
  end

  # One check for the press and the read (sunna/queue#22); the move's own
  # refusal comes before any run is ended (sunna/queue#42).
  defp manual_ok(%{task: %{status: status}}, _) when status != "open",
    do: refused("The task is closed")

  defp manual_ok(_page, %C.DropTask{} = c), do: Commands.task_refusal(c)

  defp manual_ok(page, c) do
    case Enum.find(List.flatten(page.layers), &(&1.act_id == c.act)) do
      nil -> refused("Name a step of this task")
      a -> run_ok(if(one_turn?(a), do: latest(c.id, a)), c)
    end
  end

  defp run_ok(%{state: state}, c) when state in ["running", "claimed"],
    do: Commands.task_refusal(c)

  defp run_ok(%{state: state}, _) when state in ["completed", "done", "thread", "skipped"],
    do: refused("This step has finished")

  defp run_ok(_run, _c), do: :ok

  defp manual_move(page, %C.DropTask{} = c) do
    with :ok <- manual_ok(page, c),
         :ok <- stop_unstarted(page, "blocked", c.note),
         {:ok, _} <- Queue.dispatch_move(c),
         do: :ok
  end

  defp manual_move(page, c) do
    with :ok <- manual_ok(page, c) do
      a = Enum.find(List.flatten(page.layers), &(&1.act_id == c.act))
      manual_then_advance(a, c)
    end
  end

  # A skip can open the next layer, whose steps the schedule starts.
  defp manual_then_advance(a, c) do
    with :ok <- manual_step(if(one_turn?(a), do: latest(c.id, a)), c),
         do: advance(Queue.task(c.id, c.task))
  end

  # The move's own refusal comes before its run is ended (sunna/queue#42).
  defp manual_step(%{state: state} = r, c) when state in ["running", "claimed"] do
    action = if is_struct(c, C.BlockActivity), do: "blocked", else: "skipped"

    with :ok <- Commands.task_refusal(c),
         {:ok, [_]} <- change(r, action, nil, Map.get(c, :note) || Map.get(c, :reason), c.actor),
         {:ok, _} <- Queue.dispatch_move(c),
         do: :ok
  end

  defp manual_step(%{state: state}, _) when state in ["completed", "done", "thread", "skipped"],
    do: refused("This step has finished")

  defp manual_step(_, c), do: with({:ok, _} <- Queue.dispatch_move(c), do: :ok)

  @doc """
  A retry (sunna/checkins#5): a reopen of a failed or blocked step of the
  occurrence's own task, reading its last run first, in the one path that
  claims its next run. By the task's owner or a witness, or the step's
  holder where her plugin gives her one (`returns.retry`) or the bell
  names her failed run (`expected`, brain#89).
  """
  def retry(h, n, act, note, actor, expected \\ nil) do
    Queue.locked(h, fn ->
      page = Queue.task(h, n)
      a = Enum.find(List.flatten(page.layers), &(&1.act_id == act))
      retry_step(page.task, a, note, actor, expected)
    end)
  catch
    :exit, reason ->
      {:error,
       Error.caught(:sunna_dispatch_failed, :sunna_checkin_run_unreadable, reason,
         named: "Run #{expected || "#{h}/#{n}/#{act}"} could not be read"
       )}
  end

  @doc """
  What a retry checks before it claims a run or reopens the step
  (sunna/queue#22), with nothing written: `:ok` for a run it would claim,
  `:line` for a step it reopens as the queue does (whose own check the
  caller runs), or the refusal `retry/6` would give.
  """
  def retry_check(h, n, act, note, actor) do
    page = Queue.task(h, n)
    a = page && Enum.find(List.flatten(page.layers), &(&1.act_id == act))

    case page && retry_ok(page.task, a, note, actor, nil) do
      {:ok, _r} -> :ok
      :line -> :line
      nil -> refused("Unknown step")
      refused -> refused
    end
  end

  defp retry_step(t, a, note, actor, expected) do
    case retry_ok(t, a, note, actor, expected) do
      {:ok, r} -> claim(t, a, r, actor, "Retry #{r.run_id}: #{note}")
      :line -> reopen_on_line(t, a, note, actor)
      refused -> refused
    end
  end

  defp retry_ok(%{status: "dropped"} = t, _, _, _, _),
    do: refused(t.note || "The task was dropped")

  defp retry_ok(_, nil, _, _, _), do: refused("Unknown step")

  # A finished step is put back only past the one check its Reopen and a
  # review's return ask too (sunna/queue#47), in its words, before its run
  # is judged: a done or skipped check-in reply is refused whether or not
  # a run of it can be read, naming the run where one can. One its plugin lets reopen reopens as the
  # queue reopens it; a failed or blocked one reads its last run.
  defp retry_ok(t, a, note, actor, expected) do
    cond do
      refused = Rules.gates_reopen_refusal(a) -> {:error, finished_by(refused, t, a)}
      is_nil(expected) and a.status in ["done", "skipped"] -> :line
      one_turn?(a) -> retry_run(t, a, latest(t.household_id, a), note, actor, expected)
      true -> :line
    end
  end

  defp retry_run(_t, a, nil, _note, _actor, expected), do: unreadable(expected || a.act_id)

  defp retry_run(_t, _a, r, _note, _actor, expected)
       when is_binary(expected) and expected != r.run_id,
       do: Work.checkin_run_refuse(r)

  defp retry_run(t, a, r, note, actor, expected) do
    cond do
      not authorized?(actor, t, a, r, expected) ->
        refused("Only the task's owner, a witness or the step's holder may retry")

      not retry_note?(note) ->
        refused("A retry needs a note")

      a.status not in ["failed", "blocked"] ->
        Work.checkin_run_refuse(r)

      true ->
        {:ok, r}
    end
  end

  # The one check's words, then the run that finished the step where one
  # can be read (sunna/checkins#5): a reply with no run, as in a task
  # opened by hand, says the check's words alone.
  defp finished_by(e, t, a) do
    case one_turn?(a) && latest(t.household_id, a) do
      %{} = r ->
        named = Keyword.fetch!(e.details, :named)

        %{
          e
          | details: Keyword.put(e.details, :named, "#{named}: #{Work.checkin_run_describe(r)}")
        }

      _none ->
        e
    end
  end

  # A line's step reopens as the queue reopens it, then its line starts it.
  defp reopen_on_line(t, a, note, actor) do
    c = %C.ReopenActivity{
      id: t.household_id,
      actor: actor,
      at: Clock.now(),
      task: t.number,
      act: a.act_id,
      note: note
    }

    with {:ok, _} <- Queue.dispatch_move(c),
         do: advance(Queue.task(t.household_id, t.number))
  end

  defp retry_note?(note), do: is_binary(note) and String.trim(note) != ""

  defp authorized?(%{kind: :witness}, _, _, _, _), do: true

  defp authorized?(actor, t, a, r, expected) do
    mine = Rules.assignee_of_actor(actor)

    cond do
      is_nil(mine) -> false
      mine == t.owner -> true
      mine != a.assignee -> false
      is_binary(expected) and actor.id == r.id -> true
      true -> match?(%{returns: %{retry: :holder}}, manifest(a))
    end
  end

  defp refused(words),
    do: {:error, Error.new(:sunna_queue_not_ready, :sunna_checkin_retry, named: words)}

  defp unreadable(id), do: refused("Run #{id} could not be read")

  # ---- the run's delivery: its plugin's ----

  def perform(%{"checkin_step" => id, "run_id" => run_id}, _older \\ nil) do
    with %{state: "claimed"} = r <- work(id).checkin_runs[run_id],
         %{task: %{status: "open"}, layers: layers} = page <- Queue.task(r.household, r.task),
         %{status: "active"} = a <- Enum.find(List.flatten(layers), &(&1.act_id == r.act)) do
      deliver(r, a, ctx(r, a, page))
    else
      _ -> :ok
    end
  end

  defp deliver(r, a, ctx) do
    m = manifest(a)

    with nil <- unwakeable(m, r),
         nil <- nothing_to_do(m, ctx) do
      run(r, a, m, ctx)
    else
      reason -> finish(r, "skipped", nil, reason)
    end
  end

  # A plugin that skips a step its holder cannot be woken for
  # (sunna/checkins#5): held, not open or inactive, named.
  defp unwakeable(%{run: %{unwakeable: :skip}}, r), do: decline(r.id)
  defp unwakeable(_, _), do: nil

  defp nothing_to_do(%{nothing_to_do: true, impl: impl}, ctx) do
    case impl.nothing_to_do(ctx) do
      {:yes, words} -> words
      :no -> nil
    end
  end

  defp nothing_to_do(_, _), do: nil

  defp run(r, a, %{impl: impl}, ctx) do
    if platform?(a) do
      case opened(r, impl, ctx) do
        {:ok, ctx} -> platform_result(r, impl.run_step(ctx))
        {:finish, note} -> finish(r, "done", nil, note)
        error -> cut(r, failure(error))
      end
    else
      answer(r, impl.run_step(ctx))
    end
  end

  defp platform_result(r, {:ok, result}), do: finish(r, "done", nil, result)
  defp platform_result(r, error), do: cut(r, failure(error))

  # The plugin's opening (sunna/checkins#8): what it fixes for the run is
  # recorded on it before the delivery, once; a run that already carries
  # it (a retry's claim carries its predecessor's) is not opened again.
  defp opened(%{data: %{} = data}, _impl, ctx), do: {:ok, put_in(ctx, [:run, :recorded], data)}

  defp opened(r, impl, ctx) do
    if Code.ensure_loaded?(impl) and function_exported?(impl, :opening, 1) do
      with {:ok, %{} = data} <- impl.opening(ctx),
           {:ok, [_]} <- change(r, "opened", nil, nil, @job, data),
           do: {:ok, put_in(ctx, [:run, :recorded], data)}
    else
      {:ok, ctx}
    end
  end

  # A function another part provides, named through a variable until it is
  # there (sunna/checkins#5): the runs part's start and settled drop.

  defp answer(_, {:error, %{site: :sunna_checkin_run_fence}} = refusal), do: refusal
  defp answer(_, {:error, %{kind: :brain_session_busy}}), do: {:snooze, 60}
  defp answer(_, :ok), do: :ok
  defp answer(_, {:ok, _}), do: :ok
  defp answer(r, {:skip, reason}), do: finish(r, "skipped", nil, reason)

  defp answer(r, {:error, %{site: :sunna_house_wake_inactive}}),
    do: finish(r, "skipped", nil, "inactive")

  defp answer(r, error) do
    case work(r.id).checkin_runs[r.run_id] do
      %{turn: turn} when is_binary(turn) -> :ok
      _ -> cut(r, failure(error))
    end
  end

  defp decline(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] ->
        if AgathosDaimon.held?(id), do: "held"

      {:ok, %{state: "active"}} ->
        "not open"

      _ ->
        "inactive"
    end
  end

  # ---- what a plugin is handed (the Plugin behaviour's ctx) ----

  defp ctx_of(r) do
    page = Queue.task(r.household, r.task)
    a = Enum.find(List.flatten(page.layers), &(&1.act_id == r.act))
    if a, do: ctx(r, a, page)
  end

  @doc false
  def ctx(r, a, page) do
    task = page.task
    s = task.checkin || %{}
    timing = Queue.task_timing(task) || timing(s)

    %{
      household_id: task.household_id,
      task: %{number: task.number, title: task.title, timing: timing, owner: task.owner},
      act: %{
        id: a.act_id,
        plugin: Rules.plugins_key(a),
        holder: a.assignee,
        slot: Map.get(a, :slot),
        artifact: Map.get(a, :artifact),
        settings: settings(task, a, s)
      },
      run: %{id: r.run_id, number: r.number, holder: r.id, recorded: Map.get(r, :data)},
      resident_id: Rules.assignee_resident_id(a.assignee),
      state: %{},
      slots: slots(page, a)
    }
  end

  # The task's timing (sunna/queue#36), read off the snapshot of a task
  # opened before the task carried it.
  defp timing(%{"instant" => i, "zone" => z}),
    do: %{scheduled_for: i, time_zone: z, closes_at: nil}

  defp timing(_), do: nil

  @doc "A task's local day and HH:MM from its timing, or nils with none."
  def local(%{scheduled_for: i, time_zone: z}) when is_binary(i) and is_binary(z) do
    {:ok, at, _} = DateTime.from_iso8601(i)
    local = DateTime.shift_zone!(at, z)

    %{
      day: Date.to_iso8601(DateTime.to_date(local)),
      time: local |> DateTime.to_time() |> Calendar.strftime("%H:%M"),
      zone: z
    }
  end

  def local(%{"scheduled_for" => i, "time_zone" => z}),
    do: local(%{scheduled_for: i, time_zone: z})

  def local(_), do: %{day: nil, time: nil, zone: nil}

  # A step's settings (sunna/queue#36): the task's own where it carries
  # them, else the step's frozen ones in a task no schedule opened (one
  # opened by hand), else the snapshot's (the schedule's, then the
  # holder's own).
  defp settings(task, a, s) do
    case {Map.get(task, :settings), Map.get(a, :settings)} do
      {%{} = by_step, _} when is_map_key(by_step, a.act_id) ->
        by_step[a.act_id]

      {_, %{} = own} when map_size(own) > 0 and map_size(s) == 0 ->
        own

      _ ->
        base =
          Map.merge(
            %{"name" => s["key"], "label" => s["label"]},
            Map.reject(%{"words" => s["prompt"], "parts" => s["parts"]}, fn {_, v} ->
              is_nil(v)
            end)
          )

        id = Rules.assignee_resident_id(a.assignee)

        case Enum.find(s["recipients"] || [], &(&1["id"] == id)) do
          nil -> base
          mine -> Map.merge(base, %{"words" => mine["prompt"], "parts" => mine["parts"]})
        end
    end
  end

  # What earlier steps left for this one (sunna/checkins#8): each done step
  # with no turn gives its result under its artifact's name; a step given
  # a citation in its slot has it.
  defp slots(page, a) do
    h = page.task.household_id

    earlier =
      for b <- List.flatten(page.layers),
          b.act_id != a.act_id,
          b.status == "done",
          platform?(b),
          %{artifact: kind} when is_atom(kind) and kind != :none <- [manifest(b)],
          %{reason: result} when is_binary(result) <- [latest(h, b)],
          into: %{},
          do: {Atom.to_string(kind), result}

    case {Map.get(a, :slot), Map.get(a, :artifact)} do
      {slot, "slot:" <> _} when is_binary(slot) -> earlier
      {slot, cited} when is_binary(slot) and is_binary(cited) -> Map.put(earlier, slot, cited)
      _ -> earlier
    end
  end
end
