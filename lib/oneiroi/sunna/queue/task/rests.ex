defmodule Oneiroi.Sunna.Queue.Task.Rests do
  @moduledoc """
  A step resting on its own open questions, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136, sunna#225).

  A run of the step ends while one of its questions is open: the
  platform's `RestStep` rests it (`rested` on its activity), so no line
  offers or wakes it again. Nothing when no question of its is open, when
  it is not pending or active, or when it already rests. Its status, its
  holder and its view stay as they were.

  **What lifts it.** Every other command on the task goes through
  `around/4`: once it is decided, each resting step its events touch is
  lifted after them (`RestLifted`): its questions all closed (the last
  open one answered or withdrawn: cause `questions closed`), or a move on
  it (its status, holder, hand-off or layer changed, its removal, or any
  other event naming it: cause `move`). Asking another question beside
  it, a supersession (the new question holds it as the old one did), a
  question's routing and the binding's own transitions lift nothing.
  What arrives from outside the task's stream (a post, a line, a letter
  to her coder citing it) is the caller's `LiftRest`, naming its cause.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [activity: 3, open_on: 2, put_act: 3]

  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules.Graph, as: G
  alias Oneiroi.Sunna.Commands.Queue, as: C

  # Events naming a resting step that lift nothing (sunna#225): another
  # question asked beside it or one routed, the binding's own
  # transitions, and this part's own.
  @keeps [
    E.QuestionAsked,
    E.QuestionRouted,
    E.StepBound,
    E.BindingSettled,
    E.BindingEnded,
    E.BindingResumed,
    E.LimitBlockRefused,
    E.StepRested,
    E.RestLifted
  ]

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.RestStep, C.LiftRest]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.StepRested, E.RestLifted]

  # ---- execute ----

  # A run of it ended: it rests while a question of its own is open.
  def execute(%{} = s, %C.RestStep{} = c) do
    with {:ok, _task, act} <- activity(s, c.task, c.act),
         true <- act.status in ["pending", "active"],
         nil <- Map.get(act, :rested),
         [_ | _] = open <- open_on(s, act.id) do
      %E.StepRested{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        questions: open,
        run: c.run
      }
    else
      _nothing -> []
    end
  end

  # Something arrived for these steps from outside the task's stream:
  # each that rests is lifted, each other nothing.
  def execute(%{} = s, %C.LiftRest{} = c) do
    for id <- List.wrap(c.acts),
        %{rested: true} = act <- [s.acts[id]],
        act.task == c.task,
        do: lifted(c, act.task, id, c.cause)
  end

  # ---- apply ----

  def apply(%{} = s, %E.StepRested{} = e), do: put_act(s, e.act, rested: true)

  def apply(%{} = s, %E.RestLifted{} = e) do
    if Map.has_key?(s.acts, e.act), do: put_act(s, e.act, rested: nil), else: s
  end

  # ---- every other move ----

  @doc """
  Runs `decide`, then puts a `RestLifted` after its events for each
  resting step they touch: its questions all closed, or a move on it. A
  refusal stays a refusal; a move that touches no resting step adds
  nothing. `fold` folds an event as the aggregate does.
  """
  @spec around(map(), struct(), (map(), struct() -> term()), (map(), struct() -> map())) ::
          term()
  def around(%{} = s, c, decide, fold) do
    resting = for {id, %{rested: true}} <- s.acts, do: id

    case decide.(s, c) do
      {:error, _} = refused ->
        refused

      decided when resting == [] ->
        decided

      decided ->
        with_lifts(s, c, resting, decided, fold)
    end
  end

  defp with_lifts(s, c, resting, decided, fold) do
    events = List.wrap(decided)
    later = Enum.reduce(events, s, &fold.(&2, &1))

    lifts =
      for id <- resting,
          cause = cause(s, later, id, events),
          do: lifted(c, s.acts[id].task, id, cause)

    if lifts == [], do: decided, else: events ++ lifts
  end

  defp lifted(c, task, act, cause),
    do: %E.RestLifted{actor: c.actor, at: c.at, id: c.id, task: task, act: act, cause: cause}

  # Why a resting step is lifted by these events, or nil.
  defp cause(before, later, id, events) do
    cond do
      moved?(before, later, id) -> "move"
      named?(events, id) -> "move"
      open_on(later, id) == [] -> "questions closed"
      true -> nil
    end
  end

  defp named?(events, id),
    do: Enum.any?(events, &(&1.__struct__ not in @keeps and Map.get(&1, :act) == id))

  defp moved?(before, later, id) do
    case {before.acts[id], later.acts[id]} do
      {a, %{} = b} ->
        Map.take(a, [:status, :assignee, :handed_off]) !=
          Map.take(b, [:status, :assignee, :handed_off]) or
          layer(before, a) != layer(later, b)

      {_a, nil} ->
        true
    end
  end

  defp layer(s, act) do
    case s.tasks[act.task] do
      %{} = task -> G.layer_of(task, act.id)
      nil -> nil
    end
  end
end
