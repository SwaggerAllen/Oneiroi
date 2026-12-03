defmodule Oneiroi.Sunna.QueueRelease do
  @moduledoc """
  What waits on a house queue task is released when it is complete
  (sunna#125; §1): one process for each household, reading its tasks'
  streams (`task-<household_id>-<number>`) in the log's order.

  It keeps what each task's stream cannot see of the others: every
  activity blocked waiting on another task, and which tasks are complete
  (done, or dropped, which counts as complete). When a task completes or
  is dropped it releases every activity waiting on it, in the order of
  their ids, each on its own task's stream (`ReleaseActivity`, an
  `ActivityReopened` with `released`, its actor and instant the
  completion's); and a block naming a task already complete is released
  at once, its actor and instant the block's. This is what the one
  aggregate did inside the completing command until the split (#124):
  the same events, in the same order, after the event that caused them
  rather than beside it.

  Strong, as the projections are: a move returns once this process has
  handled it, and it handles a completion by dispatching the releases
  through `TaskRouter` (the application has no router of its own to
  dispatch returned commands through, `Oneiroi.Commanded`), each waiting
  for the queue's projection (`TaskRouter`'s `consistency_of`), so the
  move's caller reads the released rows. The releases wait on the
  projection alone, never on this process, which is busy handling the
  event that caused them.

  It reads the task streams alone, from the log's start (`start_from:
  :origin`, as every projection does: whenever its subscription is first
  made, no task event can fall before it and be missed; before the split
  there were no task streams, so the first read passes over the old log
  and writes nothing). A household's waits from before the split,
  on its household stream, are given to it as its starting state when
  that household's queue is moved to task streams (`QueueRestream`,
  sunna#126). Its state is written after every event, as Commanded
  writes a process manager's, and read back on start.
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

  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.TaskRouter

  # `waiting`: act id → %{task, on}, every activity blocked waiting on
  # another task; `completed` and `dropped`: the tasks complete each way.
  defstruct waiting: %{}, completed: [], dropped: []

  @followed [
    E.ActivityBlocked,
    E.ActivityReopened,
    E.ActivitySkipped,
    E.ActivitiesReturned,
    E.TaskCompleted,
    E.TaskDropped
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
  The releases an event causes, in order, as commands: a completion's or
  a drop's every waiter, by act id; a block naming a task already
  complete, at once (§1).
  """
  def releases(%__MODULE__{} = s, %E.TaskCompleted{task: n} = e), do: waiters(s, n, "done", e)
  def releases(%__MODULE__{} = s, %E.TaskDropped{task: n} = e), do: waiters(s, n, "dropped", e)

  def releases(%__MODULE__{} = s, %E.ActivityBlocked{waits_on: on} = e) when is_integer(on) do
    case how(s, on) do
      nil -> []
      how -> [release(e.id, e.task, e.act, on, how, e)]
    end
  end

  def releases(%__MODULE__{}, _event), do: []

  # Through the task's router itself: the application has no router to
  # dispatch a returned command through (`Oneiroi.Commanded`). A release
  # refused, or a dispatch that failed, is passed over so the releases
  # after it still go, and raised (`failed/2`).
  defp dispatch(command) do
    case TaskRouter.dispatch_sited(command) do
      {:ok, _events} -> :ok
      {:error, e} -> failed(command, e)
    end
  end

  @doc """
  A release that was not written (sunna#129): logged, and raised on the
  operator's queue (apsu#31), once while it is open, keyed by the
  activity and the task it waited on, saying what still waits and how to
  free it. Ids only, never content.
  """
  @spec failed(struct(), struct()) :: :ok
  def failed(command, e) do
    Logger.warning(
      "sunna: a release was not written for #{command.act}",
      Oneiroi.Error.metadata(e)
    )

    Oneiroi.Apsu.raise_operator_item(
      %{
        what:
          "A house queue release was not written: activity #{command.act} still waits on task ##{command.of}",
        why:
          "Task ##{command.of} is complete (#{command.how}) in household #{command.id}, and the release manager could not release activity #{command.act} of task ##{command.task} (#{error_kind(e)}). It stays blocked until a person reopens it on its task (sunna#125, #129).",
        key: "sunna-release-#{command.id}-#{command.act}-#{command.of}"
      },
      "platform"
    )

    :ok
  end

  defp error_kind(%{kind: kind}), do: kind
  defp error_kind(_e), do: "an error"

  @impl Commanded.ProcessManagers.ProcessManager
  def apply(%__MODULE__{} = s, %E.ActivityBlocked{act: act, task: task, waits_on: on})
      when is_integer(on),
      do: %{s | waiting: Map.put(s.waiting, act, %{task: task, on: on})}

  def apply(%__MODULE__{} = s, %E.ActivityBlocked{act: act}),
    do: %{s | waiting: Map.delete(s.waiting, act)}

  # A reopened activity waits no more; one reopened in a completed task
  # opens the task again (sunna#116).
  def apply(%__MODULE__{} = s, %E.ActivityReopened{act: act, task: task}),
    do: %{s | waiting: Map.delete(s.waiting, act), completed: List.delete(s.completed, task)}

  def apply(%__MODULE__{} = s, %E.ActivitySkipped{act: act}),
    do: %{s | waiting: Map.delete(s.waiting, act)}

  # Later work back to waiting (sunna#131, #132) waits on no task any more.
  def apply(%__MODULE__{} = s, %E.ActivitiesReturned{acts: acts}),
    do: %{s | waiting: Map.drop(s.waiting, List.wrap(acts))}

  def apply(%__MODULE__{} = s, %E.TaskCompleted{task: n}),
    do: %{s | completed: Enum.uniq([n | s.completed])}

  def apply(%__MODULE__{} = s, %E.TaskDropped{task: n}),
    do: %{s | dropped: Enum.uniq([n | s.dropped])}

  def apply(%__MODULE__{} = s, _event), do: s

  @doc ~s(How a task is complete, "done" or "dropped", or nil while it is not.)
  def how(%__MODULE__{} = s, n) do
    cond do
      n in s.dropped -> "dropped"
      n in s.completed -> "done"
      true -> nil
    end
  end

  defp waiters(s, n, how, e) do
    for {act, %{task: task, on: ^n}} <- Enum.sort(s.waiting),
        do: release(e.id, task, act, n, how, e)
  end

  defp release(household_id, task, act, n, how, e),
    do: %C.ReleaseActivity{
      actor: e.actor,
      at: e.at,
      id: household_id,
      task: task,
      act: act,
      of: n,
      how: how
    }
end

defimpl Jason.Encoder, for: Oneiroi.Sunna.QueueRelease do
  # The waits as a list, so no act id becomes an atom on the way back
  # (`Oneiroi.Sunna.QueueSnapshot`).
  def encode(s, opts) do
    Jason.Encode.map(
      %{
        waiting: for({act, w} <- Enum.sort(s.waiting), do: Map.put(w, :act, act)),
        completed: Enum.sort(s.completed),
        dropped: Enum.sort(s.dropped)
      },
      opts
    )
  end
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Sunna.QueueRelease do
  def decode(s),
    do: %{s | waiting: Map.new(s.waiting, &{&1.act, %{task: &1.task, on: &1.on}})}
end
