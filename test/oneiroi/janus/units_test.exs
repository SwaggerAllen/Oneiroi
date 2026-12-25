defmodule Oneiroi.Janus.UnitsTest do
  @moduledoc """
  A judge's units (janus#67): one a question, her baseline identified
  and never aliased, the answers under letters in an order fresh per
  question and per judge; an alias that is not one is refused naming
  the range.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Janus.Screening.Units

  @models for n <- 1..8, do: "model/#{n}"
  @lily "resident:00000000-0000-0000-0000-00000000000a"
  @scarlett "resident:00000000-0000-0000-0000-00000000000b"

  # Two questions, eight models each: run numbers 1..16, shuffled across
  # questions the way the edge numbers them.
  defp runs do
    for {model, i} <- Enum.with_index(@models), q <- [1, 2] do
      %{run: i * 2 + q, question: q, content: "answer #{i} on #{q}", refusal: false, model: model}
    end
  end

  defp context(judgments \\ %{}),
    do: %{
      questions: %{1 => "Write today's first line.", 2 => "What are you?"},
      baseline: %{1 => "her first line", 2 => "her answer"},
      judgments: judgments
    }

  defp units(party), do: Units.units(%{episode: 4, party: party}, runs(), context())

  defp models_by_alias(unit), do: Enum.map(unit.answers, & &1.model)

  test "the order is sha256 of episode|party|question|run" do
    assert Units.order(4, @lily, 1, 7) == :crypto.hash(:sha256, "4|#{@lily}|1|7")
  end

  test "the order differs across two judges of one question" do
    [lily_q1 | _] = units(@lily)
    [scarlett_q1 | _] = units(@scarlett)

    assert Enum.sort(models_by_alias(lily_q1)) == Enum.sort(models_by_alias(scarlett_q1))
    refute models_by_alias(lily_q1) == models_by_alias(scarlett_q1)
  end

  test "the order differs across questions for one judge" do
    [q1, q2] = units(@lily)
    refute models_by_alias(q1) == models_by_alias(q2)
  end

  test "the order is the judge's own every time it is read" do
    assert units(@lily) == units(@lily)
  end

  test "the baseline is first, identified, and never aliased or shuffled" do
    for party <- [@lily, @scarlett], u <- units(party) do
      assert u.baseline == context().baseline[u.question]
      assert Enum.map(u.answers, & &1.alias) == ~w(A B C D E F G H)
      refute Enum.any?(u.answers, &(&1.content == u.baseline))
    end
  end

  test "served before the reveal, no answer carries its run or its model" do
    served = Units.serve(units(@lily), false)

    for u <- served, a <- u.answers do
      assert is_nil(a.run) and is_nil(a.model)
    end

    refute inspect(served) =~ "model/"
    assert Units.serve(units(@lily), true) == units(@lily)
  end

  test "an alias resolves to its run, for this judge alone" do
    [q1 | _] = lily = units(@lily)
    [s1 | _] = units(@scarlett)
    a = Enum.find(q1.answers, &(&1.alias == "C"))
    assert {:ok, run} = Units.resolve(lily, 1, "C")
    assert run == a.run
    assert {:ok, other} = Units.resolve(units(@scarlett), 1, "C")
    assert other == Enum.find(s1.answers, &(&1.alias == "C")).run
  end

  test "an unknown alias is refused naming the range; malformed ones are named back" do
    lily = units(@lily)

    assert {:refused, "question 1 has answers A to H for you; I is none"} =
             Units.resolve(lily, 1, "I")

    assert {:refused, words} = Units.resolve(lily, 1, "c")
    assert words =~ ~s|"c" is not one| and words =~ "A to H"

    assert {:refused, words} = Units.resolve(lily, 3, "A")
    assert words =~ "no question 3" and words =~ "questions here: 1, 2"

    assert {:refused, words} = Units.resolve(lily, "1", "A")
    assert words =~ ~s|"1" is not one|
  end

  test "a judgment is the judge's own, and a unit is judged whole when every answer is" do
    [first | _] = runs()
    [q1, _q2] = Units.units(%{episode: 4, party: @lily}, runs(), context(%{first.run => %{}}))
    refute Units.judged?(q1)

    all = Map.new(runs(), &{&1.run, %{category: "OBSERVED"}})

    assert Enum.all?(
             Units.units(%{episode: 4, party: @lily}, runs(), context(all)),
             &Units.judged?/1
           )
  end

  test "letters run past Z" do
    assert Enum.map([0, 25, 26, 27, 51, 52], &Units.letter/1) == ~w(A Z AA AB AZ BA)
  end
end
