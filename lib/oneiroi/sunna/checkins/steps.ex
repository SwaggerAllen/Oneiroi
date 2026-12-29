defmodule Oneiroi.Sunna.Checkins.Steps do
  @moduledoc """
  Schedule-driven task moves (sunna#261). Line serializes the decision.
  Task moves reflect that decision and are repairable from it on a tick.
  The household lock orders opening, expiry and repair with task moves.
  """
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.ChangeCheckinRun
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work
  alias Oneiroi.Sunna.Work.Line

  @job Actor.new(:job, "checkins")
  @house :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"
  @resident :"Elixir.Oneiroi.Sunna.Work.Worker"

  def work(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Line, "work-#{id}")

  defp holder(h, %{type: "checkin-thread"}), do: h
  defp holder(_, %{assignee: "resident:" <> id}), do: id

  defp latest(h, a) do
    s = work(holder(h, a))
    s.checkin_runs[s.checkin_steps[{h, a.act_id}]]
  end

  defp change(r, action, turn, reason, actor \\ @job) do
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
      reason: reason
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
      s = Queue.task(r.household, r.task).task.checkin
      _ = record_wake(r, s)
      :ok
    end
  end

  defp record_wake(r, %{"kind" => "house"} = s) do
    thread = "threads/checkin-#{s["day"]}-#{s["key"]}"
    Wake.log_run(r.id, "checkin", [%{kind: "post", thread: thread}], household_id: r.household)
  end

  defp record_wake(r, s),
    do: Wake.log_run(r.id, "checkin", [%{kind: "checkin", key: s["key"], day: s["day"]}])

  def ended(id, run_id, turn, result) do
    state = if match?({:ok, _}, result), do: "completed", else: "failed"
    finish(work(id).checkin_runs[run_id], state, turn, failure(result))
  end

  defp failure({:error, %{kind: k}}), do: to_string(k)
  defp failure({:error, _}), do: "wake failed"
  defp failure(_), do: nil

  defp finish(r, state, turn, note) do
    with {:ok, [_]} <- change(r, state, turn, note) do
      Queue.locked(r.household, fn -> advance(Queue.task(r.household, r.task)) end)
    end
  end

  def advance(%{task: %{status: "open", household_id: h} = task, layers: layers}) do
    for a <- List.flatten(layers), a.view in ["ready", "active", "blocked", "failed"] do
      reconcile(task, a, latest(h, a))
    end

    :ok
  end

  def advance(_), do: :ok

  defp reconcile(t, %{view: "ready"} = a, nil), do: claim(t, a, nil, @job, "Scheduled check-in")
  defp reconcile(_, _, nil), do: :ok

  defp reconcile(t, a, %{state: "claimed"} = r) do
    activate(t, a, r.reason)
    if abandoned?(t, r), do: cut(r, "job left behind")
  end

  defp reconcile(_, _, %{state: "running"}), do: :ok
  defp reconcile(t, a, %{state: "cut"} = r), do: claim(t, a, r, @job, "Retry after #{r.run_id}")
  defp reconcile(_, %{status: status}, %{state: status}), do: :ok

  defp reconcile(t, a, r) do
    note = "#{Work.checkin_run_describe(r)} #{r.reason}"

    case r.state do
      "failed" ->
        move(t, a, C.FailActivity, what: note)

      "blocked" ->
        move(t, a, C.BlockActivity, reason: note)

      "skipped" ->
        move(t, a, C.SkipActivity, note: note)

      "thread" ->
        with :ok <- move(t, a, C.FinishActivity, note: note),
             do: advance(Queue.task(t.household_id, t.number))

      _ ->
        move(t, a, C.FinishActivity, note: note)
    end
  end

  defp worker(%{checkin: %{"kind" => "house"}}), do: @house
  defp worker(_), do: @resident

  defp abandoned?(t, r) do
    DateTime.diff(Clock.now(), r.at) > 120 and
      not Scope.platform(fn ->
        Enum.any?(Jobs.attempts(worker(t), %{"run_id" => r.run_id}), &carrying?/1)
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

    with {:ok, [r]} <- change(ref, "claim", nil, note, actor),
         :ok <- activate(t, a, note),
         {:ok, _} <- Jobs.enqueue(worker(t), %{"checkin_step" => r.id, "run_id" => r.run_id}) do
      :ok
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

  def expire(t, why) do
    h = t.household_id
    page = Queue.task(h, t.number)

    with :ok <- stop_unstarted(page, "cut", why),
         {:ok, _} <-
           Queue.dispatch_move(%C.DropTask{
             id: h,
             actor: @job,
             at: Clock.now(),
             task: t.number,
             note: why
           }),
         do: :ok
  end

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

  def manual(h, c) do
    if Oneiroi.Commanded.Middleware.Actor.problems(c) == [] do
      Queue.locked(h, fn -> manual_move(Queue.task(h, c.task), c) end)
    else
      refused("A decision needs a note")
    end
  end

  @doc """
  What `manual/2` checks before it changes a run or moves the task
  (sunna/queue#22), with nothing written: `:ok` when the move would go on
  to the task's own check, else the refusal it would give.
  """
  def manual_check(h, c) do
    if Oneiroi.Commanded.Middleware.Actor.problems(c) == [],
      do: manual_ok(Queue.task(h, c.task), c),
      else: refused("A decision needs a note")
  end

  defp manual_ok(_, %{actor: %{kind: k}}) when k != :witness,
    do: refused("Only a witness may change this check-in")

  defp manual_ok(%{task: %{status: status}}, _) when status != "open",
    do: refused("Check-in task is closed")

  defp manual_ok(_page, %C.DropTask{}), do: :ok

  defp manual_ok(page, c) do
    a = Enum.find(List.flatten(page.layers), &(&1.act_id == c.act))

    cond do
      is_nil(a) or a.type == "checkin-thread" ->
        refused("Name a resident's check-in step")

      is_struct(c, C.BlockActivity) and
          (not is_nil(c.waits_on) or not Rules.words?(c.reason, 500)) ->
        refused("Block with a reason and no task wait")

      match?(%{state: s} when s in ["completed", "thread", "skipped"], latest(c.id, a)) ->
        refused("This step has finished")

      true ->
        :ok
    end
  end

  # One check for the press and the read (sunna/queue#22): `manual_ok/2`.
  defp manual_move(page, %C.DropTask{} = c) do
    with :ok <- manual_ok(page, c),
         :ok <- stop_unstarted(page, "blocked", c.note),
         {:ok, _} <- Queue.dispatch_move(c),
         do: :ok
  end

  defp manual_move(page, c) do
    with :ok <- manual_ok(page, c) do
      a = Enum.find(List.flatten(page.layers), &(&1.act_id == c.act))
      manual_step(latest(c.id, a), c)
    end
  end

  defp manual_step(%{state: state} = r, c) when state in ["running", "claimed"] do
    action = if is_struct(c, C.BlockActivity), do: "blocked", else: "skipped"

    with {:ok, [_]} <- change(r, action, nil, Map.get(c, :note) || Map.get(c, :reason), c.actor),
         {:ok, _} <- Queue.dispatch_move(c),
         do: :ok
  end

  defp manual_step(%{state: state}, _) when state in ["completed", "thread", "skipped"],
    do: refused("This step has finished")

  defp manual_step(_, c), do: with({:ok, _} <- Queue.dispatch_move(c), do: :ok)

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
  What a retry checks before it claims a run (sunna/queue#22), with
  nothing written: `:ok`, or the refusal `retry/6` would give.
  """
  def retry_check(h, n, act, note, actor) do
    page = Queue.task(h, n)
    a = page && Enum.find(List.flatten(page.layers), &(&1.act_id == act))

    case page && retry_ok(page.task, a, note, actor, nil) do
      {:ok, _r} -> :ok
      nil -> refused("Unknown check-in step")
      refused -> refused
    end
  end

  defp retry_step(t, a, note, actor, expected) do
    with {:ok, r} <- retry_ok(t, a, note, actor, expected),
         do: claim(t, a, r, actor, "Retry #{r.run_id}: #{note}")
  end

  defp retry_ok(%{status: "dropped"} = t, _, _, _, _),
    do: refused(t.note || "Check-in task dropped")

  defp retry_ok(_, nil, _, _, _), do: refused("Unknown check-in step")

  defp retry_ok(t, a, note, actor, expected) do
    r = latest(t.household_id, a)

    cond do
      is_nil(r) ->
        unreadable(expected || a.act_id)

      expected && expected != r.run_id ->
        Work.checkin_run_refuse(r)

      not authorized?(actor, r, expected) ->
        refused("Only a witness or the failed turn's resident may retry")

      not retry_note?(note) ->
        refused("A retry needs a note")

      a.status not in ["failed", "blocked"] ->
        Work.checkin_run_refuse(r)

      true ->
        {:ok, r}
    end
  end

  defp retry_note?(note), do: is_binary(note) and String.trim(note) != ""

  defp authorized?(%{kind: :witness}, _, _), do: true

  defp authorized?(%{kind: :resident, id: id}, %{id: id}, expected) when is_binary(expected),
    do: true

  defp authorized?(_, _, _), do: false

  defp refused(words),
    do: {:error, Error.new(:sunna_queue_not_ready, :sunna_checkin_retry, named: words)}

  defp unreadable(id), do: refused("Run #{id} could not be read")

  def perform(%{"checkin_step" => id, "run_id" => run_id}, house \\ nil) do
    with %{state: "claimed"} = r <- work(id).checkin_runs[run_id],
         %{task: %{status: "open"} = task, layers: layers} <- Queue.task(r.household, r.task),
         %{status: "active"} = a <- Enum.find(List.flatten(layers), &(&1.act_id == r.act)) do
      deliver(r, a, task.checkin, house)
    else
      _ -> :ok
    end
  end

  defp deliver(r, %{type: "checkin-thread"}, s, house) do
    case house.(r, s) do
      {:ok, path} -> finish(r, "thread", nil, path)
      error -> cut(r, failure(error))
    end
  end

  defp deliver(r, _, s, house) do
    case decline(r.id) do
      nil -> answer(r, if(house, do: house.(r, s), else: resident(r, s)))
      reason -> finish(r, "skipped", nil, reason)
    end
  end

  defp answer(_, {:error, %{site: :sunna_checkin_run_fence}} = refusal), do: refusal
  defp answer(_, {:error, %{kind: :brain_session_busy}}), do: {:snooze, 60}
  defp answer(_, :ok), do: :ok
  defp answer(_, {:ok, _}), do: :ok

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

  defp resident(r, s) do
    c = %{label: s["label"], time: s["time"], prompt: s["prompt"], parts: s["parts"]}
    note = Wake.checkin_note(r.id, c)

    Wake.wake_main(r.id, retry_note(r, s, note), @job,
      surface_kind: :checkin,
      wake_refs: %{checkin_run: r.run_id},
      # The witness's own words, when he wrote any, are her recall's; the
      # frame and the parts never are (kumbukumbu#249).
      recall: if(s["prompt"] in [nil, ""], do: :none, else: s["prompt"])
    )
  end

  def retry_note(%{number: 1}, _, note), do: note

  def retry_note(_, s, note),
    do: "Retry of #{s["key"]} on #{s["day"]} at #{s["time"]} #{s["zone"]}.\n" <> note
end
