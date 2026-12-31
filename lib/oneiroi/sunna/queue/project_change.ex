defmodule Oneiroi.Sunna.Queue.ProjectChange do
  @moduledoc "The household's project decision, from its stream and the facts read under the queue lock (sunna/queue#100 to #103)."
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  def refuse(words),
    do: {:error, Error.new(:sunna_project_move_refused, :sunna_project_change, named: words)}

  def house_only,
    do:
      refuse(
        "Changing a task's project is for the house queue alone, never a succession workspace."
      )

  def allowed?(t, actor),
    do:
      is_nil(t.archived_at) and
        (actor.kind == :witness or Rules.assignee_of_actor(actor) == t.owner)

  def held(s, c) do
    path = c.index || path(c.project, c.slug)

    Enum.find_value(s.project_moves, fn {n, m} ->
      if (m.old_project == c.project and s.tasks[n].slug == c.slug) or
           path in [m.old_path, m.new_path],
         do:
           refuse(
             "Unfinished move #{m.move_id} of task ##{n} holds #{m.old_path} and #{m.new_path}."
           )
    end)
  end

  defp path(project, slug), do: "tasks/#{project}/#{slug}.md"

  # The same checks precede preparation and run again on dispatch. A
  # preview never yields an event the household could accidentally store.
  def decide(s, c) do
    case preview(s, c) do
      {:ready, old, new, later, closed} -> checked(c, old, new, later, closed)
      other -> other
    end
  end

  def preview(s, c) do
    t = c.context.task

    cond do
      not c.context.house ->
        house_only()

      is_nil(t) or is_nil(s.tasks[c.task]) ->
        refuse("No such task ##{c.task}.")

      t.archived_at ->
        refuse("Task ##{c.task} is archived.")

      not allowed?(t, c.actor) ->
        refuse("Only task ##{c.task}'s owner or a witness may change its project.")

      true ->
        availability(s, c, t)
    end
  end

  defp availability(s, c, t) do
    pending = s.project_moves[c.task]

    cond do
      pending && pending.new_project == c.project ->
        []

      pending ->
        refuse(
          "Task ##{c.task} has unfinished move #{pending.move_id} to #{pending.new_project}."
        )

      t.project != s.tasks[c.task].project or c.context.board.revision != s.backlog_revision ->
        refuse("The queue changed. Read the task again.")

      c.note != nil and not Rules.words?(c.note, Rules.words()) ->
        refuse("Supply a nonblank note of at most #{Rules.words()} characters or omit it.")

      true ->
        destination(s, c, t)
    end
  end

  defp destination(s, c, t) do
    p = c.project

    cond do
      p == t.project ->
        refuse("Task ##{t.number} is already in its current project #{p}.")

      p == "sessions" and is_nil(t.session) ->
        refuse("Only a delegated session's task may move to sessions.")

      not is_binary(p) or is_nil(s.projects[p]) ->
        refuse("Unknown project #{inspect(p)}.")

      s.projects[p].status != "open" ->
        refuse("Project #{p} is closed.")

      true ->
        slug(s, c, t, p)
    end
  end

  defp slug(s, c, t, p) do
    case Enum.find_value(s.tasks, fn {n, x} -> x.project == p and x.slug == t.slug and n end) do
      nil ->
        check_index(s, c, t)

      holder ->
        status = if holder in c.context.archived, do: "archived", else: "not archived"
        refuse("Task ##{holder} (#{status}) holds slug #{t.slug} in #{p}.")
    end
  end

  defp check_index(s, c, t) do
    old = t.index_doc
    new = if old == path(t.project, t.slug), do: path(c.project, t.slug), else: old

    cond do
      blocked = held(s, %{project: c.project, slug: t.slug, index: new}) ->
        blocked

      new != old && c.context.paths[new] ->
        refuse("Task ##{c.context.paths[new]} holds index #{new}.")

      true ->
        board(c, t, new)
    end
  end

  defp board(c, t, new) do
    before = c.context.board
    later = Backlog.schedule_task(before, t.number, %{project: c.project})
    closed = Backlog.schedule_closing(before, later)

    if closed != [] and c.actor.kind != :witness do
      refuse(
        "This move would close " <>
          Enum.map_join(closed, ", ", &"task ##{&1}") <>
          ". Only a witness may unschedule tasks."
      )
    else
      {:ready, t.index_doc, new, later, closed}
    end
  end

  defp checked(%{prepared: {:error, %{details: details}}}, _, _, _, _),
    do: refuse(details[:named])

  defp checked(%{prepared: {:ok, lineage}} = c, old, new, later, closed)
       when old == new or is_binary(lineage) do
    t = c.context.task
    before = c.context.board
    dest = Enum.find_value(later.live, &(&1.number == t.number && &1.batch))
    changed = t.batch != dest and Enum.any?(before.live, &(&1.number == t.number))

    %E.TaskProjectChanged{
      id: c.id,
      task: t.number,
      actor: c.actor,
      at: c.at,
      note: c.note,
      move_id: c.move_id,
      revision: c.move_id,
      old_project: t.project,
      new_project: c.project,
      old_path: t.index_doc,
      new_path: new,
      lineage: lineage,
      left: if(changed, do: t.batch),
      joined: if(changed, do: dest),
      opened: Backlog.schedule_opening(before, later),
      closed: closed
    }
  end

  defp checked(_, _, new, _, _),
    do: refuse("The index at #{new} and its lineage must be checked first.")

  def complete(s, c) do
    case s.project_moves[c.task] do
      %{move_id: id, new_path: path, lineage: lineage}
      when id == c.move_id and c.verified == {path, lineage} and c.actor.kind == :job and
             c.actor.id == "task_move" ->
        %E.TaskProjectMoveCompleted{
          id: c.id,
          task: c.task,
          actor: c.actor,
          at: c.at,
          note: c.note,
          move_id: id,
          new_path: path
        }

      _ ->
        refuse("No verified unfinished move #{c.move_id} for task ##{c.task}.")
    end
  end

  def record(e) do
    %{
      id: e.move_id,
      task: e.task,
      old_project: e.old_project,
      new_project: e.new_project,
      old_path: e.old_path,
      new_path: e.new_path,
      lineage: e.lineage,
      since: DateTime.to_iso8601(e.at),
      actor: Rules.assignee_of_actor(e.actor),
      stopped: false,
      last_failure: nil
    }
  end
end
