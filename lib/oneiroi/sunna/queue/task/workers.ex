defmodule Oneiroi.Sunna.Queue.Task.Workers do
  @moduledoc """
  A task's worker (sunna/coder#3), a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`): her primary coder's conversation holding
  the task's coding steps. It starts when the task's first coding step (a
  step her coder holds: a decision transfer, an implement, a
  resolve-conflicts) is bound live to a conversation, by a handoff, her
  coder's own take, a pending binding settled or a binding moved; it is
  kept while every later coding step binds to the same conversation; it
  is replaced when a later one binds to another, which the binding's
  edge allows only once the worker's conversation is no longer open (a
  lost worker); and it is released when the task closes. Each is one
  event on the task's stream, written in the very command that bound or
  closed (`around/4`), so a replay writes none twice.

  Decides no command of its own; folds the task's `worker`:
  `%{resident_id, session_key, act, replaced, released}`.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides: none, its events ride on others'."
  @spec handles() :: [module()]
  def handles, do: []

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.WorkerStarted, E.WorkerReplaced, E.WorkerReleased]

  @closing [E.TaskCompleted, E.TaskDropped, E.TaskArchived]

  @doc """
  A command's events with the worker's own added after each one that
  binds a coding step live or closes the task. `fold` folds an event
  onto the state. A refusal, no events, or events that add no worker
  event pass as they came (a single event stays a single event).
  """
  @spec around(term(), map(), struct(), (map(), struct() -> map())) :: term()
  def around(result, s, _c, fold) do
    with events when events != [] <- List.wrap(result),
         true <- Enum.all?(events, &is_struct/1) do
      {_s, out} =
        Enum.reduce(events, {s, []}, fn e, {state, out} ->
          state = fold.(state, e)
          extra = worker_events(state, e)
          {Enum.reduce(extra, state, &fold.(&2, &1)), out ++ [e | extra]}
        end)

      if length(out) == length(events), do: result, else: out
    else
      _ -> result
    end
  end

  # ---- what each event means for the worker ----

  defp worker_events(s, %E.StepBound{session_key: key} = e) when is_binary(key),
    do: bound(s, e, e.resident_id, key, e.title)

  defp worker_events(s, %E.BindingSettled{} = e),
    do: bound(s, e, bound_resident(s, e.act), e.session_key, e.title)

  defp worker_events(s, %E.BindingMoved{} = e),
    do: bound(s, e, bound_resident(s, e.act), e.session_key, e.title)

  defp worker_events(s, %closing{} = e) when closing in @closing do
    case s.tasks[e.task] do
      %{worker: %{released: false} = w} ->
        [
          %E.WorkerReleased{
            actor: e.actor,
            at: e.at,
            id: e.id,
            task: e.task,
            resident_id: w.resident_id,
            session_key: w.session_key,
            how: how(closing)
          }
        ]

      _none ->
        []
    end
  end

  defp worker_events(_s, _e), do: []

  defp how(E.TaskCompleted), do: "completed"
  defp how(E.TaskDropped), do: "dropped"
  defp how(E.TaskArchived), do: "archived"

  # A coding step bound live: the task's worker started, kept or replaced.
  defp bound(s, e, resident_id, key, title) do
    with %{task: n, assignee: assignee} <- s.acts[e.act],
         {:ok, %{kind: :coder, id: hers}} <- Rules.assignee_parse(assignee),
         true <- is_binary(key) and (is_nil(resident_id) or resident_id == hers),
         %{} = task <- s.tasks[n] do
      case Map.get(task, :worker) do
        %{released: false, resident_id: ^hers, session_key: ^key} ->
          []

        %{released: false} = w ->
          [replaced(e, n, hers, key, title, w)]

        _none_or_released ->
          [started(e, n, hers, key, title)]
      end
    else
      _not_a_coding_step -> []
    end
  end

  defp started(e, n, hers, key, title),
    do: %E.WorkerStarted{
      actor: e.actor,
      at: e.at,
      id: e.id,
      task: n,
      act: e.act,
      resident_id: hers,
      session_key: key,
      title: title
    }

  defp replaced(e, n, hers, key, title, w),
    do: %E.WorkerReplaced{
      actor: e.actor,
      at: e.at,
      id: e.id,
      task: n,
      act: e.act,
      resident_id: hers,
      session_key: key,
      title: title,
      from_key: w.session_key,
      replaced: (w.replaced || 0) + 1
    }

  defp bound_resident(s, act) do
    case s.acts[act] do
      %{binding: %{resident_id: id}} -> id
      _ -> nil
    end
  end

  # ---- apply ----

  def apply(s, %E.WorkerStarted{} = e),
    do: put_worker(s, e.task, worker(e, 0))

  def apply(s, %E.WorkerReplaced{} = e),
    do: put_worker(s, e.task, worker(e, e.replaced || 0))

  def apply(s, %E.WorkerReleased{} = e) do
    case s.tasks[e.task] do
      %{worker: %{} = w} -> put_worker(s, e.task, %{w | released: true})
      _none -> s
    end
  end

  defp worker(e, replaced),
    do: %{
      resident_id: e.resident_id,
      session_key: e.session_key,
      act: e.act,
      replaced: replaced,
      released: false
    }

  defp put_worker(s, n, w) do
    case s.tasks[n] do
      nil -> s
      task -> %{s | tasks: Map.put(s.tasks, n, Map.put(task, :worker, w))}
    end
  end
end
