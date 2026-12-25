defmodule Oneiroi.Sunna.Queue.Task.Waits do
  @moduledoc """
  A task waiting on whole tasks (sunna#144), a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): the wait set by the task's
  owner or a witness, with a reason, checked against the house's waits as
  the caller read them (sunna#127); and cleared, by a person, or by the
  release manager when the task waited on completes or is dropped
  (`QueueRelease`, sunna#125).

  The wait governs the order and what is offered, never a move: nothing
  here is read by another part's checks.

  Writes the task's `waits_on`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [me: 1, open_task: 2]

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules.Graph, as: G
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Rules.QueueRules, as: R

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.SetTaskWait, C.ClearTaskWait]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.TaskWaitSet, E.TaskWaitCleared]

  # ---- execute ----

  def execute(%{} = s, %C.SetTaskWait{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor),
         :ok <- reason_ok(c.reason),
         :ok <- verdict(task, c.on, c.waits) do
      if c.on in waits_of(task) do
        []
      else
        reason = String.trim(c.reason)

        %E.TaskWaitSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          on: c.on,
          reason: reason,
          note: reason
        }
      end
    end
  end

  # The release manager's clearing (sunna#144): nothing unless the task
  # still waits on that task, whatever has become of the task since, so
  # a clearing asked twice, or for a task closed meanwhile, writes
  # nothing rather than failing.
  def execute(%{} = s, %C.ClearTaskWait{how: how} = c)
      when how in ["done", "dropped", "release"] do
    case s.tasks[c.task] do
      %{} = task ->
        if c.on in waits_of(task),
          do: cleared(c, G.wait_cleared_words(c.on, c.task, how)),
          else: []

      _none ->
        []
    end
  end

  def execute(%{} = s, %C.ClearTaskWait{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor),
         :ok <- waiting_on(task, c.on) do
      cleared(%{c | how: "removed"}, c.note)
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.TaskWaitSet{} = e),
    do: put_waits(s, e.task, &Enum.uniq(&1 ++ [e.on]))

  def apply(%{} = s, %E.TaskWaitCleared{} = e),
    do: put_waits(s, e.task, &List.delete(&1, e.on))

  # ---- the checks ----

  defp cleared(c, note),
    do: %E.TaskWaitCleared{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      on: c.on,
      how: c.how,
      note: note
    }

  defp put_waits(s, n, fun),
    do: %{s | tasks: Map.update!(s.tasks, n, &Map.put(&1, :waits_on, fun.(waits_of(&1))))}

  defp waits_of(task), do: List.wrap(Map.get(task, :waits_on))

  # The same classes that drop a task (sunna#144).
  defp owner_or_witness(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_wait_not_yours,
           shown: %{task: task.number}
         )}
  end

  defp reason_ok(text) do
    if R.words?(text, 500),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_wait_reason_invalid)}
  end

  defp waiting_on(task, on) do
    if on in waits_of(task),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_waiting, :sunna_queue_wait_absent,
           shown: %{task: task.number, on: on}
         )}
  end

  # Read against the house's waits as the caller read them (sunna#127):
  # `waits` is `%{known: [n], waits: %{n => [m]}}`.
  defp verdict(task, on, %{known: known, waits: waits}) when is_integer(on) do
    shown = [shown: %{task: task.number, on: on}]

    case G.block_verdict(known, waits, task.number, on) do
      :ok ->
        :ok

      :self ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_self, shown)}

      :cycle ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_cycle, shown)}

      :no_such_task ->
        {:error, Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_missing, shown)}
    end
  end

  defp verdict(task, on, _waits),
    do:
      {:error,
       Error.new(:sunna_queue_wait_refused, :sunna_queue_wait_not_a_task,
         shown: %{task: task.number, on: on}
       )}
end
