defmodule Oneiroi.Sunna.Rules.Graph do
  @moduledoc """
  The house queue's rules, pure (lily:design/queue-ia revision 5, §1,
  §6.1): no storage, no clock, so every rule is tested on its own and the
  aggregate only asks.

  A **task** is `%{number, status, layers}`: `status` is "open" or
  "dropped", and `layers` is an array of arrays of activity ids. Each
  layer's activities may run in parallel, and a layer opens only when every
  activity in the layer before it is done or skipped.

  An **activity** is a map with at least `id`, `task`, `status` and
  `type`. Its `status` is one of:

  - "pending": not yet taken; ready or waiting, as its layer is open or not;
  - "active", "done" or "skipped";
  - "blocked" or "failed", carried in place;
  - "listening": her own step waiting for named arrivals (sunna#216),
    carried in its open layer as an active step is: unfinished, so the
    layer does not close around it.

  A block may name the task it waits on (`waits_on`). Optional fields:
  `artifact` (what it works on), `gated`, `destination`, `action`.

  **Completion** is binary: every layer done or skipped, or the task
  dropped. Dropped counts as completion, so an abandoned blocker releases
  its waiters, as sunna#42's `release/4` does.

  **A question** is no activity (sunna#197): it is attached to one step,
  and a task's `asking` lists the steps with an open one. A layer holding
  such a step does not close, so it stays the open layer until each of
  those questions is answered, withdrawn or superseded.

  **Waiting across tasks** is a whole task's, on another task's
  completion or its release reached (sunna#144, #208): a task's `waits_on` lists the tasks it waits
  on. A wait that would make a task wait on itself, directly or through
  any chain (a→b→c→a), is refused, and so is one naming a task that
  doesn't exist. Blocks recorded before sunna#145 may name a task; none
  was live at the cutover, and nothing reads them now.
  """

  @finished ~w(done skipped)
  @gated ~w(send publish spend merge)
  # A promotion needs no review in front of it (sunna#105; the witness,
  # 2026-11-25), but one that stands there still governs it.
  @guarded @gated ++ ~w(promote-to-house)

  @doc "The activity types a review must stand in front of (§6.1); promote-to-house no longer (sunna#105)."
  def gated_types, do: @gated

  @doc "The activity types a review in front of them governs when there is one (sunna#105): the gated types and promote-to-house."
  def guarded_types, do: @guarded

  @doc "The activity types that act on a named artifact and so must name one."
  def artifact_types, do: @guarded

  @doc "Whether a task is complete: dropped, or every layer done or skipped."
  def complete?(%{status: "dropped"}, _acts), do: true
  # Folded into its source (sunna/queue#9): closed, its work there now.
  def complete?(%{status: "folded"}, _acts), do: true

  def complete?(%{layers: layers} = task, acts),
    do: Enum.all?(layers, &closed?(&1, task, acts))

  @doc "The index of a task's open layer, or nil when it is complete or dropped."
  def open_layer(%{status: "dropped"}, _acts), do: nil
  def open_layer(%{status: "folded"}, _acts), do: nil

  def open_layer(%{layers: layers} = task, acts),
    do: Enum.find_index(layers, &(not closed?(&1, task, acts)))

  # A layer closes when every activity in it is done or skipped and no
  # question attached to one of its steps is open (sunna#197): the task's
  # `asking`, the steps holding one.
  defp closed?(layer, task, acts) do
    asking = Map.get(task, :asking) || []
    Enum.all?(layer, &(finished?(acts[&1]) and &1 not in asking))
  end

  @doc """
  What an activity is, as the screens and the bell read it:

  - `:ready`: pending and in the open layer;
  - `:waiting`: pending in a later layer;
  - otherwise its own status as an atom.
  """
  def view(act, task, acts) do
    case act.status do
      "pending" -> if layer_of(task, act.id) == open_layer(task, acts), do: :ready, else: :waiting
      "listening" -> :listening
      other -> String.to_existing_atom(other)
    end
  end

  @doc "The layer index holding an activity, or nil."
  def layer_of(%{layers: layers}, id), do: Enum.find_index(layers, &(id in &1))

  @doc """
  Whether a block from `blocked_task` waiting on `target` may be set, as a
  verdict the aggregate turns into a sited error:

  - `:ok`;
  - `:no_such_task` when the target doesn't exist;
  - `:self` when it names its own task;
  - `:cycle` when the target already waits, through any chain, on
    `blocked_task`.

  A target already complete is allowed: the block clears at once (§1).
  """
  def block_ok?(tasks, acts, blocked_task, target),
    do: block_verdict(Map.keys(tasks), waits(tasks, acts), blocked_task, target)

  @doc """
  `block_ok?/4` read off the house's waits rather than its tasks
  (sunna#124): `known`, every task's number; `waits`, task → the tasks
  its live blocks wait on (`waits/2`). A task's stream holds only its own
  activities, so the waits across the house are read for it.
  """
  def block_verdict(known, waits, blocked_task, target) do
    cond do
      target not in known -> :no_such_task
      target == blocked_task -> :self
      reaches?(waits, target, blocked_task, MapSet.new()) -> :cycle
      true -> :ok
    end
  end

  @doc "Each task's waits (sunna#144), as the tasks they wait on: task → [task]."
  def waits(tasks, _acts) do
    for {n, task} <- tasks, into: %{}, do: {n, List.wrap(Map.get(task, :waits_on))}
  end

  # Whether `from` waits, through any chain of live blocks, on `to`.
  defp reaches?(waits, from, to, seen) do
    if MapSet.member?(seen, from) do
      false
    else
      seen = MapSet.put(seen, from)

      waits
      |> Map.get(from, [])
      |> Enum.any?(fn next -> next == to or reaches?(waits, next, to, seen) end)
    end
  end

  @doc """
  Whether a task waits on other tasks (sunna#144): its pending steps are
  offered by no line and read `waits on task #n`. Never a move's check:
  a person may still move them (`view/3` stays the layers' alone).
  """
  def task_waits?(%{waits_on: [_ | _]}), do: true
  def task_waits?(_task), do: false

  @doc "The words a task wait's clearing says (sunna#144), task numbers alone."
  def wait_cleared_words(on, task, "dropped"),
    do: "Task ##{on} was dropped, so task ##{task} no longer waits on it."

  def wait_cleared_words(on, task, "done"),
    do: "Task ##{on} is complete (done), so task ##{task} no longer waits on it."

  def wait_cleared_words(on, task, "release"),
    do: "Task ##{on} has reached its release, so task ##{task} no longer waits on it."

  def wait_cleared_words(on, task, "folded"),
    do: "Task ##{on} was folded, so task ##{task} no longer waits on it."

  def wait_cleared_words(on, task, _removed),
    do: "Task ##{task} no longer waits on task ##{on}."

  @doc """
  The shape rule (§6.1) over a task's layers as proposed: a gated activity
  sits only in the layer directly after one holding a review of the same
  artifact, naming the gated activity's destination and action. Returns
  the ids of the gated activities that break it; `[]` means the shape holds.
  `specs` maps id → activity spec.
  """
  def shape_errors(layers, specs) do
    layers
    |> Enum.with_index()
    |> Enum.flat_map(fn {layer, i} ->
      for id <- layer, gated?(specs[id]), not reviewed?(layers, specs, i, specs[id]), do: id
    end)
  end

  defp gated?(%{type: type}), do: type in @gated
  defp gated?(_spec), do: false

  defp reviewed?(_layers, _specs, 0, _gated), do: false

  defp reviewed?(layers, specs, i, gated) do
    layers
    |> Enum.at(i - 1)
    |> Enum.any?(fn id ->
      r = specs[id]

      r[:type] == "review" and r[:artifact] == gated[:artifact] and
        r[:destination] == gated[:destination] and r[:action] == gated[:type]
    end)
  end

  defp finished?(%{status: status}), do: status in @finished
  defp finished?(nil), do: false
end
