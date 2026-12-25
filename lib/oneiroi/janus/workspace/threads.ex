defmodule Oneiroi.Janus.Workspace.Threads do
  @moduledoc """
  The workspace's threads (janus#54), as history. A remark, a pass and a
  turn were this aggregate's commands until the step threads became real
  threads of the succession's workspace under the house's rounds
  (janus#126, #127): their commands are retired, and what was said under
  them (`WorkspaceRemarked`, `WorkspaceSkipped`, `TurnGiven`) is still
  folded here and still renders in its thread. Nothing of the
  aggregate's state rests on what is said.
  """

  @steps ~w(pool questions c0)

  @doc "The steps with a thread members speak in."
  def steps, do: @steps

  def apply(cur, _event), do: cur
end
