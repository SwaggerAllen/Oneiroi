defmodule Oneiroi.Brain.Toolkit.Ports do
  @moduledoc """
  The provider of a port a lower subsystem calls up through (apsu#93):
  each providing subsystem's facade declares `{port, provider}` under
  `ports/0`, a system registry of Brain's, so the caller names no
  sibling and depends on none. A tool that wakes a session (a redo, a
  forward out of a sealed mail wake) asks the `:session_wake` and
  `:forward_wake` ports, which the turn provides: the turn runs these
  tools, so a dependency on it from below would close a cycle. Read once
  a port and kept, as the registry walks the application's modules.
  """

  alias Oneiroi.Subsystem.Registry

  @doc "The facade providing `port`, as Brain's `ports` registry names it; raises when none does."
  @spec impl(atom()) :: module()
  def impl(port) when is_atom(port) do
    case :persistent_term.get({__MODULE__, port}, nil) do
      nil ->
        impl = find(port)
        :persistent_term.put({__MODULE__, port}, impl)
        impl

      impl ->
        impl
    end
  end

  # The system as an atom: the toolkit is a subsystem of it, and an alias
  # here would be a reference back up to the system's own facade.
  defp find(port) do
    :"Elixir.Oneiroi.Brain"
    |> Registry.registry(:ports)
    |> Enum.find_value(fn {_facade, {declared, provider}} -> declared == port and provider end) ||
      raise ArgumentError, "no Brain subsystem provides the #{inspect(port)} port"
  end
end
