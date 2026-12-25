defmodule Oneiroi.Brain.ToolFamilyGateTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Tools.ToolFamilyGate

  test "pairs all twelve prompts over ten repetitions, alternating the first surface" do
    plan = ToolFamilyGate.plan()
    assert length(plan) == 120
    assert Enum.uniq_by(plan, & &1["case"]) |> length() == 12

    for entry <- plan do
      expected = if rem(entry["repetition"], 2) == 1, do: ~w(flat family), else: ~w(family flat)
      assert entry["order"] == expected
    end
  end

  test "scores only model-originated malformed calls and does not round the margin" do
    flat = artifact("flat", 0)
    within_margin = artifact("family", 2)
    over_margin = artifact("family", 3)

    assert {:ok, %{passed: true, family: counts}} = ToolFamilyGate.compare(flat, within_margin, 2)
    assert counts.invalid == 2
    assert counts.calls == 120
    assert counts.recovery_rate == 1
    assert counts.mean_tool_text_tokens == 12
    assert {:ok, %{passed: false}} = ToolFamilyGate.compare(flat, over_margin, 2)
  end

  test "validates report metadata, exact case coverage, and separate completion and scripted evidence" do
    good = artifact("flat", 0)
    bad = artifact("family", 0)
    [first | rest] = bad["results"]
    missing = %{bad | "results" => rest}
    duplicated = %{bad | "results" => [hd(rest) | rest]}
    unscored = %{bad | "results" => [4 | rest]}
    completion_failure = put_in(first, ["assertions", "seeded_sentence"], false)

    assert {:error, _} = ToolFamilyGate.score(missing)
    assert {:error, _} = ToolFamilyGate.score(duplicated)
    assert {:error, _} = ToolFamilyGate.score(unscored)

    assert {:error, _} =
             ToolFamilyGate.compare(
               good,
               put_in(bad, ["registration", "model_revision"], "wrong"),
               2
             )

    assert {:ok, %{passed: false, family: %{assertions_passed: true, completed: 119}}} =
             ToolFamilyGate.compare(good, %{bad | "results" => [completion_failure | rest]}, 2)
  end

  defp artifact(surface, malformed) do
    registration = %{
      "model" => "fixture/model",
      "model_revision" => "1",
      "provider" => "fixture",
      "fixture_revision" => "1",
      "recorded_as" => "fixture-#{surface}",
      "settings" => %{"allowance" => 4},
      "seeded_state" => %{"task" => 12}
    }

    assert {:ok, report} =
             ToolFamilyGate.record(surface, registration, fn entry, surface ->
               %{
                 "output" => "fixture",
                 "trace" => [%{"event" => "fixture evidence"}],
                 "requests" => [%{"tool_text_tokens" => 12}],
                 "assertions" => Map.new(entry["assertions"][surface], &{&1, true}),
                 "calls" => [
                   %{
                     "origin" => "model",
                     "invalid" => entry["case"] == "journal" and entry["repetition"] <= malformed,
                     "recovery_requested" => false,
                     "recovered" => false
                   },
                   %{
                     "origin" => "probe",
                     "invalid" => true,
                     "recovery_requested" => true,
                     "recovered" => true
                   }
                 ]
               }
             end)

    report
  end
end
