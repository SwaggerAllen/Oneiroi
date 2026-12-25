defmodule Oneiroi.Sunna.CoderAliasTest do
  @moduledoc """
  The coder's old spelling (sunna#217): every stored queue event reads
  `claude-code:<id>` as `coder:<id>`, nested values included, and nothing
  else changes.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Oneiroi.Sunna.Events.CoderAlias
  alias Oneiroi.Sunna.Events.Queue, as: E

  @id "7b0b3c1e-8d0a-4c55-9a43-0f6d1d2d6a10"

  test "an assignment to the old spelling replays as one to her coder" do
    event = %E.ActivityAssigned{
      actor: nil,
      at: nil,
      id: "h",
      task: 1,
      act: "1.5",
      assignee: "claude-code:" <> @id
    }

    assert %E.ActivityAssigned{assignee: "coder:" <> @id} = Upcaster.upcast(event, %{})
  end

  test "nested layers and roles are rewritten; other strings are not" do
    layers = [
      [%{name: "Build", assignee: "claude-code:" <> @id, note: "claude-code: by hand"}],
      [%{"assignee" => "resident:" <> @id}]
    ]

    event = %E.TemplateDefined{
      actor: nil,
      at: nil,
      id: "h",
      name: "t",
      title: "T",
      layers: layers
    }

    %E.TemplateDefined{layers: [[build], [review]]} = Upcaster.upcast(event, %{})

    assert build.assignee == "coder:" <> @id
    assert build.note == "claude-code: by hand"
    assert review["assignee"] == "resident:" <> @id
  end

  test "every queue event has the upcaster" do
    for module <- CoderAlias.events() do
      assert Upcaster.impl_for(struct(module)) != Upcaster.Any, inspect(module)
    end
  end
end
