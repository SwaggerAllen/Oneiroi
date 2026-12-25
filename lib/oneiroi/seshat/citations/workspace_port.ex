defmodule Oneiroi.Seshat.Citations.WorkspacePort do
  @moduledoc """
  What citations read of the workspace: a house's or succession's workspace. A port rather than a call:
  the workspace calls citations at its writes and reads, so a call back from
  citations would be the cycle Boundary and `mix xref graph --format
  cycles` reject (plan 3.7). The implementation is
  `Oneiroi.Seshat.Workspace.CitationPort`, which the Workspace facade declares in the
  system's `ports` registry (`Citations.Ports`, apsu#93).
  """

  alias Oneiroi.Seshat.Citations.Ports

  @doc "A house's workspace (`Workspace.house/1`)."
  @callback house(household_id :: String.t()) :: map()

  @doc "A succession's workspace, or nil (`Workspace.succession/1`)."
  @callback succession(workspace_id :: String.t()) :: map() | nil

  @doc "The workspace's implementation."
  @spec impl() :: module()
  def impl, do: Ports.impl(__MODULE__)
end
