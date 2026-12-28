defmodule Oneiroi.Sunna.Queue.Release do
  @moduledoc """
  What waits on a house queue task is released when it is complete
  (sunna#125, #144): one process for each household, reading its tasks'
  streams (`task-<household_id>-<number>`) in the log's order.

  It keeps what each task's stream cannot see of the others: every task
  waiting on other tasks, which tasks are complete (done, or dropped,
  which counts as complete), and which have reached their release
  (sunna#208: the release step's layer opened, `ReleaseAwaited`). When a
  task completes, is dropped or reaches its release it clears every
  task's wait on it, in the order of their numbers, each on its own
  task's stream (`ClearTaskWait`, its actor and instant the event's);
  and a wait naming a task already complete or at its release is
  cleared at once, its actor and instant the wait's. A release reached
  clears waits so that a release can be composed of work that depends
  on other work in it: the dependent is built on staging, where the
  work it waits on already is.

  Blocks recorded naming a task before sunna#145 were released here too
  (`ReleaseActivity`); none was live at the cutover (0, counted
  2026-12-04), so that path is gone. Their events still fold on replay
  in the task's aggregate and the projection, and a stored state of this
  process that still holds `waiting` decodes with it left out.

  Strong, as the projections are: a move returns once this process has
  handled it, and it handles a completion by dispatching the clearings
  through `TaskRouter` (the application has no router of its own to
  dispatch returned commands through, `Oneiroi.Commanded`), each waiting
  for the queue's projection (`TaskRouter`'s `consistency_of`), so the
  move's caller reads the cleared rows. The clearings wait on the
  projection alone, never on this process, which is busy handling the
  event that caused them.

  It reads the task streams alone, from the log's start (`start_from:
  :origin`, as every projection does: whenever its subscription is first
  made, no task event can fall before it and be missed). A household's
  completions from before the split, on its household stream, are given
  to it as its starting state when that household's queue is moved to
  task streams (`QueueRestream`, sunna#126). Its state is written after
  every event, as Commanded writes a process manager's, and read back on
  start.
  """
  # The checkpoint's cadence, as every subscription's (`Oneiroi.Projection`).
  @oneiroi_subscription_opts Application.compile_env(:oneiroi, :subscription_opts, [])

  use Commanded.ProcessManagers.ProcessManager,
    application: Module.concat([Oneiroi, Commanded]),
    name: "sunna_queue_release",
    start_from: :origin,
    consistency: :strong,
    subscription_opts: @oneiroi_subscription_opts

  require Logger

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.TriageDesk
  alias Oneiroi.Sunna.Rules

  # `task_waits`: task → the tasks it waits on (sunna#144); `completed`
  # and `dropped`: the tasks complete each way; `releasing`: the tasks
  # whose release step waits on a release (sunna#208).
  # `owing`: the tasks owing folded work (sunna/queue#10), so a drop of
  # one tells its waiters the work went with it.
  defstruct task_waits: %{}, completed: [], dropped: [], releasing: [], owing: []

  @followed [
    E.ActivityReopened,
    E.ReleaseAwaited,
    E.TaskCompleted,
    E.TaskDropped,
    E.TaskWaitSet,
    E.TaskWaitCleared,
    E.TaskFolded,
    E.OwedWorkDone
  ]

  @doc "The name its state is kept under in the store, for a household (`QueueRestream`)."
  @spec state_uuid(String.t()) :: String.t()
  def state_uuid(household_id), do: inspect("sunna_queue_release") <> "-" <> inspect(household_id)

  @impl Commanded.ProcessManagers.ProcessManager
  def interested?(%mod{id: household_id}, metadata) when mod in @followed do
    if task_stream?(metadata) and not Oneiroi.Handler.transplanted?(metadata),
      do: {:start, household_id},
      else: false
  end

  def interested?(_event, _metadata), do: false

  defp task_stream?(%{stream_id: "task-" <> _rest}), do: true
  defp task_stream?(_metadata), do: false

  @impl Commanded.ProcessManagers.ProcessManager
  def handle(%__MODULE__{} = s, event) do
    s |> releases(event) |> Enum.each(&dispatch/1)
    []
  end

  @doc """
  The clearings an event causes, in order, as commands: a completion's or
  a drop's every waiting task, by number; a wait naming a task already
  complete, at once (sunna#144).
  """
  def releases(%__MODULE__{} = s, %E.TaskCompleted{task: n} = e),
    do: waiting_tasks(s, n, "done", e)

  def releases(%__MODULE__{} = s, %E.TaskDropped{task: n} = e),
    do: waiting_tasks(s, n, "dropped", e)

  def releases(%__MODULE__{} = s, %E.ReleaseAwaited{task: n} = e),
    do: waiting_tasks(s, n, "release", e)

  def releases(%__MODULE__{} = s, %E.TaskWaitSet{on: on} = e) do
    case how(s, on) do
      nil -> []
      how -> [clear(e.id, e.task, on, how, e)]
    end
  end

  def releases(%__MODULE__{}, _event), do: []

  # Through the task's router itself: the application has no router to
  # dispatch a returned command through (`Oneiroi.Commanded`). A clearing
  # refused, or a dispatch that failed, is passed over so the clearings
  # after it still go, and raised (`failed/2`).
  defp dispatch(command) do
    case Moves.dispatch_move(with_heads(command)) do
      {:ok, _events} -> :ok
      {:error, e} -> failed(command, e)
    end
  end

  # A held approval the clearing frees is checked against its head read
  # now (sunna/queue#7): read here, as it is dispatched, never kept in
  # this process's state.
  defp with_heads(%C.ClearTaskWait{id: h, task: task} = c),
    do: %{c | heads: TriageDesk.held_heads(h, task)}

  @doc """
  A clearing that was not written (sunna#129): logged, and raised on the
  operator's queue (apsu#31), once while it is open, keyed by the waiting
  task and the task it waited on, saying what still waits and how to
  free it. Ids only, never content.
  """
  @spec failed(struct(), struct()) :: :ok
  def failed(%C.ClearTaskWait{} = command, e) do
    Logger.warning(
      "sunna: a task wait was not cleared for task #{command.task}",
      Oneiroi.Error.metadata(e)
    )

    Oneiroi.Apsu.raise_operator_item(
      %{
        what:
          "A house queue task wait was not cleared: task ##{command.task} still waits on task ##{command.on}",
        why:
          "Task ##{command.on} #{freed(command.how)} in household #{command.id}, and the release manager could not clear task ##{command.task}'s wait on it (#{error_kind(e)}). It stays waiting until its owner or a witness removes the wait (sunna#144, #129).",
        key: "sunna-release-wait-#{command.id}-#{command.task}-#{command.on}"
      },
      "platform"
    )

    :ok
  end

  defp freed("release"), do: "has reached its release"
  defp freed(how), do: "is complete (#{how})"

  defp error_kind(%{kind: kind}), do: kind
  defp error_kind(_e), do: "an error"

  @impl Commanded.ProcessManagers.ProcessManager
  # A finished activity reopened in a completed task opens the task again
  # (sunna#116), and takes it back from its release (sunna#208): a wait
  # set after waits again. A wait already cleared stays cleared.
  def apply(%__MODULE__{} = s, %E.ActivityReopened{task: task}),
    do: %{
      s
      | completed: List.delete(s.completed, task),
        releasing: List.delete(s.releasing, task)
    }

  def apply(%__MODULE__{} = s, %E.ReleaseAwaited{task: n}),
    do: %{s | releasing: Enum.uniq([n | s.releasing])}

  def apply(%__MODULE__{} = s, %E.TaskWaitSet{task: task, on: on}),
    do: %{s | task_waits: Map.update(s.task_waits, task, [on], &Enum.uniq(&1 ++ [on]))}

  def apply(%__MODULE__{} = s, %E.TaskWaitCleared{task: task, on: on}) do
    case List.delete(Map.get(s.task_waits, task, []), on) do
      [] -> %{s | task_waits: Map.delete(s.task_waits, task)}
      left -> %{s | task_waits: Map.put(s.task_waits, task, left)}
    end
  end

  def apply(%__MODULE__{} = s, %E.TaskCompleted{task: n}),
    do: %{s | completed: Enum.uniq([n | s.completed])}

  def apply(%__MODULE__{} = s, %E.TaskDropped{task: n}),
    do: %{s | dropped: Enum.uniq([n | s.dropped])}

  def apply(%__MODULE__{} = s, %E.TaskFolded{task: n}),
    do: %{s | owing: Enum.uniq([n | s.owing || []])}

  def apply(%__MODULE__{} = s, %E.OwedWorkDone{task: n}),
    do: %{s | owing: List.delete(s.owing || [], n)}

  def apply(%__MODULE__{} = s, _event), do: s

  @doc ~s(How a task frees what waits on it, "done", "dropped" or "release" \(sunna#208\), or nil while it does not.)
  def how(%__MODULE__{} = s, n) do
    cond do
      n in s.dropped -> "dropped"
      n in s.completed -> "done"
      n in s.releasing -> "release"
      true -> nil
    end
  end

  defp waiting_tasks(s, n, how, e) do
    folded? = how == "dropped" and n in (s.owing || [])

    for {task, ons} <- Enum.sort(s.task_waits),
        n in ons,
        do: clear(e.id, task, n, how, e) |> with_folded(folded?)
  end

  # A source dropped with folded work in it (sunna/queue#10): its waiters'
  # histories say so.
  defp with_folded(c, true),
    do: %{c | note: c.note <> " It was dropped with folded work in it, which went with it."}

  defp with_folded(c, false), do: c

  defp clear(household_id, task, on, how, e),
    do: %C.ClearTaskWait{
      actor: e.actor,
      at: e.at,
      id: household_id,
      task: task,
      on: on,
      how: how,
      note: Rules.graph_wait_cleared_words(on, task, how)
    }
end

defimpl Jason.Encoder, for: Oneiroi.Sunna.Queue.Release do
  # The waits as a list, so no task number becomes a key the store reads
  # back as an atom (`Oneiroi.Sunna.Queue.Snapshot`).
  def encode(s, opts) do
    Jason.Encode.map(
      %{
        task_waits: for({task, ons} <- Enum.sort(s.task_waits), do: %{task: task, on: ons}),
        completed: Enum.sort(s.completed),
        dropped: Enum.sort(s.dropped),
        releasing: Enum.sort(s.releasing),
        owing: Enum.sort(s.owing || [])
      },
      opts
    )
  end
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Sunna.Queue.Release do
  # A state written before sunna#144 has no `task_waits` (and a `waiting`
  # nothing reads now, sunna#145), and one before sunna#208 no `releasing`.
  def decode(s),
    do: %{
      s
      | task_waits: Map.new(s.task_waits || [], &{&1.task, &1.on}),
        releasing: s.releasing || [],
        owing: s.owing || []
    }
end
