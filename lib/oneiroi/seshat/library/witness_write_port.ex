defmodule Oneiroi.Seshat.Library.WitnessWritePort do
  @moduledoc """
  What a write of the witness's to her document tells the memory door
  (seshat#137). A port rather than a call: the memory door reads the
  library, so a call from the library's write would be the cycle Boundary
  and `mix xref graph --format cycles` reject. The implementation is
  `Oneiroi.Seshat.MemoryReports.Notices`, which the MemoryReports facade
  declares in the system's `ports` registry (apsu#93).
  """

  alias Oneiroi.Subsystem.Registry

  @doc "Records the notice for a write of his to `path` with `content`; `:ok` whatever the store says."
  @callback witness_wrote(
              resident_id :: String.t(),
              path :: String.t(),
              content :: String.t(),
              actor :: Oneiroi.Actor.t()
            ) :: :ok

  @doc "The implementation the registry names, read once and kept."
  @spec impl() :: module()
  def impl do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        impl = find()
        :persistent_term.put(__MODULE__, impl)
        impl

      impl ->
        impl
    end
  end

  # The system as an atom, as `Citations.Ports` names it.
  defp find do
    :"Elixir.Oneiroi.Seshat"
    |> Registry.registry(:ports)
    |> Enum.find_value(fn {_facade, {port, impl}} -> port == __MODULE__ and impl end) ||
      raise ArgumentError,
            "no Seshat subsystem declares an implementation of #{inspect(__MODULE__)}"
  end
end
