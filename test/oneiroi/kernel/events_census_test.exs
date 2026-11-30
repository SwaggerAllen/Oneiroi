defmodule Oneiroi.EventsCensusTest do
  @moduledoc """
  A system's `events/0` is read off its `Events` namespace
  (`Oneiroi.Event.Codec.declared/1`): every event module under it, at
  the version the module declares. What that cannot see is an event
  compiled anywhere else, so this holds the other half: every event
  module the application compiles is declared by exactly one system,
  and nothing a system declares is not an event. The test support's
  own events are no system's and are left out. The registry is what
  the audit and the fixture test read, so a module missing from it is a
  shape nothing guards (conventions §6).
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Oneiroi.Event.Codec

  @systems Application.compile_env!(:oneiroi, :components)

  test "every event module is in exactly one system's events/0, at its own version" do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)

    declared =
      for system <- @systems,
          Code.ensure_loaded?(system),
          function_exported?(system, :events, 0),
          {module, version} <- system.events(),
          do: {module, version, system}

    for {module, version, system} <- declared do
      assert Codec.event_module?(module),
             "#{inspect(system)} declares #{inspect(module)}, which is not an event"

      assert module.__version__() == version
    end

    by_module = Enum.group_by(declared, &elem(&1, 0), &elem(&1, 2))

    for module <- modules, Codec.event_module?(module), shipped?(module) do
      assert [_one] = Map.get(by_module, module, []),
             "#{inspect(module)} is an event declared by #{inspect(Map.get(by_module, module, []))}: " <>
               "an event lives under its system's Events namespace, which is what declares it"
    end
  end

  test "an event naming added: fields reads an older line as it decodes, through its own upcaster" do
    added =
      for system <- @systems,
          Code.ensure_loaded?(system),
          function_exported?(system, :events, 0),
          {module, _version} <- system.events(),
          module.__added__() != [],
          do: module

    assert added != []

    for module <- added do
      older = struct(module, actor: nil, at: nil)

      assert Upcaster.impl_for(older) != Upcaster.Any,
             "#{inspect(module)} names added: fields and has no upcaster"

      assert Upcaster.upcast(older, %{}) == older
      assert Enum.all?(module.__added__(), &Map.has_key?(older, &1))
    end
  end

  # Compiled from `lib/`: the test support's own events (`Oneiroi.Test.*`)
  # are fixtures, no system's.
  defp shipped?(module) do
    source = module.module_info(:compile)[:source] |> to_string()
    String.contains?(source, "/lib/")
  end
end
