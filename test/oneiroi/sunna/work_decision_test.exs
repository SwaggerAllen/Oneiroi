defmodule Oneiroi.Sunna.WorkDecisionTest do
  @moduledoc "The work line's check decided from what it read, and its rests in the line's exact words: pure, no database."
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.WorkDecision
  alias Oneiroi.Sunna.WorkRest

  @card %{act: "3.1", task: 3, household: "h"}

  # A line free to start its first ready activity.
  @free %{
    left_behind?: false,
    running?: false,
    stopped?: false,
    care?: false,
    house_running?: true,
    card: @card,
    spent: [],
    line: nil,
    runs_today: 0,
    cap: 4
  }

  defp decide(changes), do: WorkDecision.decide(Map.merge(@free, Map.new(changes)))

  test "a free line starts its first ready activity, with or without a cap on its money" do
    assert decide([]) == {:start, @card}
    assert decide(line: %{left: 1, spent: 9, cap: 10, period: :day}) == {:start, @card}
  end

  test "each fact holds the line in order: left behind, running, stopped, care, paused" do
    all = [left_behind?: true, running?: true, stopped?: true, care?: true, house_running?: false]

    expected = [:end_stalled, :running, :stopped, {:rest, :care}, {:rest, :paused}]

    # Each fact, with every later one also true, wins over them.
    for {{key, _}, i} <- Enum.with_index(all) do
      assert decide(Enum.drop(all, i)) == Enum.at(expected, i), "#{key} did not decide first"
    end
  end

  # sunna#174: the quiet hold after a run left behind, a run going on and
  # a stopped line, beside care, before the paused queue.
  test "the quiet hold sits after left behind, running and stopped, and before the paused queue" do
    assert decide(left_behind?: true, quiet: "13:30") == :end_stalled
    assert decide(running?: true, quiet: "13:30") == :running
    assert decide(stopped?: true, quiet: "13:30") == :stopped
    assert decide(quiet: "13:30", house_running?: false) == {:rest, {:quiet, "13:30", false}}
    assert decide(quiet: "13:30", spent: [%{act: "2.1"}]) == {:rest, {:quiet, "13:30", false}}
    assert decide(quiet: "13:30", runs_today: 9) == {:rest, {:quiet, "13:30", false}}
    assert decide(quiet: nil) == {:start, @card}
  end

  test "quiet and care together name both holds, neither lifting the other" do
    assert decide(quiet: "13:30", care?: true) == {:rest, {:quiet, "13:30", true}}
    assert decide(quiet: nil, care?: true) == {:rest, :care}

    assert WorkRest.text({:quiet, "13:30", false}) == "waiting: quiet hours, until 13:30"

    assert WorkRest.text({:quiet, "13:30", true}) ==
             "waiting: quiet hours, until 13:30; and her free time"
  end

  test "activities out of runs are blocked before anything else of the queue's is read" do
    spent = [%{act: "2.1"}]
    assert decide(spent: spent, card: nil, runs_today: 9) == {:block_spent, spent}
  end

  test "nothing ready, the money spent and today's runs spent each rest the line, in that order" do
    line = %{left: 0, spent: 10_000_000_000, cap: 10_000_000_000, period: :day}

    assert decide(card: nil, line: line, runs_today: 4) == {:rest, :nothing_ready}
    assert decide(line: line, runs_today: 4) == {:rest, {:line_spent, line}}
    assert decide(runs_today: 4) == {:rest, {:runs_spent, 4}}
    assert decide(runs_today: 3) == {:start, @card}
  end

  test "nothing to run with a step held back names it, after the spent rests and before nothing ready (sunna#94)" do
    held = {{:closed, "7.1"}, 2}

    assert decide(card: nil, held: held) == {:rest, {:held_back, {:closed, "7.1"}, 2}}
    assert decide(card: nil, held: nil) == {:rest, :nothing_ready}
    assert decide(spent: [@card], card: nil, held: held) == {:block_spent, [@card]}
    assert decide(house_running?: false, card: nil, held: held) == {:rest, :paused}
  end

  test "a held-back rest's words: each hold as sunna#94 words it, the rest counted after the first" do
    assert WorkRest.text({:held_back, {:slot, "waiting for a docs slot (4 of 4)", "66.5"}, 0}) ==
             "running, holding: waiting for a docs slot (4 of 4): 66.5"

    assert WorkRest.text({:held_back, {:closed, "163.5"}, 2}) ==
             "running, holding: 163.5 is ready but its backlog entry is closed, and 2 more"

    assert WorkRest.text({:held_back, {:task_waits, "55.12", 66}, 0}) ==
             "running, holding: 55.12 waits on task #66"

    assert WorkRest.text({:held_back, {:live_run, "163.5"}, 1}) ==
             "running, holding: 163.5's task has a run going, and 1 more"
  end

  test "each rest renders to the words the line has always recorded" do
    line = %{left: -5, spent: 12_340_000_000, cap: 10_000_000_000, period: "week"}

    assert WorkRest.text(:care) ==
             "waiting: a free-time pass is underway, and care comes first; work resumes when it closes"

    assert WorkRest.text(:paused) == "paused: the house queue is paused"

    assert WorkRest.text(:nothing_ready) ==
             "running, holding: nothing of yours is ready in what is open"

    assert WorkRest.text(:stopped) ==
             "stopped: the last run was stopped; the line waits to be resumed"

    assert WorkRest.text({:line_spent, line}) ==
             "holding: the work line is spent, $12.34 of $10.00 this week; resuming when the period turns or the witness raises it"

    assert WorkRest.text({:runs_spent, 4}) == "holding: today's 4 runs are spent"
  end

  test "a stop's rest reads as one under its earlier words too, and nothing else does" do
    assert WorkRest.stopped?(WorkRest.text(:stopped))
    assert WorkRest.stopped?("stopped: the last run was stopped")
    refute WorkRest.stopped?(WorkRest.text(:paused))
    refute WorkRest.stopped?(nil)
  end

  # sunna#265: her household's M full claims nothing, after the pause.
  test "a full household rests the check, after a paused house queue" do
    assert decide(household_full: 3) == {:rest, {:household_full, 3}}
    assert decide(household_full: 3, house_running?: false) == {:rest, :paused}
    assert decide(household_full: nil) == {:start, @card}

    assert WorkRest.text({:household_full, 3}) ==
             "holding: the household's 3 runs at once are all live; claiming when one ends"
  end
end
