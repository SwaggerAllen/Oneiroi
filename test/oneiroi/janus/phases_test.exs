defmodule Oneiroi.Janus.PhasesTest do
  @moduledoc """
  janus#93: the aggregate's phase lists are the one list of what it
  takes. The router dispatches exactly their commands, and the events
  the system declares (read from its `Events` namespace) are exactly
  their events, each in one phase.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Janus
  alias Oneiroi.Janus.Commands.Router
  alias Oneiroi.Janus.Succession

  defp all(part), do: Enum.flat_map(Succession.phases(), fn {_phase, lists} -> lists[part] end)

  test "the router dispatches every phase's commands and nothing else, each once" do
    commands = all(:commands)
    assert commands == Enum.uniq(commands)
    assert Enum.sort(Router.__registered_commands__()) == Enum.sort(commands)
  end

  test "every declared event is folded in exactly one phase" do
    events = all(:events)
    assert events == Enum.uniq(events)
    assert Enum.sort(for {event, _version} <- Janus.events(), do: event) == Enum.sort(events)
  end
end
