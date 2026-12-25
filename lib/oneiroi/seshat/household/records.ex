defmodule Oneiroi.Seshat.Household.Records do
  @moduledoc """
  Files the platform renders into the household repository from rows
  (spec §6.10, repo first): the house queue's task index documents under
  `tasks/` (sunna#80, lily:design/queue-ia §4) and the cutover's record
  of the old queue under `records/` (§6.2). Only those two folders; a
  file whose words are unchanged is not written again, so a render that
  changes nothing makes no commit.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Workspace

  @folders ["records/", "tasks/"]

  @doc false
  # `files`: `[{path, text}]`. Answers the commit, or `:nothing`.
  def write(household_id, files, message, %Actor{} = actor) do
    if Enum.all?(files, fn {path, text} -> allowed?(path) and is_binary(text) end) do
      w = Workspace.core_house(household_id)

      with {:ok, _view} <- Workspace.core_provision_for_write(w) do
        Workspace.files_locked(w, &commit_changed(&1, w, files, message, actor))
      end
    else
      {:error, Error.new(:seshat_household_invalid, :seshat_household_records_path)}
    end
  end

  defp commit_changed(view, w, files, message, actor) do
    changes =
      for {path, text} <- files,
          Workspace.files_file(view, path) != text,
          do: {:put, path, text, Map.get(Workspace.files_files(view), path)}

    case changes do
      [] -> {:ok, :nothing}
      changes -> Workspace.files_commit(view, changes, message, Workspace.core_author(w, actor))
    end
  end

  defp allowed?(path),
    do:
      is_binary(path) and Enum.any?(@folders, &String.starts_with?(path, &1)) and
        not String.contains?(path, "..") and String.ends_with?(path, [".md", ".json"])
end
