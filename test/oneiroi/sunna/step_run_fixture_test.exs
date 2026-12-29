defmodule Oneiroi.Sunna.StepRunFixtureTest do
  @moduledoc "Frozen plugin step-run events (sunna/work#10) decode through the store and replay as the run they were."
  use ExUnit.Case, async: true
  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Work.Line

  @fixture Path.expand("../../fixtures/sima_qian/work/step_runs.jsonl", __DIR__)

  test "work#10: a run of two turns, closed and pinned, replays whole" do
    events =
      for line <- File.stream!(@fixture) do
        row = Jason.decode!(line)
        data = Jason.encode!(row["data"])
        event = JsonSerializer.deserialize(data, type: "Elixir." <> row["type"])
        assert event.__struct__.__version__() >= row["version"]
        Upcaster.upcast(event, %{})
      end

    work =
      for %Events.StepRunChanged{} = e <- events, reduce: %Line{} do
        work -> Line.apply(work, e)
      end

    [run] = Map.values(work.step_runs)
    assert run.state == "completed"
    assert run.session_key == "work-session-1"
    assert %{1 => %{cause: "rounds_spent"}, 2 => %{cause: "other"}} = run.turns
    assert run.pin == "def5678aaa"
    assert run.files == ["work/influencer.pass/task-12/read-p-123.md"]
    assert run.opened == %{"day" => "2026-12-10", "pass" => "morning"}
    assert run.rendered == %{"hash" => "h1", "pins" => %{"task_state" => "abc1234def"}}
    assert work.step_latest[{run.household, run.act}] == run.run_id
  end
end
