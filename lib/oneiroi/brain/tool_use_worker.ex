defmodule Oneiroi.Brain.ToolUseWorker do
  @moduledoc "Fold expired UTC days even for residents who no longer take turns (brain#211)."
  use Oneiroi.Worker, queue: :brain_tool_use

  alias Oneiroi.Brain.ToolUse

  def run(%{}), do: ToolUse.fold()
end
