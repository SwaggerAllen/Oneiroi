defmodule Oneiroi.Gaia.TriageCandidateTest do
  @moduledoc """
  gaia#66: whoever moves reports (gaia#20: the operator, the triage
  resident) converts one into a triage candidate: the report's own number
  its source, one disposition with what it names, a note, who and when.
  Each disposition is recorded with what it names and refused without
  it; anyone who may not move reports is refused; a conversion opens no
  task, moves no activity and leaves the report's status where it was;
  and the candidate carries none of the report's words.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events.FeedbackConverted

  @words "The schedule card froze on the herons' hour."

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Process.put(Oneiroi.Gaia.Feedbacks, "feedback-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    assert Gaia.operator?(founder.id)
    op = Actor.new(:witness, founder.id)

    andrew = Fixtures.account!()
    lily = Fixtures.resident!(andrew)
    assert :ok = Gaia.set_triage_resident(lily.slug, "she triages", op)

    reporter = Fixtures.account!()

    {:ok, first} =
      Gaia.file_feedback(%{kind: "bug", body: @words}, Actor.new(:witness, reporter.id))

    {:ok, second} =
      Gaia.file_feedback(
        %{kind: "bug", body: "The card froze again."},
        Actor.new(:witness, reporter.id)
      )

    {:ok,
     op: op,
     andrew: Actor.new(:witness, andrew.id),
     lily: Actor.new(:resident, lily.id),
     first: first,
     second: second}
  end

  test "each disposition is recorded with what it names, by whom and when", ctx do
    assert :ok =
             Gaia.convert_feedback(
               ctx.second,
               %{disposition: "duplicate", duplicate_of: ctx.first, note: "same freeze"},
               ctx.op
             )

    assert %{
             candidate_disposition: "duplicate",
             candidate_duplicate_of: first,
             candidate_delivered_by: nil,
             candidate_task: nil,
             candidate_note: "same freeze",
             candidate_by: "witness:" <> _,
             candidate_at: %DateTime{}
           } = Gaia.feedback_report(ctx.second)

    assert first == ctx.first

    for {attrs, row} <- [
          {%{disposition: "already_delivered", delivered_by: "#187"},
           %{candidate_delivered_by: "#187"}},
          {%{disposition: "already_delivered", delivered_by: " PR #187 "},
           %{candidate_delivered_by: "PR #187"}},
          {%{disposition: "already_delivered", delivered_by: "gaia#20"},
           %{candidate_delivered_by: "gaia#20"}},
          {%{disposition: "needs_investigation"},
           %{candidate_disposition: "needs_investigation"}},
          {%{disposition: "accepted_as_task", task: 23}, %{candidate_task: 23}}
        ] do
      assert :ok = Gaia.convert_feedback(ctx.first, Map.put(attrs, :note, "why"), ctx.lily)
      got = Gaia.feedback_report(ctx.first)
      assert Map.take(got, Map.keys(row)) == row
      assert got.candidate_disposition == attrs.disposition
      assert got.candidate_by == "resident:" <> ctx.lily.id
    end

    # The latest replaces: what the last disposition does not name is gone.
    assert %{candidate_delivered_by: nil, candidate_duplicate_of: nil} =
             Gaia.feedback_report(ctx.first)
  end

  test "each disposition is refused without what it names, and each refusal names its check",
       ctx do
    n = ctx.second

    for {attrs, kind} <- [
          {%{}, :gaia_triage_disposition_required},
          {%{disposition: " "}, :gaia_triage_disposition_required},
          {%{disposition: "wontfix"}, :gaia_triage_disposition_unknown},
          {%{disposition: "duplicate"}, :gaia_triage_duplicate_required},
          {%{disposition: "duplicate", duplicate_of: "one"}, :gaia_triage_duplicate_required},
          {%{disposition: "duplicate", duplicate_of: n}, :gaia_triage_duplicate_unknown},
          {%{disposition: "duplicate", duplicate_of: 9_999}, :gaia_triage_duplicate_unknown},
          {%{disposition: "already_delivered"}, :gaia_triage_delivery_required},
          {%{disposition: "already_delivered", delivered_by: "the last deploy"},
           :gaia_triage_delivery_invalid},
          {%{disposition: "accepted_as_task"}, :gaia_triage_task_required},
          {%{disposition: "accepted_as_task", task: 0}, :gaia_triage_task_required},
          {%{disposition: "needs_investigation", task: 4}, :gaia_triage_name_extra},
          {%{disposition: "duplicate", duplicate_of: ctx.first, delivered_by: "#1"},
           :gaia_triage_name_extra}
        ] do
      assert {:error, %{kind: ^kind}} =
               Gaia.convert_feedback(n, Map.put(attrs, :note, "why"), ctx.op),
             "#{inspect(attrs)} was not refused as #{kind}"
    end

    assert {:error, %{kind: :gaia_triage_note_required}} =
             Gaia.convert_feedback(n, %{disposition: "needs_investigation", note: " "}, ctx.op)

    assert {:error, %{kind: :gaia_no_such_feedback}} =
             Gaia.convert_feedback(
               9_999,
               %{disposition: "needs_investigation", note: "?"},
               ctx.op
             )

    assert %{candidate_disposition: nil} = Gaia.feedback_report(n)
  end

  test "a conversion is refused for anyone who may not move reports", ctx do
    attrs = %{disposition: "needs_investigation", note: "looking"}
    stranger = Fixtures.resident!(Fixtures.account!())

    for actor <- [ctx.andrew, Actor.new(:resident, stranger.id), Actor.new(:job, "x")] do
      assert {:error, %{kind: :gaia_triage_not_yours}} =
               Gaia.convert_feedback(ctx.first, attrs, actor)
    end

    assert %{candidate_disposition: nil} = Gaia.feedback_report(ctx.first)
  end

  test "a conversion opens no task, moves no activity and leaves the report's status; its candidate carries the number and none of the words",
       ctx do
    assert :ok = Gaia.move_feedback(ctx.first, "in_work", "looking", ctx.op)
    head = Notices.head()

    assert :ok =
             Gaia.convert_feedback(
               ctx.first,
               %{disposition: "accepted_as_task", task: 23, note: "taken on"},
               ctx.lily
             )

    # Converting the same again records nothing.
    assert :ok =
             Gaia.convert_feedback(
               ctx.first,
               %{disposition: "accepted_as_task", task: 23, note: "taken on"},
               ctx.lily
             )

    # The only thing the conversion wrote: one candidate on the report's
    # stream. No queue task, no activity, no move.
    ours =
      (head + 1)
      |> Oneiroi.EventStore.stream_all_forward()
      |> Enum.filter(&match?(%{actor: %{id: id}} when id == ctx.lily.id, &1.data))

    assert [%{data: %FeedbackConverted{} = e, stream_uuid: stream}] = ours
    assert stream =~ "feedback-test-"
    assert e.number == ctx.first

    for {_field, value} <- Map.from_struct(e), is_binary(value), do: refute(value =~ "herons")

    assert %{status: "in_work", note: "looking", body: @words} = Gaia.feedback_report(ctx.first)
  end
end
