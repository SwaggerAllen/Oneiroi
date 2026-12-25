defmodule Oneiroi.Brain.Tools.ToolUseWorker do
  @moduledoc "Fold expired UTC days even for residents who no longer take turns (brain#211)."
  use Oneiroi.Worker, queue: :brain_tool_use

  alias Oneiroi.Brain.Tools.ToolUse

  def run(%{}), do: ToolUse.fold()
end
