defmodule Oneiroi.Sunna.QueueTaskPartsTest do
  @moduledoc """
  A task's aggregate split by concern (sunna#136): one stream, and every
  command its router dispatches and every event it folds belongs to
  exactly one place, the opening or one of its parts.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.TaskRouter
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Events.Restream
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask

  defp owned(fun), do: Enum.flat_map(QueueTask.parts(), &Kernel.apply(&1, fun, []))

  test "each command the router dispatches is decided in exactly one place" do
    handled = [C.OpenTask | owned(:handles)]

    assert Enum.sort(handled) == Enum.sort(Enum.uniq(handled)),
           "a command is handled by two parts"

    assert MapSet.new(handled) == MapSet.new(TaskRouter.__registered_commands__())
  end

  test "each event is folded in exactly one place" do
    folded = [E.TaskOpened, Restream.Copied | owned(:folds)]
    assert Enum.sort(folded) == Enum.sort(Enum.uniq(folded)), "an event is folded by two parts"

    for event <- folded do
      assert Code.ensure_loaded?(event) and function_exported?(event, :__version__, 0),
             "#{inspect(event)} is not a declared event"
    end
  end

  test "a command no part takes is refused loudly, never folded into another's" do
    assert_raise ArgumentError, ~r/no part of the task aggregate/, fn ->
      QueueTask.execute(%QueueTask{}, struct(C.OpenProject, actor: nil, at: nil))
    end
  end
end
