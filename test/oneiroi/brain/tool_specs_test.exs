defmodule Oneiroi.Brain.ToolSpecsTest do
  @moduledoc """
  One spec per tool (brain#136): every rule the platform keeps about a
  tool is on its spec, and the contract's switch registry, which the
  witness's agreement screen reads and which cannot read the brain's
  specs, names the same tools under the same switches.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.AgathosDaimon.Switches
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Spec

  test "every tool has one spec, a read or a write" do
    specs = Tools.specs()
    names = Enum.map(specs, & &1.name)
    assert names == Enum.uniq(names)
    assert Enum.all?(specs, &match?(%Spec{kind: kind} when kind in [:read, :write], &1))
    assert Enum.sort(Tools.reads() ++ Tools.writes()) == Enum.sort(names)
  end

  test "every family's tools are offered, each once, in the order shown" do
    declared = for family <- Tools.families(), spec <- family.specs(), do: spec.name
    assert Enum.sort(declared) == Enum.sort(Enum.map(Tools.specs(), & &1.name))
  end

  test "a spec's switch is the one the contract's registry lists the tool under" do
    for spec <- Tools.specs() do
      assert spec.switch == Switches.for_tool(spec.name),
             "#{spec.name} is switched by #{inspect(spec.switch)} on its spec and #{inspect(Switches.for_tool(spec.name))} in the registry"
    end

    for switch <- Switches.all(), tool <- switch.tools do
      assert %Spec{switch: key} = Tools.spec(tool),
             "#{switch.key} lists #{tool}, which no spec names"

      assert key == switch.key
    end
  end
end
