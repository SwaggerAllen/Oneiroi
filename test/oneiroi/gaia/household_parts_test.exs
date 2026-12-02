defmodule Oneiroi.Gaia.HouseholdPartsTest do
  @moduledoc """
  The household aggregate's split by concern (gaia#63): one stream, and
  every command its router dispatches and every event it folds belongs
  to exactly one place, the founding or one of its parts.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household
  alias Oneiroi.Gaia.HouseholdRouter

  defp owned(fun), do: Enum.flat_map(Household.parts(), &Kernel.apply(&1, fun, []))

  test "each command the router dispatches is decided in exactly one place" do
    handled = [Commands.FoundHousehold | owned(:handles)]

    assert Enum.sort(handled) == Enum.sort(Enum.uniq(handled)),
           "a command is handled by two parts"

    assert MapSet.new(handled) == MapSet.new(HouseholdRouter.__registered_commands__())
  end

  test "each event is folded in exactly one place" do
    folded = [Events.HouseholdFounded | owned(:folds)]
    assert Enum.sort(folded) == Enum.sort(Enum.uniq(folded)), "an event is folded by two parts"

    for event <- folded do
      assert Code.ensure_loaded?(event) and function_exported?(event, :__version__, 0),
             "#{inspect(event)} is not a declared event"
    end
  end

  test "a command no part takes is refused loudly, never folded into another's" do
    assert_raise ArgumentError, ~r/no part of the household aggregate/, fn ->
      Household.execute(%Household{id: "h1"}, struct(Commands.CreateAccount, actor: nil, at: nil))
    end
  end
end
