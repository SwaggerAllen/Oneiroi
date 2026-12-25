defmodule Oneiroi.Seshat.Citations.Ports do
  @moduledoc """
  The implementation of a port citations reads a sibling through, found
  in Seshat's `ports` registry (apsu#93): each implementing subsystem's
  facade declares `{port, implementation}` under `ports/0`, so the port
  names no sibling and no sibling depends on citations for it. Read
  once a port and kept, as the registry walks the application's modules.
  """

  alias Oneiroi.Subsystem.Registry

  @doc "The module that implements `port`, as the registry names it."
  @spec impl(module()) :: module()
  def impl(port) do
    case :persistent_term.get({__MODULE__, port}, nil) do
      nil ->
        impl = find(port)
        :persistent_term.put({__MODULE__, port}, impl)
        impl

      impl ->
        impl
    end
  end

  # The system as an atom: citations is a subsystem of it, and an alias
  # here would be a reference back up to the system's own facade.
  defp find(port) do
    :"Elixir.Oneiroi.Seshat"
    |> Registry.registry(:ports)
    |> Enum.find_value(fn {_facade, {declared, impl}} -> declared == port and impl end) ||
      raise ArgumentError, "no Seshat subsystem declares an implementation of #{inspect(port)}"
  end
end
