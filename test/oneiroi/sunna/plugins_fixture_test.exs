defmodule Oneiroi.Sunna.PluginsFixtureTest do
  @moduledoc """
  Frozen activity-plugin events decode and fold (sunna/queue#26, #27,
  #34, #36): a `TaskOpened` of version 5, from before plugins, and one
  of version 6 with plugins, timing, settings and what opened it; the
  household's enable and disable.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Task
  alias Oneiroi.Sunna.Rules.Plugins

  @fixture Path.expand("../../fixtures/sima_qian/queue/plugins.jsonl", __DIR__)

  defp events do
    for line <- File.stream!(@fixture) do
      row = Jason.decode!(line)

      event =
        JsonSerializer.deserialize(Jason.encode!(row["data"]), type: "Elixir." <> row["type"])

      assert event.__struct__.__version__() >= row["version"]
      Upcaster.upcast(event, %{})
    end
  end

  test "a task opened before plugins and one after fold to the same dispatch, with timing and opener" do
    [before, later | _] = events()
    assert %E.TaskOpened{timing: nil, settings: nil, opened_by: nil} = before

    s = Task.apply(%Task{}, before)
    assert Plugins.key(s.acts["1.1"]) == "queue.draft"
    assert s.acts["1.1"].plugin == nil
    assert Queue.backlog_place?(s.tasks[1])
    assert Queue.task_timing(s.tasks[1]) == nil

    s = Task.apply(%Task{}, later)
    assert s.acts["2.1"].plugin == "queue.draft@1"
    assert Plugins.key(s.acts["2.2"]) == "queue.review"
    assert s.acts["2.1"].settings == %{"tone" => "warm"}
    assert s.acts["2.2"].settings == nil
    refute Queue.backlog_place?(s.tasks[2])

    assert Queue.task_timing(s.tasks[2]) == %{
             scheduled_for: "2026-12-29T07:00:00Z",
             time_zone: "Europe/London",
             closes_at: "2026-12-29T23:00:00Z"
           }
  end

  test "the household's enable and disable fold into its enabled plugins" do
    [_, _, enabled, disabled] = events()
    assert %E.ActivityPluginEnabled{key: "influencer", version: 1} = enabled
    s = Oneiroi.Sunna.Queue.Household.apply(%Oneiroi.Sunna.Queue.Household{}, enabled)
    assert s.plugins == %{"influencer" => 1}
    assert Oneiroi.Sunna.Queue.Household.enabled?(s, "influencer")
    s = Oneiroi.Sunna.Queue.Household.apply(s, disabled)
    refute Oneiroi.Sunna.Queue.Household.enabled?(s, "influencer")
    assert Oneiroi.Sunna.Queue.Household.enabled?(s, "queue")
  end
end
