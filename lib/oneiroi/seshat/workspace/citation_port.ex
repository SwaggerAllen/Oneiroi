defmodule Oneiroi.Seshat.Workspace.CitationPort do
  @moduledoc "The workspace's side of citations' port (`Oneiroi.Seshat.Citations.WorkspacePort`, plan 3.7)."
  @behaviour Oneiroi.Seshat.Citations.WorkspacePort

  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Files

  @impl true
  def house(household_id), do: Workspace.house(household_id)

  @impl true
  def succession(workspace_id), do: Workspace.succession(workspace_id)

  @impl true
  defdelegate frontmatter(text), to: Files

  @impl true
  defdelegate short(sha), to: Files
end
