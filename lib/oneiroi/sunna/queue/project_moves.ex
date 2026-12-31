defmodule Oneiroi.Sunna.Queue.ProjectMoves do
  @moduledoc "Project changes under the queue lock. Only the worker advances a pending move (sunna/queue#104)."
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue.Actions
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.ProjectChange
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Store.Queue.Task

  # Like scheduled steps, the repository sits above Sunna.
  defp repository, do: :"Elixir.Oneiroi.Seshat"

  def task_project_house_only, do: ProjectChange.house_only()

  def task_move_projects(h, t, actor) do
    if Gaia.household_member?(h, actor) and ProjectChange.allowed?(t, actor) do
      for p <- Reads.projects(h),
          is_nil(t.project_move),
          p.status == "open",
          p.slug != t.project,
          p.slug != "sessions" or is_map(t.session),
          do: p.slug
    end
  end

  def move_task_project(h, n, project, note, actor, enqueue) do
    cond do
      Space.workspace?(h) ->
        task_project_house_only()

      not Gaia.household_member?(h, actor) ->
        ProjectChange.refuse("Only a member of this household may move a task.")

      not is_integer(n) ->
        ProjectChange.refuse("Supply a task number.")

      true ->
        request(h, n, project, note, actor, enqueue)
    end
  end

  defp request(h, n, project, note, actor, enqueue) do
    with {:ok, event} <-
           Moves.locked(h, fn -> change(h, n, project, note, actor, enqueue) end) do
      wait(
        event,
        System.monotonic_time(:millisecond) + Config.fetch!(:sunna, :task_move_wait_ms)
      )
    end
  end

  defp context(h, n) do
    Scope.platform(fn ->
      paths =
        Repo.all(
          from(t in Task,
            where: t.household_id == ^h and t.number != ^n,
            select: {t.index_doc, t.number, t.archived_at}
          )
        )

      %{
        house: true,
        task: Repo.get_by(Task, household_id: h, number: n),
        paths: Map.new(paths, fn {path, num, _} -> {path, num} end),
        archived: for({_, num, at} <- paths, at, do: num),
        board: Backlog.board_load(Repo, h, :live)
      }
    end)
  end

  defp change(h, n, p, note, actor, enqueue) do
    s = Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{h}")

    c = %C.ChangeTaskProject{
      id: h,
      task: n,
      actor: actor,
      at: Clock.now(),
      project: p,
      note: note,
      context: context(h, n),
      move_id: Ecto.UUID.generate()
    }

    case ProjectChange.preview(s, c) do
      [] ->
        resume(h, s.project_moves[n], enqueue)

      {:error, _} = err ->
        err

      {:ready, old, new, _, _} ->
        prepared =
          if old == new, do: {:ok, nil}, else: repository().prepare_task_move(h, n, old, new)

        with {:ok, [written]} <- Commands.queue_dispatch(%{c | prepared: prepared}) do
          Service.check_moved(
            h,
            %{entries: Backlog.board_entries(c.context.board)},
            Actions.arrangement_read(h)
          )

          {:ok, written}
        end
    end
  end

  defp resume(h, e, enqueue) do
    case pending(h, e.move_id) do
      %{stopped: true} = m ->
        with {:ok, _} <- enqueue.(h, m.id, :resume) do
          update(h, %{m | stopped: false, last_failure: nil})
          {:ok, e}
        end

      _ ->
        {:ok, e}
    end
  end

  defp wait(e, deadline) do
    m = if e.old_path != e.new_path, do: pending(e.id, e.move_id)
    remaining = deadline - System.monotonic_time(:millisecond)

    if m && !m.stopped && remaining > 0 do
      receive do
      after
        min(remaining, 50) -> wait(e, deadline)
      end
    else
      move = if m, do: public(e.id, m)
      answer = Map.take(e, [:old_project, :new_project, :left, :joined, :opened, :closed])
      {:ok, Map.merge(answer, %{unfinished_move: move, message: message(e, move)})}
    end
  end

  defp message(e, move) do
    [
      "Task ##{e.task} moved from project #{e.old_project} to #{e.new_project}.",
      if(e.left, do: "Left batch #{e.left}."),
      if(e.joined, do: "Joined batch #{e.joined}."),
      if(e.opened != [], do: "Now scheduled: #{numbers(e.opened)}."),
      if(e.closed != [], do: "Closed: #{numbers(e.closed)}."),
      if(move, do: "Moved, index unfinished (#{move.phase}).")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp numbers(ns), do: Enum.map_join(ns, ", ", &"##{&1}")

  def unfinished_task_moves(h) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Task,
          where: t.household_id == ^h and not is_nil(t.project_move),
          select: t.project_move
        )
      )
      |> Enum.map(&decode/1)
    end)
  end

  defp decode(record) do
    Map.new(
      ~w(id task old_project new_project old_path new_path lineage since actor stopped last_failure)a,
      fn key -> {key, record[to_string(key)]} end
    )
  end

  defp pending(h, id) do
    Scope.platform(fn ->
      case Repo.one(
             from(t in Task,
               where: t.household_id == ^h and t.project_move["id"] == ^id,
               select: t.project_move
             )
           ) do
        nil -> nil
        record -> decode(record)
      end
    end)
  end

  def task_move_view(h, %{project_move: record}) when is_map(record) do
    m = public(h, decode(record))

    index =
      case m.phase do
        "index" -> m.old_path
        "unknown" -> nil
        _ -> m.new_path
      end

    %{index_doc: index, unfinished_move: m}
  end

  def task_move_view(_, t), do: %{index_doc: t.index_doc, unfinished_move: nil}

  defp public(h, m),
    do: m |> Map.drop([:lineage, :task]) |> Map.put(:phase, repository().task_move_phase(h, m))

  defp update(h, m) do
    Scope.platform(fn ->
      Repo.update_all(
        from(t in Task,
          where: t.household_id == ^h and t.number == ^m.task and t.project_move["id"] == ^m.id
        ),
        set: [project_move: m]
      )
    end)
  end

  def recover(h, id, last?) do
    case Moves.locked(h, fn -> run_pending(h, pending(h, id) || {:missing, id}, last?) end) do
      {:error, %{kind: :sunna_queue_lock_busy}} -> {:snooze, 1}
      result -> result
    end
  end

  # The eventual handler can beat projection catch-up after a node
  # restart. Absence in the read model alone cannot mean completion.
  defp run_pending(h, {:missing, id}, _) do
    queue = Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{h}")

    if Enum.any?(queue.project_moves, fn {_, m} -> m.move_id == id end),
      do: {:snooze, 1},
      else: :ok
  end

  defp run_pending(_, %{stopped: true}, _), do: :ok

  defp run_pending(h, m, last?) do
    case advance(h, m, 2) do
      :ok ->
        :ok

      {:error, reason} ->
        words = failure_words(reason)
        update(h, %{m | stopped: last?, last_failure: words})
        if last?, do: alert(h, m, words)
        {:error, words}
    end
  end

  defp failure_words(%{details: details}), do: details[:named] || failure_words(nil)
  defp failure_words(words) when is_binary(words), do: words

  defp failure_words(_),
    do: "Could not verify the index or record its move. Check the repository and queue."

  defp advance(h, m, steps) do
    case repository().task_move_phase(h, m) do
      "finish" ->
        c = %C.CompleteTaskProjectMove{
          id: h,
          task: m.task,
          move_id: m.id,
          verified: {m.new_path, m.lineage},
          actor: Actor.new(:job, "task_move"),
          at: Clock.now(),
          note: "Index and path history verified."
        }

        with {:ok, _} <- Commands.queue_dispatch(c), do: :ok

      phase when phase in ["index", "record"] and steps > 0 ->
        with :ok <- repository().advance_task_move(h, m), do: advance(h, m, steps - 1)

      _ ->
        ProjectChange.refuse("Cannot verify the index at #{m.old_path} or #{m.new_path}.")
    end
  end

  defp alert(h, m, words) do
    for %{kind: "witness", id: id} <- Reads.members(h), do: Gaia.notify(id)

    case Reads.task(h, m.task).task.owner do
      "resident:" <> id ->
        text =
          "Task ##{m.task} moved to #{m.new_project}. Index recovery stopped. #{words} Ask for the same move to resume."

        with {:ok, row} <- AgathosDaimon.fetch(id),
             {:ok, key} <- Kumbukumbu.main_session(id, row.account_id, Actor.platform()) do
          Kumbukumbu.letter_to_session(id, key, text, Actor.platform())
        end

      _ ->
        :ok
    end
  end
end
