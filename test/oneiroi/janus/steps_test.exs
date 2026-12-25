defmodule Oneiroi.Janus.StepsTest do
  @moduledoc """
  The step registry (janus#75, #80): every step declared, and every
  event the succession records either reacted to by a declared step or
  ignored on purpose. Nothing falls back: an event that is neither is
  an event nobody decided what it brings with it.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Steps.Engine
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Succession
  alias Oneiroi.Subsystem.Registry

  test "every step is declared, in the walk's order" do
    assert Keyword.keys(Steps.steps()) ==
             ~w(proposal pool invitation questions c0 tags packet panel screening judging results room deciding encounter consent farewell next cutover)a

    assert Enum.map(Steps.declared(), & &1.key) == Keyword.keys(Steps.steps())
  end

  test "every event the succession records is claimed: reacted to by a step, or ignored on purpose" do
    unclaimed =
      for {event, _version} <- Oneiroi.Janus.events(), not Steps.claimed?(event), do: event

    assert unclaimed == []
  end

  test "an event is never both reacted to and ignored" do
    reacted =
      for step <- Steps.declared(),
          e <- Enum.flat_map(step.wakes ++ step.timers, &on/1) ++ step.handles,
          do: e

    assert Enum.filter(Steps.ignored(), &(&1 in reacted)) == []
  end

  test "every wake's name is unique within its step, and every timer's kind across the steps" do
    for step <- Steps.declared() do
      names = Enum.map(step.wakes, & &1.name)
      assert names == Enum.uniq(names), "#{step.key} names a wake twice"
    end

    kinds = for step <- Steps.declared(), t <- step.timers, do: t.kind
    assert kinds == Enum.uniq(kinds)
  end

  test "each subsystem declares its own steps; the engine refuses a step twice, missing or outside the walk (janus/steps#4)" do
    entries = Registry.registry(Oneiroi.Janus, :own_steps)
    assert Engine.declared_steps(entries) == Steps.steps()

    [{facade, {key, mod}} | _] = entries

    assert_raise ArgumentError, ~r/#{key} declared by/, fn ->
      Engine.declared_steps([{facade, {key, mod}} | entries])
    end

    assert_raise ArgumentError, ~r/#{key} declared by no subsystem/, fn ->
      Engine.declared_steps(tl(entries))
    end

    assert_raise ArgumentError, ~r/elsewhere is not in the walk/, fn ->
      Engine.declared_steps([{facade, {:elsewhere, mod}} | entries])
    end
  end

  test "the aggregate's underway stages are the store's" do
    assert Succession.underway() == Store.underway()
  end

  defp on(%{on: {:event, e}}), do: [e]
  defp on(_other), do: []
end
