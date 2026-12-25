defmodule Oneiroi.EventTypesTest do
  @moduledoc """
  The frozen type table (apsu#89, `priv/event_types.lock`): every event
  module the application ships has its row, every row names an event
  module, and an event goes through the store's serializer under its
  row's string and comes back as itself. Today every row's string is
  the module's own name, so the log and the new writes are what
  Commanded's default provider made them.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Mapper
  alias Commanded.EventStore.TypeProvider
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Event.Codec
  alias Oneiroi.Event.Types
  alias Oneiroi.Test.PlainEvent

  @at ~U[2026-12-24 12:00:00.000000Z]

  test "the store's type provider is the table" do
    assert TypeProvider.type_provider() == Types
  end

  test "every event module the application ships has a row in the table" do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)
    rows = Types.table() |> Map.values() |> MapSet.new()

    missing =
      for m <- modules, Codec.event_module?(m), shipped?(m), not MapSet.member?(rows, m), do: m

    assert missing == [],
           "events with no row in priv/event_types.lock (add one, its string the module's name): " <>
             Enum.map_join(missing, ", ", &inspect/1)
  end

  test "every row names an event module the application ships" do
    stale =
      for {type, m} <- Types.table(), not (Codec.event_module?(m) and shipped?(m)), do: {type, m}

    assert stale == [],
           "rows naming no event module (a renamed module changes its row's module, never its string): " <>
             inspect(stale)
  end

  test "every event is written under its row's string, today its module's name, and reads back as itself" do
    for {type, module} <- Types.table() do
      event = struct(module, actor: Actor.new(:resident, "r1", "m"), at: @at)
      %{event_type: written, data: data} = Mapper.map_to_event_data(event, [])

      assert written == type
      assert written == Atom.to_string(module), "#{type}: the string is not the old default"

      assert data |> JsonSerializer.serialize() |> JsonSerializer.deserialize(type: written) ==
               event

      assert Types.wire(module) == inspect(module)
    end
  end

  test "a struct the table does not name keeps its module's name both ways" do
    event = %PlainEvent{actor: Actor.new(:resident, "r1", "m"), at: @at, name: "x"}
    type = TypeProvider.to_string(event)

    assert type == "Elixir.Oneiroi.Test.PlainEvent"
    assert %PlainEvent{} = TypeProvider.to_struct(type)
    assert event |> JsonSerializer.serialize() |> JsonSerializer.deserialize(type: type) == event
  end

  # Compiled from lib/: the test support's own events are fixtures.
  defp shipped?(module) do
    String.contains?(to_string(module.module_info(:compile)[:source]), "/lib/")
  end
end
