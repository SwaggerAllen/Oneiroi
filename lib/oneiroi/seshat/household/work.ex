defmodule Oneiroi.Seshat.Household.Work do
  @moduledoc """
  Work's list of threads (seshat#128): each house queue task with its
  one thread and its work document threads (seshat#129), each thread's
  replies, last post and unread for the witness reading. The house's
  shelf never lists these; this is where they are read.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.Reading
  alias Oneiroi.Seshat.Household.Rounds
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  @doc false
  # `filter`: `task` (a number), `project`, `who` (a member as the queue
  # names one, `resident:<id>` or `witness:<id>`), `unread` (true: only
  # tasks with something unread). With no `task`, the open tasks, and a
  # closed one only while something in its threads is unread.
  def threads(%Actor{} = actor, filter \\ %{}),
    do: Core.reading(actor, :house, &threads_of(actor, &1, filter))

  defp threads_of(actor, w, filter) do
    with %Workspace{kind: :household} <- w,
         {:ok, view} <- Core.read_view(w) do
      unread = Rounds.work_counted(actor, w, view)
      seen? = Reading.visible_to(actor, w)

      by_task =
        w
        |> work_threads(view)
        |> Enum.flat_map(
          &if(&1.task && seen?.(&1.posters),
            do: [summary(&1, unread)],
            else: []
          )
        )
        |> Enum.group_by(& &1.task)

      tasks =
        w.id
        |> candidates(filter[:task])
        |> Enum.filter(&listed?(&1, filter, by_task))
        |> Enum.map(&task_row(w.id, &1, Map.get(by_task, &1.number, [])))
        |> Enum.filter(&wanted?(&1, filter))

      {:ok, %{tasks: tasks}}
    else
      %Workspace{} ->
        {:error, Error.new(:seshat_workspace_off, :seshat_workspace_work_list_off)}

      other ->
        other
    end
  end

  # The task threads and work document threads as a listing shows them,
  # each with its posters: an imported space's from its rows
  # (`Model.threads/2`, one query), an unimported one's from its files,
  # their posters a function read only for a witness's `own` reads.
  defp work_threads(w, view) do
    if Files.imported?(w) do
      Model.threads(w, :work)
    else
      view
      |> Files.work_thread_ids()
      |> then(&Files.summaries(view, &1, %{}))
      |> Enum.map(&Map.put(&1, :posters, &1.ids))
    end
  end

  # Open, named, or with something unread; in the project asked for.
  defp listed?(task, filter, by_task),
    do:
      (task.status == "open" or filter[:task] != nil or unread?(by_task, task)) and
        (filter[:project] in [nil, ""] or task.project == filter[:project])

  # The member asked for among its members; something unread when asked.
  defp wanted?(row, filter),
    do:
      (filter[:who] in [nil, ""] or filter[:who] in row.members) and
        (filter[:unread] != true or unread_total(row) > 0)

  defp candidates(household_id, nil), do: Sunna.queue_tasks(household_id)

  defp candidates(household_id, n) do
    case Sunna.queue_task(household_id, n) do
      %{task: task} -> [task]
      nil -> []
    end
  end

  defp unread?(by_task, task),
    do: Enum.any?(Map.get(by_task, task.number, []), &(&1.unread > 0))

  defp unread_total(row), do: row.thread.unread + Enum.sum(Enum.map(row.doc_threads, & &1.unread))

  defp task_row(household_id, task, threads) do
    {own, docs} = Enum.split_with(threads, &(&1.thread_kind == "task"))

    %{
      number: task.number,
      title: task.title,
      project: task.project,
      owner: task.owner,
      members: members(household_id, task),
      thread: List.first(own) || unopened(task),
      doc_threads:
        docs
        |> Enum.sort_by(& &1.path)
        |> Enum.sort_by(&(&1.last_at || ""), :desc)
        |> Enum.map(&Map.delete(&1, :task))
    }
    |> Map.update!(:thread, &Map.delete(&1, :task))
  end

  # Who works on the task: its owner and every activity's assignee.
  defp members(household_id, task) do
    assignees =
      case Sunna.queue_task(household_id, task.number) do
        %{layers: layers} -> layers |> List.flatten() |> Enum.map(& &1.assignee)
        nil -> []
      end

    [task.owner | assignees] |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end

  # A task opened before threads had kinds, whose thread no word has
  # opened yet: its path, empty; the first reply there opens it.
  defp unopened(task),
    do: %{
      path: TaskThreads.path(task.number),
      title: "Task ##{task.number}: #{task.title}",
      thread_kind: "task",
      doc: nil,
      replies: 0,
      last_at: nil,
      unread: 0,
      seen: nil,
      task: task.number
    }

  defp summary(s, unread),
    do: %{
      path: s.path,
      title: s.title,
      thread_kind: s.thread_kind,
      doc: s.doc,
      replies: s.replies,
      last_at: s.last_reply_at || s.posted_at,
      unread: Map.get(unread.threads, s.path, 0),
      seen: seen(Map.get(unread.seen, s.path)),
      task: s.task
    }

  defp seen(nil), do: nil
  defp seen(at), do: Files.iso(at)

  @doc false
  # Every thread on a household document (seshat#129), each with its
  # kind and its task: the house document thread and each task's work
  # document thread on it, by path.
  def doc_threads(%Actor{} = actor, path),
    do: Core.reading(actor, :house, &doc_threads_of(&1, path))

  defp doc_threads_of(w, path) do
    with {:ok, rows} <- discussed(w, path) do
      {:ok,
       rows
       |> Enum.sort_by(& &1.path)
       |> Enum.map(&Map.take(&1, [:path, :title, :thread_kind, :task]))}
    end
  end

  # An imported space's from its rows (`Model.discussed/2`), else from
  # its files.
  defp discussed(w, path) do
    if Files.imported?(w) do
      {:ok, Model.discussed(w, path)}
    else
      with {:ok, view} <- Files.view(w), do: {:ok, Files.discussed(view, path)}
    end
  end
end
