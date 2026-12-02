defmodule Oneiroi.AgathosDaimon.ResidentPartsTest do
  @moduledoc """
  The resident aggregate's split by concern (agathos-daimon#65): one
  stream, and every command its router dispatches and every event it
  folds belongs to exactly one place, the aggregate's own birth and gate
  or one of its parts.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident
  alias Oneiroi.AgathosDaimon.Router

  # What the aggregate keeps for itself: the stream's birth.
  @own_commands [
    Commands.CreateResident,
    Commands.ImportResident,
    Commands.MarkFork,
    Commands.RecordSuccession
  ]
  @own_events [
    Events.ResidentCreated,
    Events.FixtureDeclared,
    Events.FormationBegun,
    Events.ForkMarked,
    Events.SuccessionRecorded,
    Events.Imported
  ]

  defp owned(fun), do: Enum.flat_map(Resident.parts(), &Kernel.apply(&1, fun, []))

  test "each command the router dispatches is decided in exactly one place" do
    handled = @own_commands ++ owned(:handles)

    assert Enum.sort(handled) == Enum.sort(Enum.uniq(handled)),
           "a command is handled by two parts"

    assert MapSet.new(handled) ==
             MapSet.new(Router.__registered_commands__())
  end

  test "each event is folded in exactly one place, and every one the parts decide is folded" do
    folded = @own_events ++ owned(:folds)
    assert Enum.sort(folded) == Enum.sort(Enum.uniq(folded)), "an event is folded by two parts"

    for event <- folded do
      assert Code.ensure_loaded?(event) and function_exported?(event, :__version__, 0),
             "#{inspect(event)} is not a declared event"
    end
  end

  test "a command no part takes is refused loudly, never folded into another's" do
    state = %Resident{state: :active, id: "r1"}

    assert_raise ArgumentError, ~r/no part of the resident aggregate/, fn ->
      Resident.execute(state, struct(Commands.MakeAsk, actor: nil, at: nil))
    end
  end
end
