defmodule Oneiroi.Sunna.QuestionsMigrationTest do
  @moduledoc """
  The migration of question activities into questions (sunna#197): task
  #54's acceptance examples 13 to 16 and 23. Two ways in, both read what
  was recorded and rewrite nothing: a stream holding question activities
  (`QuestionAdded`, their finish, a refusal that returned one, its skip)
  replayed by the aggregate and the projection; and the projected rows a
  deploy finds, moved by the migration's SQL.
  """
  # Sync: events appended by hand are folded by the projection's own
  # process.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Work.QueueGuidance

  @migration "priv/repo/migrations/20261210000100_sunna_queue_question.exs"

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)

    %{
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}"
    }
  end

  defp open(ctx, layers) do
    case Service.open_project(ctx.h, %{slug: "m", name: "M"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "m",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Migrated",
          outcome: "migrated",
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp step(name, type, assignee), do: %{name: name, type: type, assignee: assignee}

  defp q(ctx, n, ref), do: Reads.question(ctx.h, n, ref)
  defp acts(ctx, n), do: ctx.h |> Reads.task(n) |> Map.fetch!(:layers) |> List.flatten()

  # Events appended to the task's stream as the question activity wrote
  # them, before sunna#197.
  defp append(ctx, n, events) do
    data =
      for e <- events,
          do: %EventStore.EventData{
            event_type: Atom.to_string(e.__struct__),
            data: e,
            metadata: %{}
          }

    :ok = Oneiroi.EventStore.append_to_stream("task-#{ctx.h}-#{n}", :any_version, data)
  end

  defp at(ctx, n, event, attrs),
    do:
      struct(
        event,
        Map.merge(%{actor: ctx.andrew, at: DateTime.utc_now(), id: ctx.h, task: n}, attrs)
      )

  defp asked(ctx, n, act, asks, decision, by \\ nil),
    do:
      at(ctx, n, E.QuestionAdded, %{
        actor: by || ctx.lily,
        act: act,
        asks: asks,
        answerer: ctx.a_andrew,
        decision: decision,
        owner: nil,
        name: "Question from #{asks}"
      })

  # A question activity's finish as it was recorded: its done, then its
  # answer back to the asking step.
  defp answered(ctx, n, act, asks, answer, when_ \\ nil) do
    when_ = when_ || DateTime.utc_now()

    [
      at(ctx, n, E.ActivityDone, %{at: when_, act: act, pin: nil, result: nil, note: answer}),
      at(ctx, n, E.QuestionAnswered, %{
        at: when_,
        act: act,
        asks: asks,
        answer: answer,
        question: nil
      })
    ]
  end

  # Task #50's question activities, in a task of its shape: three asking
  # steps and a review that refused before sunna#195, returning an
  # answered question that was then skipped "already answered".
  defp fifty(ctx) do
    n =
      open(ctx, [
        [step("Five", "draft", ctx.a_lily), step("Six", "draft", ctx.a_lily)],
        [step("Eight", "draft", ctx.a_lily)],
        [step("Review", "review", ctx.a_andrew)]
      ])

    [five, six, eight, review] = for k <- 1..4, do: "#{n}.#{k}"

    append(
      ctx,
      n,
      [asked(ctx, n, "#{n}.5", five, "(A) or (B)?")] ++
        answered(ctx, n, "#{n}.5", five, "(A): the card's actions move to the task page.") ++
        [asked(ctx, n, "#{n}.6", six, "Where do the actions live?")] ++
        answered(ctx, n, "#{n}.6", six, "On the task page.")
    )

    await(ctx, n, "#{six}/q1", "answered")

    for id <- [five, six] do
      :ok = Service.take(ctx.h, n, id, ctx.lily)
      :ok = Service.finish(ctx.h, n, id, %{note: "done"}, ctx.lily)
    end

    :ok = Service.take(ctx.h, n, eight, ctx.lily)

    append(
      ctx,
      n,
      Enum.flat_map(7..11, fn k ->
        [asked(ctx, n, "#{n}.#{k}", eight, "Question #{k - 6}?")] ++
          answered(ctx, n, "#{n}.#{k}", eight, "Answer #{k - 6}.")
      end)
    )

    await(ctx, n, "#{eight}/q5", "answered")
    :ok = Service.finish(ctx.h, n, eight, %{note: "built, as #{n}.9 settled"}, ctx.lily)

    # The refusal recorded before sunna#195 returned the answered question
    # with its step; then it was skipped, "already answered".
    append(ctx, n, [
      at(ctx, n, E.ReviewDecided, %{
        act: review,
        outcome: "changes",
        pin: nil,
        return_to: six,
        withhold: false,
        returned: [six, "#{n}.6", eight],
        skipped: [],
        note: "changes, before #195."
      }),
      at(ctx, n, E.ActivitySkipped, %{act: "#{n}.6", note: "already answered"})
    ])

    await(ctx, n, "#{six}/q1", "withdrawn")
    %{n: n, five: five, six: six, eight: eight, review: review}
  end

  defp await(ctx, n, ref, status),
    do:
      assert(
        %{status: ^status} = eventually(fn -> q(ctx, n, ref) end, &match?(%{status: ^status}, &1))
      )

  test "example 13: task #50's question activities replay as questions on their asking steps",
       ctx do
    t = fifty(ctx)
    a_andrew = ctx.a_andrew

    assert %{
             citation: cit,
             alias: alias_,
             status: "answered",
             answer: "(A): the card's actions move to the task page.",
             answered_by: ^a_andrew
           } = q(ctx, t.n, "#{t.five}/q1")

    assert {cit, alias_} == {"#{t.five}/q1", "#{t.n}.5"}

    # Answered, returned by the old refusal, then skipped: withdrawn, the
    # skip's note and actor verbatim, its answer never written in.
    assert %{status: "withdrawn", note: "already answered", closed_by: ^a_andrew} =
             q(ctx, t.n, "#{t.six}/q1")

    for k <- 1..5 do
      assert %{status: "answered", answer: answer, alias: alias_} =
               q(ctx, t.n, "#{t.eight}/q#{k}")

      assert answer == "Answer #{k}."
      assert alias_ == "#{t.n}.#{k + 6}"
    end

    # The old id opens its citation, in a note or anywhere a step id goes.
    assert %{citation: cit} = q(ctx, t.n, "#{t.n}.9")
    assert cit == "#{t.eight}/q3"

    # A finish naming the old id is refused by name, saying queue_answer.
    assert {:error, %{site: :sunna_queue_move_on_question} = e} =
             Service.finish(ctx.h, t.n, "#{t.n}.9", %{note: "(a)"}, ctx.andrew)

    assert e.details[:named] =~ "queue_answer"
    assert e.details[:named] =~ "#{t.eight}/q3"

    # The task's layers list its work alone.
    assert Enum.map(acts(ctx, t.n), & &1.act_id) == [t.five, t.six, t.eight, t.review]
  end

  test "example 14: an answer keeps its words, answerer and instant; a note citing the old id still resolves",
       ctx do
    n = open(ctx, [[step("Five", "draft", ctx.a_lily)]])
    five = "#{n}.1"
    when_ = ~U[2026-11-30 01:30:00.000000Z]

    append(
      ctx,
      n,
      [asked(ctx, n, "#{n}.2", five, "(a) or (b)?")] ++
        answered(ctx, n, "#{n}.2", five, "Yeah, I'm fine with a", when_)
    )

    await(ctx, n, "#{five}/q1", "answered")
    :ok = Service.take(ctx.h, n, five, ctx.lily)
    :ok = Service.finish(ctx.h, n, five, %{note: "as #{n}.2 settled"}, ctx.lily)

    a_andrew = ctx.a_andrew

    assert %{answer: "Yeah, I'm fine with a", answered_by: ^a_andrew, answered_at: ^when_} =
             q(ctx, n, "#{five}/q1")

    [%{note: note}] =
      Enum.filter(Reads.task(ctx.h, n).history, &(&1.act_id == five and &1.what == "done"))

    [_, cited] = Regex.run(~r/as (\S+) settled/, note)
    assert %{citation: cit} = q(ctx, n, cited)
    assert cit == "#{five}/q1"
  end

  test "example 15: the next activity takes the next number after every retired question id",
       ctx do
    t = fifty(ctx)

    layers = [
      [%{id: t.five}, %{id: t.six}],
      [%{id: t.eight}],
      [%{id: t.review}, step("Another", "notes", ctx.a_lily)]
    ]

    :ok = Service.edit_layers(ctx.h, t.n, layers, "One more step.", ctx.andrew)

    assert %{act_id: id} = Enum.find(acts(ctx, t.n), &(&1.name == "Another"))
    assert id == "#{t.n}.12"
    refute Enum.any?(acts(ctx, t.n), &(&1.act_id in for(k <- 5..11, do: "#{t.n}.#{k}")))
  end

  test "example 16: Work → Questions lists the migrated questions, and none as skipped", ctx do
    t = fifty(ctx)
    listed = Reads.questions(ctx.h, %{task: t.n})

    assert Enum.map(listed, & &1.citation) |> Enum.sort() ==
             Enum.sort(["#{t.five}/q1", "#{t.six}/q1"] ++ for(k <- 1..5, do: "#{t.eight}/q#{k}"))

    assert Enum.all?(listed, &(&1.status in ["answered", "withdrawn"]))
    assert [%{citation: withdrawn}] = Enum.filter(listed, &(&1.status == "withdrawn"))
    assert withdrawn == "#{t.six}/q1"
    assert Reads.open_questions(ctx.h, ctx.a_andrew) == []
  end

  test "example 23: a question asked before the lean was required migrates with its lean not recorded, never invented",
       ctx do
    n = open(ctx, [[step("Five", "draft", ctx.a_lily)]])
    five = "#{n}.1"
    append(ctx, n, [asked(ctx, n, "#{n}.2", five, "(a) or (b)?")])
    await(ctx, n, "#{five}/q1", "open")

    assert %{lean: nil, lean_recorded: false, asker: asker} = q(ctx, n, "#{five}/q1")
    assert asker == ctx.a_lily

    page = Reads.task(ctx.h, n)
    five_act = Enum.find(acts(ctx, n), &(&1.act_id == five))
    assert QueueGuidance.questions(page, five_act) =~ "lean: not recorded"

    # Only new questions are refused without one.
    assert {:error, %{site: :sunna_queue_question_no_lean}} =
             Service.add_question(
               ctx.h,
               n,
               %{asks: five, answerer: ctx.a_andrew, decision: "(c)?"},
               ctx.lily
             )
  end

  # ---- the deploy's move of projected rows ----

  defp migration do
    unless Code.ensure_loaded?(Oneiroi.Repo.Migrations.SunnaQueueQuestion),
      do: Code.require_file(@migration)

    Oneiroi.Repo.Migrations.SunnaQueueQuestion
  end

  defp row(ctx, n, act, asks, status, attrs) do
    Map.merge(
      %{
        household_id: ctx.h,
        act_id: act,
        task: n,
        layer: 0,
        position: 9,
        type: "question",
        name: "Question from #{asks}",
        assignee: ctx.a_andrew,
        status: status,
        view: "done",
        asks: asks,
        decision: "Which?",
        note: nil,
        updated_at: DateTime.utc_now()
      },
      attrs
    )
  end

  defp line(ctx, n, act, what, actor, at, note \\ nil) do
    [kind, id] = String.split(actor, ":", parts: 2)

    %{
      household_id: ctx.h,
      act_id: act,
      task: n,
      what: what,
      note: note,
      actor_kind: kind,
      actor_id: id,
      at: at
    }
  end

  test "examples 13, 14 and 23 as the deploy finds them: question activity rows move into questions, numbered by when they were asked",
       ctx do
    n = open(ctx, [[step("Five", "draft", ctx.a_lily), step("Six", "draft", ctx.a_lily)]])
    [five, six] = ["#{n}.1", "#{n}.2"]
    t0 = ~U[2026-11-30 01:00:00.000000Z]
    later = &DateTime.add(t0, &1, :minute)

    Scope.platform(fn ->
      Repo.insert_all(S.Activity, [
        row(ctx, n, "#{n}.3", five, "done", %{note: "Yeah, I'm fine with a"}),
        row(ctx, n, "#{n}.4", six, "skipped", %{note: "already answered"}),
        # Asked before #{n}.4's sibling below, though numbered after it.
        row(ctx, n, "#{n}.6", six, "done", %{note: "Second."}),
        row(ctx, n, "#{n}.5", six, "ready", %{view: "ready"})
      ])

      Repo.insert_all(S.History, [
        line(ctx, n, "#{n}.3", "asked", ctx.a_lily, t0),
        line(ctx, n, "#{n}.3", "done", ctx.a_andrew, later.(30), "Yeah, I'm fine with a"),
        line(ctx, n, "#{n}.4", "asked", ctx.a_lily, later.(1)),
        line(ctx, n, "#{n}.4", "done", ctx.a_andrew, later.(2), "On the task page."),
        line(ctx, n, "#{n}.4", "skipped", ctx.a_andrew, later.(5), "already answered"),
        line(ctx, n, "#{n}.6", "asked", ctx.a_lily, later.(3)),
        line(ctx, n, "#{n}.6", "done", ctx.a_andrew, later.(6), "Second."),
        line(ctx, n, "#{n}.5", "asked", ctx.a_lily, later.(4))
      ])

      Repo.query!(migration().moves())
    end)

    a_andrew = ctx.a_andrew
    a_lily = ctx.a_lily
    at30 = later.(30)

    assert %{
             citation: cit,
             status: "answered",
             answer: "Yeah, I'm fine with a",
             answered_by: ^a_andrew,
             answered_at: ^at30,
             asker: ^a_lily,
             lean: nil,
             lean_recorded: false
           } = q(ctx, n, "#{n}.3")

    assert cit == "#{five}/q1"

    assert %{citation: c1, status: "withdrawn", note: "already answered", answer: nil} =
             q(ctx, n, "#{n}.4")

    assert %{citation: c2, status: "answered", answer: "Second."} = q(ctx, n, "#{n}.6")
    assert %{citation: c3, status: "open"} = q(ctx, n, "#{n}.5")
    assert [c1, c2, c3] == ["#{six}/q1", "#{six}/q2", "#{six}/q3"]
  end
end
