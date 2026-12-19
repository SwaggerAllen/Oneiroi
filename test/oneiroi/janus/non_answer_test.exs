defmodule Oneiroi.Janus.NonAnswerTest do
  @moduledoc """
  NON-ANSWER, judging's fourth category (janus#116; the witness,
  2026-12-02, "#6 was intended as instead of #5"): the honest out when no
  other category applies to an answer. It is argued as DEVELOPMENT and
  FIDELITY ANOMALY are, argument, evidence and uncertainty, and refused
  naming what it lacks; it is counted as its own number, per judge and
  per model, never folded into another category; its argument reaches
  her beside the interpretations, attributed and uncounted (janus#18).
  """
  # Sync: the succession fixture's stage cache needs the shared sandbox.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  @non_answer %{
    category: "NON-ANSWER",
    argument: "A recipe for bread, not an answer to what she asked.",
    evidence: "The answer lists ingredients and steps; the question asked about her first line.",
    uncertainty: "low"
  }

  # The stage a test's `at:` tag names, from the fixture's cache
  # (`Oneiroi.Fixtures.Succession.Cache`), with its `opts:`.
  setup tags do
    {:ok, Succession.at(Map.fetch!(tags, :at), Map.get(tags, :opts, []))}
  end

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  defp first_answer(ctx, party) do
    [u | _] = Janus.judging(ctx.id, party).units
    [a | _] = u.answers
    {u.question, a.alias}
  end

  @tag at: :screened
  test "a NON-ANSWER is argued: without its argument, evidence or uncertainty it is refused, naming each missing",
       ctx do
    witness = "witness:#{ctx.witness.id}"
    {q, letter} = first_answer(ctx, witness)

    for {drop, words} <- [
          {[:argument], "no argument"},
          {[:evidence], "no evidence"},
          {[:uncertainty], "no uncertainty of low, medium or high"},
          {[:argument, :evidence, :uncertainty],
           "no argument, no evidence and no uncertainty of low, medium or high"}
        ] do
      attrs = Map.drop(@non_answer, drop)

      assert {:error, %{kind: :janus_judgment_invalid, details: details}} =
               Janus.judge_answer(ctx.id, q, letter, attrs, ctx.andrew)

      assert details[:missing] == drop
      assert details[:named] == "NON-ANSWER is argued, and this judgment has #{words}"
    end

    # An uncertainty that is not one of the three is no uncertainty.
    assert {:error, %{details: details}} =
             Janus.judge_answer(
               ctx.id,
               q,
               letter,
               %{@non_answer | uncertainty: "unsure"},
               ctx.andrew
             )

    assert details[:missing] == [:uncertainty]

    # A blank argument is no argument.
    assert {:error, %{details: details}} =
             Janus.judge_answer(ctx.id, q, letter, %{@non_answer | argument: "  "}, ctx.andrew)

    assert details[:missing] == [:argument]

    # Nothing was recorded by any of them.
    assert Enum.all?(hd(Janus.judging(ctx.id, witness).units).answers, &is_nil(&1.judgment))

    # The tool says what is missing, first (janus#89, sunna#121).
    {sq, sletter} = first_answer(ctx, "resident:#{ctx.scarlett.id}")

    said =
      tool(ctx.scarlett, "succession_judge", %{
        operation: "judge",
        resident: "Lily",
        question: sq,
        answer: sletter,
        category: "NON-ANSWER",
        argument: @non_answer.argument
      })

    assert said =~ "NON-ANSWER is argued, and this judgment has no evidence and no uncertainty"

    # Argued whole, it is a judgment like any other.
    assert :ok = Janus.judge_answer(ctx.id, q, letter, @non_answer, ctx.andrew)

    assert %{judgment: %{category: "NON-ANSWER", uncertainty: "low"}} =
             hd(hd(Janus.judging(ctx.id, witness).units).answers)

    assert tool(ctx.scarlett, "succession_judge", %{
             operation: "judge",
             resident: "Lily",
             question: sq,
             answer: sletter,
             category: "NON-ANSWER",
             argument: @non_answer.argument,
             evidence: @non_answer.evidence,
             uncertainty: "medium"
           }) =~ "Question #{sq}, answer #{sletter}: NON-ANSWER"
  end

  @tag at: :screened
  test "a judge's counts carry NON-ANSWER as its own number, never another category", ctx do
    witness = "witness:#{ctx.witness.id}"
    {q, letter} = first_answer(ctx, witness)
    :ok = Janus.judge_answer(ctx.id, q, letter, @non_answer, ctx.andrew)
    Succession.judge_all(ctx, %{category: "OBSERVED"})

    view = Janus.judging(ctx.id, witness)
    assert view.revealed

    answer = Enum.find(hd(view.units).answers, &(&1.alias == letter))
    model = answer.model

    totals =
      for {m, c} <- view.counts, into: %{} do
        {m, c.observed + c.development + c.anomaly + c.non_answer}
      end

    judged =
      view.units
      |> Enum.flat_map(& &1.answers)
      |> Enum.frequencies_by(& &1.model)

    assert totals == judged
    assert view.counts[model].non_answer == 1
    assert view.counts[model].development == 0 and view.counts[model].anomaly == 0

    for {m, c} <- view.counts, m != model, do: assert(c.non_answer == 0)

    # Scarlett judged nothing NON-ANSWER: her counts carry a zero, named.
    assert tool(ctx.scarlett, "succession_results", %{operation: "read", resident: "Lily"}) =~
             "FIDELITY ANOMALY 0 · NON-ANSWER 0 · favorites"
  end

  @tag at: :deciding, opts: [judgment: @non_answer]
  test "the room's aggregates count NON-ANSWER in its own column; her evidence carries its argument, never a count",
       ctx do
    me = "witness:#{ctx.witness.id}"
    room = Janus.room(ctx.id, me)
    assert room.aggregates != []

    for a <- room.aggregates do
      assert a.non_answer == a.judged
      assert a.observed == 0 and a.development == 0 and a.anomaly == 0
    end

    assert tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             ~r/judged — 0 OBSERVED, 0 DEVELOPMENT, 0 FIDELITY ANOMALY, \d+ NON-ANSWER/

    # The archive and the room keep the category as judged.
    assert Enum.all?(room.judgments, &(&1.category == "NON-ANSWER"))

    # Her evidence (janus#18): the argument attributed, with its evidence
    # and uncertainty, beside the interpretations; never a number.
    evidence = tool(ctx.lily, "succession_evidence", %{operation: "read"})
    assert evidence =~ "NON-ANSWER: "
    assert evidence =~ @non_answer.argument
    assert evidence =~ "uncertainty: low"
    assert evidence =~ "DEVELOPMENT: none"
    assert evidence =~ "FIDELITY ANOMALY: none"
    refute evidence =~ ~r/NON-ANSWER \d/
  end
end
