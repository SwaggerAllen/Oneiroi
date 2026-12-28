defmodule Oneiroi.Sunna.Queue.Task.Closing do
  @moduledoc """
  A task's end, a part of a task's aggregate (`Oneiroi.Sunna.Queue.Task`,
  sunna#136): dropped by its owner or a witness, archived when made by
  mistake (sunna#120, an open one dropped first), and its completion,
  which every part that can complete it appends (`QueueTask.Acts`) and
  this part folds. What a completion or a drop releases in other tasks
  is `QueueRelease`'s (sunna#125).

  A note-only move (sunna#159) is here too: the task's owner's or a
  witness's note, in its history, moving nothing.

  A drop, or an archive dropping an open task, withdraws the task's open
  questions first, by the platform (sunna#197).

  Writes the task's `status` and `archived`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [me: 1, open_task: 2]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.DropTask, C.ArchiveTask, C.NoteTask, C.NoticeWitness]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.TaskCompleted, E.TaskDropped, E.TaskArchived, E.TaskNoted, E.WitnessNoticed]

  # ---- execute ----

  def execute(%{} = s, %C.DropTask{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor) do
      dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
      withdrawn(s, c, "dropped") ++ [dropped]
    end
  end

  # A task made by mistake (sunna#120): an open one dropped first (what
  # waits on it is released, sunna#125), then archived; any task not archived
  # already, the owner's or a witness's.
  def execute(%{} = s, %C.ArchiveTask{} = c) do
    with {:ok, task} <- archivable(s, c.task),
         :ok <- owner_or_witness(task, c.actor) do
      archived = %E.TaskArchived{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}

      # Open is not yet complete: a completed task keeps "open" in this
      # state (its completion is the event), and archiving it drops
      # nothing (sunna#147; it had dropped it).
      if task.status == "open" and not Rules.graph_complete?(task, s.acts) do
        dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
        withdrawn(s, c, "archived") ++ [dropped, archived]
      else
        [archived]
      end
    end
  end

  # A note-only move (sunna#159): the owner's or a witness's note on an
  # open task, in its history; no layer changes and the task is not
  # forked.
  def execute(%{} = s, %C.NoteTask{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_note(task, c.actor) do
      %E.TaskNoted{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
    end
  end

  # A wake for a witness on an open task (sunna#189, #190): the
  # platform's alone, moving nothing. Its job runs once a witness and post
  # or line, and the bell's row is kept once (`Projectors.Queue`), so the
  # task's state, and its snapshot, hold nothing of it.
  def execute(%{} = s, %C.NoticeWitness{actor: %{kind: :platform}} = c) do
    with {:ok, _task} <- open_task(s, c.task) do
      %E.WitnessNoticed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        account: c.account,
        ref: c.ref,
        kind: c.kind,
        about: c.about
      }
    end
  end

  def execute(%{}, %C.NoticeWitness{}),
    do: {:error, Error.new(:sunna_queue_not_a_member, :sunna_queue_notice_platform_only)}

  # ---- apply ----

  def apply(%{} = s, %E.WitnessNoticed{}), do: s

  def apply(%{} = s, %E.TaskNoted{}), do: s

  def apply(%{} = s, %E.TaskCompleted{}), do: s

  def apply(%{} = s, %E.TaskDropped{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &%{&1 | status: "dropped"})}

  def apply(%{} = s, %E.TaskArchived{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &Map.put(&1, :archived, true))}

  # A dropped or archived task's open questions, withdrawn by the
  # platform (sunna#197), the note naming the drop or the archive, so no
  # answerer is left woken for a decision nobody will consume.
  defp withdrawn(s, c, how) do
    for q <- Enum.sort_by(Map.values(s.questions), &{&1.asks, &1.n}),
        q.status == "open",
        do: %E.QuestionWithdrawn{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          question: q.citation,
          by: "platform",
          note: "Withdrawn by the platform: task ##{c.task} was #{how}#{because(c.note)}."
        }
  end

  defp because(note) when is_binary(note) and note != "", do: " (#{String.trim(note)})"
  defp because(_none), do: ""

  # ---- the checks ----

  defp archivable(s, n) do
    case s.tasks[n] do
      nil -> {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_archive_absent)}
      %{archived: true} -> {:error, Error.new(:sunna_queue_archived, :sunna_queue_archive_twice)}
      task -> {:ok, task}
    end
  end

  defp may_note(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_note_not_yours,
           named: "a note on task ##{task.number} is its owner's or a witness's"
         )}
  end

  # Expiry: the platform drops a task its schedule opened (sunna/checkins#5).
  defp owner_or_witness(%{scheduled: true}, %{kind: :job, id: "schedule"}), do: :ok

  defp owner_or_witness(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_drop_not_yours)}
  end
end
