defmodule Oneiroi.Janus.CorrectionTest do
  @moduledoc """
  A correction in the room (janus#121; Lily's dry run, the feedback
  thread's #2, ruled built): a judge corrects their own earlier post,
  draft or judgment in place, naming the wrong claim, the evidence that
  changed it and the revised consequence. It is a post of its own that
  spends no turn; the original stays as written, marked corrected and
  linked forward; a locked judgment stays as judged, the correction
  recorded beside it. Each refusal names its check. The archive carries
  it, and a correction of an argued judgment reaches her beside it.
  """
  # Sync: the succession fixture's stage cache needs the shared sandbox.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  # Every judgment argued, so each reaches her as an interpretation.
  @judged [
    judgment: %{
      category: "DEVELOPMENT",
      argument: "She grew.",
      evidence: "journal",
      uncertainty: "low"
    }
  ]

  @fix %{
    claim: "I read answer B as hers, and it was answer A.",
    evidence: "Re-reading question 1: A names the herons, B does not.",
    consequence: "My lean toward that model is withdrawn."
  }

  setup do
    {:ok, Succession.at(:deliberating, @judged)}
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

  defp wake_notes(who) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.Steps.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  defp witness(ctx), do: "witness:#{ctx.witness.id}"

  defp post(ctx, n), do: Enum.find(Janus.room(ctx.id, witness(ctx)).posts, &(&1.number == n))

  test "a correction records, links forward and marks the original, which keeps its words; it spends no turn and wakes the others",
       ctx do
    id = ctx.id
    :ok = Janus.room_act(id, "say", "B carries her voice.", ctx.andrew)
    turn = Janus.succession(id).room_turn
    before = wake_notes(ctx.scarlett.id)

    assert {:ok, 2} = Janus.correct(id, Map.put(@fix, :post, 1), ctx.andrew)

    # The original is never edited: its words stay, marked corrected by #2.
    assert %{act: "say", text: "B carries her voice.", corrected_by: [2]} = post(ctx, 1)

    assert %{
             act: "correction",
             party: party,
             post: 1,
             draft: nil,
             run: nil,
             claim: "I read answer B as hers, and it was answer A.",
             consequence: "My lean toward that model is withdrawn.",
             corrected_by: []
           } = post(ctx, 2)

    assert party == witness(ctx)

    # No turn spent: the turn live before is live still.
    assert Janus.succession(id).room_turn == turn

    # The resident judge still in the room is woken, told it is a correction.
    assert [note] = wake_notes(ctx.scarlett.id) -- before
    assert note =~ "A correction in the panel's room on Lily's succession"
    assert note =~ "corrected their post #1 (post #2)"
    assert note =~ "My lean toward that model is withdrawn."

    # The room's read shows it inline, and the original's mark.
    read = tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"})
    assert read =~ "#1 round 1 · #{witness(ctx)} · say: B carries her voice. [corrected by #2]"
    assert read =~ "#2 round 1 · #{witness(ctx)} · correction of post #1"
    assert read =~ "Wrong claim: I read answer B as hers, and it was answer A."
    assert read =~ "Evidence: Re-reading question 1"

    # Through the tool, a resident judge corrects her own word.
    assert tool(ctx.scarlett, "succession_room", %{operation: "say", resident: "Lily", text: "A."}) =~
             "Done"

    assert tool(
             ctx.scarlett,
             "succession_room",
             Map.merge(@fix, %{operation: "correct", resident: "Lily", post: 3})
           ) =~ "Your correction is post #4 in the room"

    assert %{corrected_by: [4]} = post(ctx, 3)
  end

  test "a correction into a stopped room starts its round, like a draft; the turn it issues names it, one wake",
       ctx do
    id = ctx.id
    :ok = Janus.room_act(id, "say", "B carries her voice.", ctx.andrew)
    :ok = Janus.room_act(id, "skip", nil, ctx.scarlett.actor)
    :ok = Janus.room_act(id, "skip", nil, ctx.scarlett.actor)
    assert %{room_turn: nil, round: round} = Janus.succession(id)
    before = wake_notes(ctx.scarlett.id)

    assert {:ok, _n} = Janus.correct(id, Map.put(@fix, :post, 1), ctx.andrew)

    party = "resident:#{ctx.scarlett.id}"
    assert %{room_turn_party: ^party, round: next} = Janus.succession(id)
    assert next == round + 1

    assert [note] = wake_notes(ctx.scarlett.id) -- before
    assert note =~ "Your turn in the panel's room"
    assert note =~ "A correction started this round"
    assert note =~ "corrected their post #1"
  end

  test "a correction of a draft's basis marks the draft and leaves its endorsements", ctx do
    id = ctx.id
    me = witness(ctx)
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.andrew)

    assert {:ok, n} = Janus.correct(id, Map.put(@fix, :draft, 1), ctx.andrew)

    assert [%{draft: 1, basis: "Her voice carries.", endorsed: [^me], corrected_by: [^n]}] =
             Janus.room(id, me).drafts

    assert %{act: "correction", draft: 1, post: nil} = post(ctx, n)
  end

  test "each refusal names its check", ctx do
    id = ctx.id
    :ok = Janus.room_act(id, "say", "Mine.", ctx.andrew)
    :ok = Janus.room_act(id, "say", "Hers.", ctx.scarlett.actor)
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.scarlett.actor)

    # Not in the room: she is never in it.
    assert {:error, %{kind: :janus_not_in_the_room}} =
             Janus.correct(id, Map.put(@fix, :post, 1), ctx.lily.actor)

    # Nothing named to correct.
    assert {:error, %{kind: :janus_correction_invalid, details: details}} =
             Janus.correct(id, @fix, ctx.andrew)

    assert details[:named] =~ "a correction names what it corrects"

    # A missing field, each named.
    for {drop, words} <- [
          {[:claim], "no claim"},
          {[:evidence], "no evidence"},
          {[:consequence], "no consequence"},
          {[:claim, :evidence, :consequence], "no claim, no evidence and no consequence"}
        ] do
      attrs = @fix |> Map.drop(drop) |> Map.put(:post, 1)

      assert {:error, %{kind: :janus_correction_invalid, details: details}} =
               Janus.correct(id, attrs, ctx.andrew)

      assert details[:missing] == drop
      assert details[:named] =~ "and this one has #{words}"
    end

    # No such post.
    assert {:error, %{kind: :janus_no_such_post, details: details}} =
             Janus.correct(id, Map.put(@fix, :post, 99), ctx.andrew)

    assert details[:named] == "the room has no post #99; it has posts #1 to #2"

    # Not your post, nor your draft.
    assert {:error, %{kind: :janus_not_your_post, details: details}} =
             Janus.correct(id, Map.put(@fix, :post, 2), ctx.andrew)

    assert details[:named] =~ "post #2 is another judge's"

    assert {:error, %{kind: :janus_not_your_post}} =
             Janus.correct(id, Map.put(@fix, :draft, 1), ctx.andrew)

    assert {:error, %{kind: :janus_no_such_draft}} =
             Janus.correct(id, Map.put(@fix, :draft, 7), ctx.andrew)

    # A judgment by a letter that is none of theirs.
    assert {:error, %{kind: :janus_no_such_answer}} =
             Janus.correct(id, Map.merge(@fix, %{question: 1, answer: "ZZ"}), ctx.andrew)

    # Through the tool, the refusal leads with what fired.
    assert tool(
             ctx.scarlett,
             "succession_room",
             Map.merge(@fix, %{operation: "correct", resident: "Lily", post: 1})
           ) =~ "Post #1 is another judge's"

    # Nothing was recorded by any of them.
    assert length(Janus.room(id, witness(ctx)).posts) == 2
  end

  test "a correction of a judgment leaves the judgment as judged, records the correction beside it, reaches her with it, and the archive carries it",
       ctx do
    id = ctx.id
    me = witness(ctx)
    [unit | _] = Janus.judging(id, me).units
    [answer | _] = unit.answers

    mine = fn ->
      Enum.find(Janus.room(id, me).judgments, &(&1.party == me and &1.run == answer.run))
    end

    judged = mine.()

    assert {:ok, n} =
             Janus.correct(
               id,
               Map.merge(@fix, %{question: unit.question, answer: answer.alias}),
               ctx.andrew
             )

    # The judgment is locked (janus#15) and unchanged; the correction
    # beside it.
    after_ = mine.()

    for field <- [:category, :argument, :evidence, :uncertainty, :favorite],
        do: assert(Map.get(after_, field) == Map.get(judged, field))

    assert after_.corrected_by == [n]

    assert %{act: "correction", run: run, question: q, letter: letter, post: nil} = post(ctx, n)
    assert {run, q, letter} == {answer.run, unit.question, answer.alias}

    assert tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             "correction of their judgment of run #{run} (question #{q}, their answer #{letter})"

    # Its argument reached her, so its correction does, beside it (#18).
    ctx = Succession.advance(ctx, :deciding)
    evidence = Janus.evidence(id)

    served =
      for c <- evidence.candidates,
          a <- c.development,
          a.by == me,
          Map.has_key?(a, :corrections),
          do: a

    assert [%{argument: "She grew.", corrections: [%{claim: claim, consequence: _}]}] = served
    assert claim == @fix.claim

    # The draft adopted was not corrected: the recommendation is as before.
    refute Map.has_key?(evidence.recommendation, :corrections)

    # The archive carries the correction and the marks.
    :ok = Janus.stop(id, "Not now.", ctx.lily.actor)
    archive = Janus.archive(id, me)
    assert Enum.any?(archive.room, &match?(%{act: "correction", number: ^n, run: ^run}, &1))

    assert %{category: "DEVELOPMENT", argument: "She grew.", corrected_by: [^n]} =
             Enum.find(archive.judgments, &(&1.judge == me and &1.run == run))
  end
end
