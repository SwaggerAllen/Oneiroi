defmodule Oneiroi.AgathosDaimon.Coders do
  @moduledoc """
  Her coders (sunna#217, sunna#218): the runtimes a resident's coding
  agent runs on, which one is primary (the one the queue sees) and which
  secondary, the fallback switch and the cap on the secondary's runs at
  once.

  A runtime is a name with a coder adapter registered for it
  (kumbukumbu#169), `coder-<runtime>`; the adapter named `coding-agent`
  before the rename is Claude Code's. Never set, the roles are her
  registered coder adapters in registration order: the first primary, the
  later ones secondary, so one coder is primary with no secondary.
  """

  alias Oneiroi.AgathosDaimon.Residents

  @runtimes ["claude-code", "codex"]
  @cap 4

  @doc "The coder runtimes the platform knows (an open set: adding one is an entry here)."
  @spec runtimes() :: [String.t()]
  def runtimes, do: @runtimes

  @doc "The cap on secondary runs at once while the witness has set none."
  @spec default_cap() :: pos_integer()
  def default_cap, do: @cap

  @doc "The runtime a coder adapter's name stands for, or nil for any other adapter."
  @spec adapter_runtime(String.t() | nil) :: String.t() | nil
  def adapter_runtime("coding-agent"), do: "claude-code"
  def adapter_runtime("coder-" <> runtime) when runtime in @runtimes, do: runtime
  def adapter_runtime(_other), do: nil

  @doc "The coder adapter's name for a runtime."
  @spec adapter_name(String.t()) :: String.t()
  def adapter_name(runtime), do: "coder-" <> runtime

  @doc """
  Her live coder adapters' runtimes, in the order first registered: a
  `brain` adapter whose name is a coder's, revoked ones left out, each
  runtime once.
  """
  @spec registered(String.t()) :: [String.t()]
  def registered(resident_id) do
    resident_id
    |> Residents.adapters()
    |> Enum.filter(&(is_nil(&1.revoked_at) and &1.role == "brain"))
    |> Enum.map(&{adapter_runtime(&1.adapter), first_registered(&1)})
    |> Enum.reject(&is_nil(elem(&1, 0)))
    |> Enum.sort_by(&elem(&1, 1), &before?/2)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
  end

  @doc "Her coders as derived from registration, never set (sunna#218)."
  @spec derived(String.t()) :: map()
  def derived(resident_id) do
    {primary, secondaries} =
      case registered(resident_id) do
        [] -> {nil, []}
        [first | rest] -> {first, rest}
      end

    %{
      primary: primary,
      secondaries: secondaries,
      fallback: true,
      cap: @cap,
      set: false,
      limited: %{}
    }
  end

  defp first_registered(adapter),
    do: Map.get(adapter, :first_registered_at) || adapter.registered_at

  defp before?(nil, _b), do: false
  defp before?(_a, nil), do: true
  defp before?(a, b), do: DateTime.compare(a, b) != :gt
end
