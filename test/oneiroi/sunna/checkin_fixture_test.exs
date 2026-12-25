defmodule Oneiroi.Sunna.CheckinFixtureTest do
  @moduledoc "Frozen check-in events decode through the store, including pre-cutover evidence."
  use ExUnit.Case, async: true
  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Work.Line

  @fixture Path.expand("../../fixtures/sima_qian/queue/checkins.jsonl", __DIR__)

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

    assert [%{turn: "turn-1", state: "completed"}] = Map.values(runs.checkin_runs)
    assert runs.day_runs == 0 and runs.runs == %{}
  end
end
