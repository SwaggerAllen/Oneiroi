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

  alias Oneiroi.Sunna.Queue.Task.Acts

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Reset
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.DropTask, C.RestoreTask, C.ArchiveTask, C.NoteTask, C.NoticeWitness]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.TaskCompleted,
      E.TaskDropped,
      E.TaskRestored,
      E.TaskArchived,
      E.TaskNoted,
      E.WitnessNoticed
    ]

  # ---- execute ----

  def execute(%{} = s, %C.DropTask{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- owner_or_witness(task, c.actor),
         :ok <- if(c.unstarted == true, do: unstarted(s, task, []), else: :ok) do
      dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
      withdrawn(s, c, "dropped") ++ [dropped]
    end
  end

  # A dropped task restored (sunna/queue#19): its owner's or a witness's,
  # on the house queue only; refused, naming which reason applied, when
  # it is not dropped (a folded one named as folded, and into what), is
  # archived by any route, had started when it was dropped (the template
  # reset's check, its record as it stood at the drop), or is a
  # schedule's or a delegated session's, or holds a plugin no longer enabled. Dropped from triage, it goes
  # back to triage, attached to nothing. Its own waits come back as the
  # service read their targets: a cleared one is cleared here, with why;
  # one on a task folded meanwhile moves to the fold's source
  # (sunna/queue#8), one wait if it already waits there.
  def execute(%{} = s, %C.RestoreTask{} = c) do
    with {:ok, task} <- restorable(s, c) do
      waits = c.waits || %{}
      own = Map.get(task, :dropped_waits) || waits_of(task)
      moved = moved_waits(own, waits)

      stood =
        for on <- own,
            match?({"stands", _}, waits[on]),
            do: %{"on" => on, "reason" => elem(waits[on], 1)}

      cleared =
        for on <- own,
            match?({"cleared", _}, waits[on]),
            do: %{"on" => on, "why" => elem(waits[on], 1)}

      clearing =
        for %{"on" => on, "why" => why} <- cleared,
            on in waits_of(task),
            do: %E.TaskWaitCleared{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              on: on,
              how: "restored",
              note: why
            }

      [
        %E.TaskRestored{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          note: nil,
          stood: stood,
          cleared: cleared,
          moved: Enum.map(moved, &Map.take(&1, ["on", "to", "reason"])),
          released: c.released || [],
          into: if(from_triage?(task), do: "triage", else: "backlog")
        }
        | clearing ++ Enum.flat_map(moved, &move_events(c, task, &1))
      ]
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
      # nothing (sunna#147; it had dropped it). One finished with its
      # completion held is open, so it is dropped first (sunna/queue#58).
      if task.status == "open" and not Acts.over?(s, task) do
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

  # The completion recorded (sunna/queue#58): what every guard asking
  # whether the task is over reads; a reopen clears it.
  def apply(%{} = s, %E.TaskCompleted{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &Map.put(&1, :completed, true))}

  # Its own waits as they stood at the drop (sunna/queue#19), kept for a
  # restore: a release clears a wait on a closed task meanwhile.
  def apply(%{} = s, %E.TaskDropped{} = e),
    do: %{
      s
      | tasks:
          Map.update!(
            s.tasks,
            e.task,
            &(&1 |> Map.put(:status, "dropped") |> Map.put(:dropped_waits, waits_of(&1)))
          )
    }

  # Back to triage, it is in triage again, attached to nothing and able
  # to take a new decision; its old one stays on its history
  # (sunna/queue#19).
  def apply(%{} = s, %E.TaskRestored{into: "triage"} = e),
    do: %{
      s
      | tasks:
          Map.update!(s.tasks, e.task, fn t ->
            triage = Map.merge(t.triage, %{state: "open", attached: nil, decided: nil})
            %{t | status: "open"} |> Map.put(:triage, triage)
          end)
    }

  def apply(%{} = s, %E.TaskRestored{} = e),
    do: %{s | tasks: Map.update!(s.tasks, e.task, &Map.put(&1, :status, "open"))}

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

  # Each own wait on a task folded meanwhile, moved to the fold's source
  # (sunna/queue#8): its reason names the fold and keeps the wait's own;
  # on a source it already waits on, or another moved wait names, there
  # is still one wait, keeping that wait's reason and gaining this one.
  defp moved_waits(own, waits) do
    stood =
      for on <- own, match?({"stands", _}, waits[on]), into: %{}, do: {on, elem(waits[on], 1)}

    {moved, _seen} = Enum.reduce(own, {[], stood}, &moved_wait(&1, &2, waits[&1]))
    moved
  end

  defp moved_wait(on, {acc, seen}, {"moved", to, reason}) do
    words = "T#{on}, which it waited on, was folded into T#{to}: #{reason}"
    had = Map.get(seen, to)
    joined = if had, do: "#{had}; #{words}", else: words
    line = %{"on" => on, "to" => to, "reason" => words, "set" => String.slice(joined, 0, 500)}
    {acc ++ [line], Map.put(seen, to, joined)}
  end

  defp moved_wait(_on, acc, _other), do: acc

  defp move_events(c, task, m) do
    on = m["on"]
    to = m["to"]

    clear =
      if on in waits_of(task),
        do: [
          %E.TaskWaitCleared{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            on: on,
            how: "restored",
            note:
              "Task ##{on} was folded into task ##{to} while this task was dropped; the wait moved there."
          }
        ],
        else: []

    clear ++
      [
        %E.TaskWaitSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          on: to,
          reason: m["set"],
          spin_off: to in List.wrap(Map.get(task, :spin_waits)),
          note: m["set"]
        }
      ]
  end

  # Dropped from triage, by a triage drop or her own withdrawal
  # (sunna/queue#6).
  defp from_triage?(%{triage: %{state: state}}), do: state in ["dropped", "withdrawn"]
  defp from_triage?(_task), do: false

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

  # The template reset's check of whether a task has started (sunna/queue#18),
  # its words; `withdrawn` the questions its drop withdrew, counted open as
  # its record stood then.
  defp unstarted(s, task, withdrawn) do
    acts = for layer <- task.layers, id <- layer, do: s.acts[id]
    ids = MapSet.new(acts, & &1.id)

    questions =
      s
      |> Map.get(:questions, %{})
      |> Map.values()
      |> Enum.filter(&(MapSet.member?(ids, &1.asks) and not &1.removed))
      |> Enum.map(&if(&1.citation in withdrawn, do: %{&1 | status: "open"}, else: &1))
      |> Enum.sort_by(&{&1.asks, &1.n})

    Reset.not_started(acts, questions)
  end

  defp waits_of(task), do: List.wrap(Map.get(task, :waits_on))

  defp restorable(s, c) do
    task = s.tasks[c.task]

    with :ok <- restorer(task, c),
         :ok <- restorable_kind(task, c),
         :ok <- plugins_enabled(s, task, c) do
      case unstarted(s, task, c.withdrawn || []) do
        :ok ->
          {:ok, task}

        {:error, e} ->
          restore_refused(
            :started,
            "task ##{c.task} had started when it was dropped (#{e.details[:named]}), so it is not restored"
          )
      end
    end
  end

  defp restorer(task, c) do
    cond do
      is_nil(task) ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_restore_absent)}

      c.house != true ->
        restore_refused(:house, "restore is for the house queue only (sunna/queue#20)")

      c.actor.kind != :witness and me(c.actor) != task.owner ->
        restore_refused(
          :owner,
          "only task ##{c.task}'s owner, #{task.owner}, or a witness restores it"
        )

      true ->
        :ok
    end
  end

  defp restorable_kind(task, c) do
    cond do
      task.status == "folded" ->
        restore_refused(
          :folded,
          "task ##{c.task} was folded into #{folded_into(task)}, its work now that task's, so it was not dropped and is not restored"
        )

      task.status != "dropped" ->
        restore_refused(
          :not_dropped,
          "task ##{c.task} is not dropped, so there is nothing to restore"
        )

      Map.get(task, :archived) == true ->
        restore_refused(
          :archived,
          "task ##{c.task} is archived, put away for good, and an archived task is never restored"
        )

      Map.get(task, :scheduled) == true ->
        restore_refused(:kind, "task ##{c.task} is a schedule's task, which is never restored")

      not is_nil(Map.get(task, :session)) ->
        restore_refused(
          :kind,
          "task ##{c.task} is a delegated session's task, which is never restored"
        )

      true ->
        :ok
    end
  end

  # A plugin disabled while this task was dropped (sunna/queue#34) is not
  # run again under it: the restore is refused naming the unit to enable.
  defp plugins_enabled(s, task, c) do
    acts = for layer <- task.layers || [], id <- layer, do: s.acts[id]

    case Rules.enabled_fault(acts, c.enabled || Rules.plugins_builtin_units()) do
      nil ->
        :ok

      fault ->
        restore_refused(
          :plugin,
          "task ##{c.task} holds a plugin that is no longer enabled: #{fault}"
        )
    end
  end

  defp folded_into(%{triage: %{attached: %{task: n}}}) when is_integer(n), do: "task ##{n}"
  defp folded_into(_task), do: "its source"

  defp restore_refused(check, named),
    do:
      {:error,
       Error.new(:sunna_queue_restore_refused, :sunna_queue_restore_refused,
         check: check,
         named: named
       )}

  # Expiry: the platform drops a task its schedule opened (sunna/checkins#5).
  defp owner_or_witness(%{scheduled: true}, %{kind: :job, id: "schedule"}), do: :ok

  defp owner_or_witness(task, actor) do
    if actor.kind == :witness or me(actor) == task.owner,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_drop_not_yours)}
  end
end
