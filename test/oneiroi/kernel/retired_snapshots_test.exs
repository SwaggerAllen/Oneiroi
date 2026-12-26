defmodule Oneiroi.RetiredSnapshotsTest do
  @moduledoc """
  Snapshots the log holds under a module name a rename retired read back
  instead of raising (the 2026-12-25 release: sunna's queue snapshots
  named `Oneiroi.Sunna.QueueRelease` and `QueueTask` failed every tick).
  """
  use ExUnit.Case, async: true

  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Event.Types
  alias Oneiroi.Sunna.Queue.Release

  test "the release process manager's old name reads as its state" do
    state = %Release{}
    data = JsonSerializer.serialize(state)

    assert %Release{} =
             JsonSerializer.deserialize(data, type: "Elixir.Oneiroi.Sunna.QueueRelease")
  end

  test "a task's and a household's old snapshots read as outdated" do
    data = Jason.encode!(%{"tasks" => [], "acts" => []})

    for type <- ["Elixir.Oneiroi.Sunna.QueueTask", "Elixir.Oneiroi.Sunna.Queue"] do
      assert %Types.Outdated{} = JsonSerializer.deserialize(data, type: type)
    end
  end

  test "every retired name decodes to a struct, and none is written" do
    for {type, module} <- Types.retired_snapshots() do
      assert %{__struct__: ^module} = Types.to_struct(type)
      refute Map.has_key?(Types.table(), type)
      assert Types.type(module) != type
    end
  end
end
