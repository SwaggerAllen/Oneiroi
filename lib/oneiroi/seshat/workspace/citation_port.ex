defmodule Oneiroi.Seshat.Workspace.CitationPort do
  @moduledoc "The workspace's side of citations' port (`Oneiroi.Seshat.Citations.WorkspacePort`, plan 3.7)."

  alias Oneiroi.Seshat.Workspace.Space
  @behaviour Oneiroi.Seshat.Citations.WorkspacePort

  @impl true
  def house(household_id), do: Space.house(household_id)

  @impl true
  def succession(workspace_id), do: Space.succession(workspace_id)
end
