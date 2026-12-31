defmodule Oneiroi.Seshat.Citations.TaskMove do
  @moduledoc """
  A task index's two paths on one lineage (seshat/citations#20, #21).
  The subject is available through both repository history adapters. It
  carries the move's identity and both paths so the rebuild can read
  either history in isolation. The trailer also names the move for git.
  """

  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  def message(m), do: subject(m) <> "\n\nTask-Move-Id: #{m.id}"

  defp subject(m),
    do: "Move task index #{m.old_path} to #{m.new_path} (#{m.id} #{m.lineage})"

  def parse("Move task index " <> rest) do
    with ["tasks/" <> _ = old, "to", "tasks/" <> _ = new, "(" <> id, tail] <-
           String.split(rest, " "),
         {:ok, _} <- Ecto.UUID.cast(id),
         {:ok, lineage} <- Ecto.UUID.cast(String.trim_trailing(tail, ")")) do
      %{id: id, old_path: old, new_path: new, lineage: lineage}
    else
      _ -> nil
    end
  end

  def parse(_), do: nil

  def pending({:household, h}, "tasks/" <> _ = path) do
    Enum.find(Sunna.unfinished_task_moves(h), &(path in [&1.old_path, &1.new_path]))
  end

  def pending(_, _), do: nil

  def phase(repo, m), do: elem(state(repo, m), 0)

  # Never infer a landed commit merely from a path's presence or absence.
  def state(repo, m) do
    with {:ok, files} <- SimaQian.repo_snapshot(repo),
         {:ok, history} <- SimaQian.repo_history(repo, m.new_path, 1) do
      locate(repo, m, files, List.first(history))
    else
      _ -> {"unknown", nil}
    end
  end

  defp locate(repo, m, files, latest) do
    cond do
      landed_commit?(m, latest, files[m.new_path]) && !files[m.old_path] ->
        if recorded?(repo, m, latest.commit), do: {"finish", latest}, else: {"record", latest}

      files[m.old_path] && !files[m.new_path] ->
        {"index", files[m.old_path]}

      true ->
        {"unknown", nil}
    end
  end

  defp landed_commit?(m, %{blob: blob, subject: msg}, blob) when is_binary(blob),
    do: msg == subject(m)

  defp landed_commit?(_, _, _), do: false

  defp recorded?(repo, m, sha) do
    landed?(repo, m.old_path, m.lineage, sha, "moved_out") and
      landed?(repo, m.new_path, m.lineage, sha, "moved_in")
  end

  defp landed?(repo, path, lineage, sha, event) do
    Enum.any?(PathHistory.house_rows(repo, path), fn row ->
      row.event == event and row.commit == sha and row.lineage == lineage
    end)
  end

  def rows({kind, id}, m, commit) do
    {:ok, instant, _} = DateTime.from_iso8601(commit.at)
    at = %{instant | microsecond: {elem(instant.microsecond, 0), 6}}

    for {path, other, event} <- [
          {m.old_path, m.new_path, "moved_out"},
          {m.new_path, m.old_path, "moved_in"}
        ] do
      %{
        scope_kind: kind,
        scope_id: id,
        path: path,
        other_path: other,
        lineage: m.lineage,
        commit: commit.commit,
        at: at,
        event: event,
        author: SimaQian.repo_platform().name
      }
    end
  end
end
