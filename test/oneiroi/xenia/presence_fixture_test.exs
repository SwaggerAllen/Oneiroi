defmodule Oneiroi.Xenia.PresenceFixtureTest do
  @moduledoc """
  Frozen presence events from before the influencer plugin decode
  through the store (xenia#26, #27): a night pass's draw names no task,
  and a failure that never said whether it reached Substack reads as
  posted: unknown, which his check settles before any retry.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Xenia.Events

  @fixture Path.expand("../../fixtures/sima_qian/presence/events.jsonl", __DIR__)

  test "version 1 passes and failures read as the night chain's and as of unknown reach" do
    events =
      for line <- File.stream!(@fixture) do
        row = Jason.decode!(line)

        event =
          JsonSerializer.deserialize(Jason.encode!(row["data"]), type: "Elixir." <> row["type"])

        assert event.__struct__.__version__() > row["version"]
        Upcaster.upcast(event, %{})
      end

    assert [
             %Events.PassDrawn{number: 1, day: "2026-11-15", task: nil, household: nil},
             %Events.InteractionFailed{number: 1, posted: "unknown"}
           ] = events
  end
end
