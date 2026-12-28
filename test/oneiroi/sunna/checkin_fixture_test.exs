defmodule Oneiroi.Sunna.CheckinFixtureTest do
  @moduledoc "Frozen check-in events decode through the store, including pre-cutover evidence."
  use ExUnit.Case, async: true
  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Work.Line

  @fixture Path.expand("../../fixtures/sima_qian/queue/checkins.jsonl", __DIR__)
  @schedules Path.expand("../../fixtures/sima_qian/queue/schedules.jsonl", __DIR__)

  defp decode(path) do
    for line <- File.stream!(path) do
      row = Jason.decode!(line)

      event =
        JsonSerializer.deserialize(Jason.encode!(row["data"]), type: "Elixir." <> row["type"])

      assert event.__struct__.__version__() >= row["version"]
      Upcaster.upcast(event, %{})
    end
  end

  test "sunna/checkins#9: a check-in set before it named a template reads with none, its conversion carries it, and an old task number is placed" do
    assert [
             %Events.CheckinSet{
               template: nil,
               project: nil,
               roles: nil,
               holds: nil,
               parts: ["dates"]
             },
             %Events.CheckinsConverted{schedules: [%{key: "morning", holds: ["quiet_hours"]}]},
             %Oneiroi.Gaia.Events.HouseCheckinSet{key: "evening", template: nil, roles: nil},
             %Oneiroi.Gaia.Events.HouseCheckinsConverted{
               schedules: [%{template: "house-checkin"}]
             },
             %Oneiroi.Sunna.Events.Queue.TaskNumbered{placed: nil, slug: "morning"} | _
           ] = decode(@schedules)
  end

  test "queue#36: a schedule set before it gave its steps settings reads as giving none" do
    assert [
             %Events.CheckinSet{template: "community-day", holds: [], settings: nil},
             %Oneiroi.Gaia.Events.HouseCheckinSet{template: "house-checkin", settings: nil}
           ] = @schedules |> decode() |> Enum.drop(5)
  end

  test "old events have no snapshot and replay of the work stream retains the sole turn" do
    events =
      for line <- File.stream!(@fixture) do
        row = Jason.decode!(line)
        data = Jason.encode!(row["data"])
        event = JsonSerializer.deserialize(data, type: "Elixir." <> row["type"])
        assert event.__struct__.__version__() >= row["version"]
        Upcaster.upcast(event, %{})
      end

    assert [
             _,
             _,
             %Events.CheckinFired{snapshot: nil},
             %Events.CheckinFired{snapshot: s},
             %Events.CheckinMissed{snapshot: nil} | _
           ] = events

    assert Jason.decode!(s)["label"] == "Morning"

    runs =
      for %Events.CheckinRunChanged{} = e <- events, reduce: %Line{} do
        work -> Line.apply(work, e)
      end

    assert [%{turn: "turn-1", state: "completed"} = run] = Map.values(runs.checkin_runs)
    # A version 1 line reads with no data; version 2's opening is kept
    # on the run (sunna/checkins#8).
    assert [%{data: nil} | _] = for(%Events.CheckinRunChanged{} = e <- events, do: e)
    assert run.data == %{"day" => "2026-12-10"}
    assert runs.day_runs == 0 and runs.runs == %{}
  end
end
