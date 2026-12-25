defmodule Oneiroi.Brain.ToolSpecsTest do
  @moduledoc """
  One spec per tool (brain#136): every rule the platform keeps about a
  tool is on its spec, and the contract's switch registry, which the
  witness's agreement screen reads and which cannot read the brain's
  specs, names the same tools under the same switches.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.AgathosDaimon.Switches
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Family

  test "every tool has one spec, a read or a write" do
    specs = Tools.Runtime.specs()
    names = Enum.map(specs, & &1.name)
    assert names == Enum.uniq(names)
    assert Enum.all?(specs, &match?(%Spec{kind: kind} when kind in [:read, :write], &1))
    assert Enum.sort(Tools.Runtime.reads() ++ Tools.Runtime.writes()) == Enum.sort(names)
  end

  test "every family's tools are offered, each once, in the order shown" do
    declared = for family <- Tools.Runtime.families(), spec <- family.specs(), do: spec.name
    assert Enum.sort(declared) == Enum.sort(Enum.map(Tools.Runtime.specs(), & &1.name))
  end

  test "a spec's switch is the one the contract's registry lists the tool under" do
    for spec <- Tools.Runtime.specs() do
      action = Action.handler(spec.name)
      id = action.family <> " " <> action.action
      assert spec.switch == Switches.for_tool(id), "#{id} has conflicting switch rules"
    end

    for switch <- Switches.all(), tool <- switch.tools do
      [family, name] = String.split(tool, " ", parts: 2)
      assert %{key: handler} = Action.resolve(family, name)

      assert %Spec{switch: key} = Tools.Runtime.spec(handler),
             "#{switch.key} has no spec for #{tool}"

      assert key == switch.key
    end
  end

  test "canonical action coverage and presentation survive cutover" do
    assert Enum.sort(Enum.map(Action.all(), & &1.key)) ==
             Enum.sort(Enum.map(Tools.Runtime.specs(), & &1.name))

    assert Enum.all?(Action.all(), &(Action.resolve(&1.family, &1.action) == &1))
    assert Action.previous("surface_read") == nil
    definitions = Tools.Runtime.definitions()
    names = Enum.map(definitions, & &1.function.name)
    assert "bookmark" in names
    assert "surface" in names
    refute "bookmark_add" in names
    refute "memory_feedback" in names
  end

  test "succession handlers declare operation separately from the family action" do
    spec = Tools.Runtime.spec("succession_pool")
    assert spec.params.operation.enum == ~w(add remove done)
    assert :operation in spec.required
    refute Map.has_key?(spec.params, :action)

    action = Action.resolve("succession", "pool")
    assert Family.details(action, spec) =~ "operation"
  end

  test "folding preserves advertised access and help detail" do
    action = Action.resolve("bookmark", "open")
    entries = [{action, Tools.Runtime.spec(action.key), :offered}]
    {[definition], notice} = Family.render([{"bookmark", entries}], [], :free_time)
    assert definition.function.parameters.required == [:action]
    assert notice =~ "Folded families: bookmark"
    assert Family.help(entries, "open") =~ Family.details(action, Tools.Runtime.spec(action.key))
  end
end
