defmodule Oneiroi.AgathosDaimon.CoderNames do
  @moduledoc """
  The coder runtimes and the names their adapters take (sunna#217,
  kumbukumbu#169). Pure: the aggregate and the reads both name them, so
  they live apart from either.

  A runtime is a name with a coder adapter registered for it,
  `coder-<runtime>`; the adapter named `coding-agent` before the rename
  is Claude Code's. The set is open: adding a runtime is an entry here.
  """

  @runtimes ["claude-code", "codex"]
  @cap 4

  @doc "The coder runtimes the platform knows."
  @spec runtimes() :: [String.t()]
  def runtimes, do: @runtimes

  @doc "The cap on secondary runs at once while her witness has set none (sunna#218)."
  @spec default_cap() :: pos_integer()
  def default_cap, do: @cap

  @doc "The runtime a coder adapter's name stands for, or nil for any other adapter."
  @spec adapter_runtime(String.t() | nil) :: String.t() | nil
  def adapter_runtime("coding-agent"), do: "claude-code"
  def adapter_runtime("coder-" <> runtime) when runtime in @runtimes, do: runtime
  def adapter_runtime(_other), do: nil

  @doc "Whether an adapter's name is her writing room's, held to the room's rule (dioscuri#23)."
  @spec writing_room?(String.t() | nil) :: boolean()
  def writing_room?(adapter), do: adapter == "writing-room"

  @doc "What a runtime is called where it is read: `Codex`, `Claude Code`; else its name."
  @spec runtime_name(String.t() | nil) :: String.t()
  def runtime_name("claude-code"), do: "Claude Code"
  def runtime_name("codex"), do: "Codex"
  def runtime_name(nil), do: "her coder"
  def runtime_name(other), do: other

  @doc "The coder adapter's name for a runtime."
  @spec adapter_name(String.t()) :: String.t()
  def adapter_name(runtime), do: "coder-" <> runtime
end
