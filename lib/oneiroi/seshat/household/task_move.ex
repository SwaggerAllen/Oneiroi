defmodule Oneiroi.Seshat.Household.TaskMove do
  @moduledoc """
  The task index side of a change of project (seshat/household#20).
  Preparation may do an ordinary render. Only the recovery job advances
  the move, one durable step under the repository lock at a time.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.QueueIndex
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  def prepare(h, n, old, new) do
    w = Workspace.house(h)

    result =
      Workspace.under_lock(w, fn view ->
        with {:ok, files} <- SimaQian.repo_snapshot(view.repo),
             :ok <- free(view.repo, files, new),
             {:ok, _} <- ready(files, h, n, old) do
          Citations.ready_task_lineage(view.repo, old)
        end
      end)

    case result do
      {:ok, _} ->
        result

      {:error, %{kind: :seshat_task_index_move}} ->
        result

      _ ->
        {:error,
         Error.new(:seshat_task_index_move, :seshat_task_index_read,
           named:
             "Cannot read #{old} or its history. Run the identity rebuild before moving this task."
         )}
    end
  end

  defp free(repo, files, new) do
    cond do
      files[new] ->
        {:error,
         Error.new(:seshat_task_index_move, :seshat_task_index_file,
           named: "The file at #{new} already holds the destination."
         )}

      lineage = Citations.task_lineage(repo, new) ->
        {:error,
         Error.new(:seshat_task_index_move, :seshat_task_index_lineage,
           named: "Lineage #{lineage} already holds #{new}."
         )}

      true ->
        :ok
    end
  end

  defp ready(files, h, n, old) do
    if files[old], do: {:ok, :ready}, else: QueueIndex.render(h, n)
  end

  def advance(h, m) do
    w = Workspace.house(h)

    Workspace.under_lock(w, fn view ->
      case Enum.find(Sunna.unfinished_task_moves(h), &(&1.id == m.id)) do
        nil -> :ok
        pending -> advance_locked(view, w, pending, Citations.task_move_state(view.repo, pending))
      end
    end)
  end

  defp advance_locked(view, w, m, {"index", base}) do
    with :ok <- free(view.repo, %{}, m.new_path) do
      changes = [
        {:delete, m.old_path, base},
        {:create, m.new_path, QueueIndex.words(w.id, m.task)}
      ]

      by = Workspace.commit_author(w, Actor.platform())

      with {:ok, _} <-
             Workspace.move_task_index(view, changes, Citations.task_move_message(m), by),
           do: :ok
    end
  end

  defp advance_locked(view, w, m, {"record", commit}) do
    with {:ok, words} <- SimaQian.repo_blob(view.repo, commit.blob) do
      changes = [{:delete, m.old_path, :any}, {:create, m.new_path, words}]
      by = Workspace.commit_author(w, Actor.platform())

      :ok =
        Workspace.recover_task_commit(
          w,
          changes,
          commit.commit,
          Citations.task_move_message(m),
          by
        )

      # The house's normal commit dispatch can hand off its projection
      # on timeout. Keep the move visible until readers of that model
      # can see this file without the unfinished move's git fallback.
      if visible?(w, m, words),
        do: Citations.record_task_move(view.repo, m, commit, words),
        else: cannot_verify(m)
    end
  end

  defp advance_locked(_, _, _, {"finish", _}), do: :ok

  defp advance_locked(_, _, m, _), do: cannot_verify(m)

  defp visible?(w, m, words) do
    not Workspace.imported?(w) or
      (is_nil(Workspace.projected_file(w, m.old_path)) and
         Workspace.projected_file(w, m.new_path) == words)
  end

  defp cannot_verify(m),
    do:
      {:error,
       Error.new(:seshat_task_index_move, :seshat_task_index_verify,
         named: "Cannot verify the index at #{m.old_path} or #{m.new_path}."
       )}
end
