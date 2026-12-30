defmodule Oneiroi.Sunna.Ports do
  @moduledoc """
  The contracts a lower subsystem calls and a higher one provides
  (systems/sunna/ports.md). A lower subsystem that must reach up (the
  queue binding a take to her coder's conversation, the work line running
  a check-in step) names the port; the subsystem above declares itself
  its provider in its facade's `provides/0`, a system registry
  (`Oneiroi.Subsystem.Registry`, apsu#93). The table is read at run time,
  so neither compiler sees an edge upward, and it is gathered once and
  kept in `:persistent_term`.

  Every port has exactly one provider: none, or two, raises naming the
  port.
  """
  use Boundary,
    deps: [],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :ports

  alias Oneiroi.Subsystem.Registry

  @ports [:queue_binder, :scheduled_steps, :work_check, :listens, :settlement]
  @key {__MODULE__, :providers}

  # The system's own module as an atom, read at run time: the ports sit
  # under every subsystem and depend on none, the system included.
  @system :"Elixir.Oneiroi.Sunna"

  @doc "The ports this system declares, each needing exactly one provider."
  @spec ports() :: [atom()]
  defexport(ports(), span: false, do: @ports)

  @doc "The facade providing `port`; raises when no subsystem provides it."
  @spec impl!(atom()) :: module()
  defexport impl!(port), span: false do
    case Map.fetch(providers(), port) do
      {:ok, provider} ->
        provider

      :error ->
        raise ArgumentError, "no subsystem of Oneiroi.Sunna provides the #{inspect(port)} port"
    end
  end

  @doc false
  @spec providers() :: %{atom() => module()}
  def providers do
    case :persistent_term.get(@key, nil) do
      nil ->
        table = gather(Registry.registry(@system, :provides))
        :persistent_term.put(@key, table)
        table

      table ->
        table
    end
  end

  @doc false
  # The table from `{facade, {port, provider}}` entries: a port provided
  # twice, or one this module does not declare, raises naming it.
  @spec gather([{module(), {atom(), module()}}]) :: %{atom() => module()}
  def gather(entries) do
    Enum.reduce(entries, %{}, fn {facade, {port, provider}}, table ->
      cond do
        port not in @ports ->
          raise ArgumentError,
                "#{inspect(facade)} provides #{inspect(port)}, which is no port of Oneiroi.Sunna"

        Map.has_key?(table, port) ->
          raise ArgumentError,
                "#{inspect(port)} is provided by #{inspect(table[port])} and #{inspect(provider)}"

        true ->
          Map.put(table, port, provider)
      end
    end)
  end
end
