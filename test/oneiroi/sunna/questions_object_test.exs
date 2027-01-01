defmodule Oneiroi.Sunna.QuestionsObjectTest do
  @moduledoc """
  A question is its own object, attached to one step (sunna#197): task
  #54's acceptance examples 1 to 12, 17 to 22, 24 and 25, through the
  real queue, its projection, its wakes and its deliveries. The
  migration's examples (13 to 16 and 23) are `QuestionsMigrationTest`'s.
  """
  # Sync: the question wakes' jobs are counted, and the push fake is
  # process-global.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Work.QueueGuidance

  @lean "(a), keep the current wording"

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)

    # Lily has a Claude Code attached (sunna#117).
    {:ok, _code} =
      Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    %{
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      cc_lily: "coder:#{lily.id}",
      lily_id: lily.id,
      scarlett_id: scarlett.id
    }
  end

  # ---- helpers ----

  defp open(ctx, layers, by \\ nil) do
    by = by || ctx.andrew

    case Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Questions",
          outcome: "asked and answered",
          layers: layers
        },
        by
      )

    n
  end

  defp step(name, type, assignee), do: %{name: name, type: type, assignee: assignee}

  # The shape of task #54's later layers: an implement held by Lily's
  # Claude Code (as 54.8), then two steps of the next layer (54.9, 54.10).
  defp build_task(ctx) do
    n =
      open(ctx, [
        [step("Implement", "draft", ctx.cc_lily)],
        [step("Next", "draft", ctx.cc_lily), step("Notes", "notes", ctx.cc_lily)]
      ])

    {n, "#{n}.1", "#{n}.2", "#{n}.3"}
  end

  defp ask(ctx, n, asks, by, attrs \\ %{}) do
    Service.add_question(
      ctx.h,
      n,
      Map.merge(
        %{asks: asks, answerer: ctx.a_andrew, decision: "Which wording ships?", lean: @lean},
        attrs
      ),
      by
    )
  end

  defp page(ctx, n), do: Reads.task(ctx.h, n)
  defp acts(ctx, n), do: ctx |> page(n) |> Map.fetch!(:layers) |> List.flatten()
  defp act(ctx, n, id), do: Enum.find(acts(ctx, n), &(&1.act_id == id))
  defp q(ctx, n, ref), do: Reads.question(ctx.h, n, ref)
  defp history(ctx, n), do: page(ctx, n).history

  defp jobs(direction, q),
    do:
      for(
        j <- all_enqueued(worker: QuestionWorker),
        j.args["direction"] == direction and j.args["act"] == q,
        do: j
      )

  defp bell(ctx), do: NeedsYou.Queue.entries(ctx.lily_id)

  defp decide(ctx, n, id, outcome, by, extra \\ %{}),
    do:
      Service.decide(
        ctx.h,
        n,
        id,
        Map.merge(%{outcome: outcome, note: "#{outcome}.", pin: "abc1234"}, extra),
        by
      )

  # ---- the question and its citation ----

  test "example 1: asked beside the step it is cited on; the layers list the work alone; the witness's bell counts it; the step stays taken",
       ctx do
    {n, i, next, notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)

    assert {:ok, q1} = ask(ctx, n, i, ctx.lily)
    assert q1 == "#{i}/q1"

    # The layers list the task's work, and nothing else.
    assert Enum.map(acts(ctx, n), & &1.act_id) == [i, next, notes]

    assert %{
             asks: ^i,
             n: 1,
             status: "open",
             decision: "Which wording ships?",
             lean: @lean,
             answerer: answerer,
             asker: asker
           } = q(ctx, n, q1)

    assert answerer == ctx.a_andrew
    # Her Claude Code holds the step, so it is recorded as the asker.
    assert asker == ctx.cc_lily

    # Beside its step on the task page.
    assert [%{citation: ^q1}] = page(ctx, n).questions

    # On the witness's bell, counted once, and its one push is the bell's.
    assert [%{ref: ^q1}] = Enum.filter(bell(ctx), &(&1.ref == q1))
    assert [_job] = eventually(fn -> jobs("asked", q1) end)

    # The step stays taken, never blocked.
    assert %{status: "active"} = act(ctx, n, i)
  end

  test "example 2: numbered per asking step; a step of the next layer starts at q1", ctx do
    {n, i, next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)

    {:ok, q1} = ask(ctx, n, i, ctx.lily)
    assert {:ok, q2} = ask(ctx, n, i, ctx.lily, %{decision: "Which heading?"})
    assert q2 == "#{i}/q2"

    :ok = Service.answer_question(ctx.h, n, q1, "(a); changes no documents.", ctx.andrew)
    :ok = Service.answer_question(ctx.h, n, q2, "(b); changes no documents.", ctx.andrew)
    :ok = Service.finish(ctx.h, n, i, %{note: "built"}, ctx.lily)

    assert {:ok, "#{next}/q1"} == ask(ctx, n, next, ctx.lily)
  end

  test "example 3: answered by its answerer; on the step's record, read by its next run, and lettered to the Claude Code",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q1} = ask(ctx, n, i, ctx.lily)

    :ok = Service.answer_question(ctx.h, n, q1, "(a); changes systems/sunna.md", ctx.andrew)

    a_andrew = ctx.a_andrew

    assert %{
             status: "answered",
             answer: "(a); changes systems/sunna.md",
             answered_by: ^a_andrew,
             answered_at: %DateTime{}
           } = q(ctx, n, q1)

    # On the asking step's record, which its next run reads.
    assert Enum.any?(
             history(ctx, n),
             &(&1.act_id == i and &1.what == "#{q1} answered" and
                 &1.note == "(a); changes systems/sunna.md")
           )

    assert QueueGuidance.questions(page(ctx, n), act(ctx, n, i)) =~
             "#{q1} to #{ctx.a_andrew}: Which wording ships? (lean: #{@lean}) — answered by #{ctx.a_andrew}: (a); changes systems/sunna.md"

    # The Claude Code's conversation gets the letter.
    back = %{"direction" => "answered", "household_id" => ctx.h, "task" => n, "act" => q1}
    assert [_one] = eventually(fn -> jobs("answered", q1) end)
    assert :ok = perform_job(QuestionWorker, back)

    assert [letter] =
             for(l <- Kumbukumbu.letters(ctx.lily_id), l.from_name == "the house queue", do: l)

    assert letter.to_name =~ "Claude Code"
    assert letter.text =~ "(a); changes systems/sunna.md"
    assert letter.text =~ q1
  end

  test "example 4: only its answerer answers", ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q1} = ask(ctx, n, i, ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_yours, site: :sunna_queue_question_not_answerer}} =
             Service.answer_question(ctx.h, n, q1, "(a)", ctx.scarlett)

    assert %{status: "open", answer: nil} = q(ctx, n, q1)
  end

  test "example 5: a reply in the thread is no answer; the discussion only cites it", ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    thread = "house/strut:thread/2026-12-09-wording"

    {:ok, q1} =
      ask(ctx, n, i, ctx.lily, %{discussion: thread, subject: "lily:design/wording.md@abc1234"})

    # Andrew's "(a)" in the thread moves nothing on the queue: the
    # question reads open, citing the thread, until he answers on it.
    assert %{status: "open", discussion: ^thread, subject: "lily:design/wording.md@abc1234"} =
             q(ctx, n, q1)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             Service.finish(ctx.h, n, i, %{note: "built"}, ctx.lily)

    :ok = Service.answer_question(ctx.h, n, q1, "(a); changes no documents.", ctx.andrew)
    assert %{status: "answered"} = q(ctx, n, q1)
  end

  test "example 6: a resident routes her question to the witness; he becomes its answerer, her note kept, and hers is refused",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q1} = ask(ctx, n, i, ctx.andrew, %{answerer: ctx.a_lily})

    note = "His call: it changes the release. I recommend (a)."
    :ok = Service.route_question(ctx.h, n, q1, ctx.a_andrew, note, ctx.lily)

    a_andrew = ctx.a_andrew
    a_lily = ctx.a_lily

    assert %{status: "open", answerer: ^a_andrew, routed: %{from: ^a_lily, note: ^note}} =
             q(ctx, n, q1)

    assert {:error, %{site: :sunna_queue_question_not_answerer}} =
             Service.answer_question(ctx.h, n, q1, "(a)", ctx.lily)

    :ok = Service.answer_question(ctx.h, n, q1, "(a); changes no documents.", ctx.andrew)
    assert %{status: "answered", answered_by: ^a_andrew} = q(ctx, n, q1)
  end

  # ---- its status moves ----

  test "example 7: withdrawn with a note keeps its number; the next is never given it again",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, _q1} = ask(ctx, n, i, ctx.lily)
    {:ok, q2} = ask(ctx, n, i, ctx.lily)

    assert {:error, %{site: :sunna_queue_question_withdraw_no_note}} =
             Service.withdraw_question(ctx.h, n, q2, " ", ctx.lily)

    :ok = Service.withdraw_question(ctx.h, n, q2, "Asked twice.", ctx.lily)
    assert %{status: "withdrawn", n: 2, note: "Asked twice."} = q(ctx, n, q2)
    assert {:ok, "#{i}/q3"} == ask(ctx, n, i, ctx.lily)
  end

  test "example 8: superseded by a corrected question, each linking the other; the old one cannot be answered",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    for _ <- 1..3, do: {:ok, _} = ask(ctx, n, i, ctx.lily)
    q3 = "#{i}/q3"

    assert {:ok, q4} =
             ask(ctx, n, i, ctx.lily, %{decision: "Which wording, corrected?", supersedes: q3})

    assert q4 == "#{i}/q4"
    assert %{status: "superseded", superseded_by: ^q4} = q(ctx, n, q3)
    assert %{status: "open", supersedes: ^q3} = q(ctx, n, q4)

    assert {:error, %{site: :sunna_queue_question_closed}} =
             Service.answer_question(ctx.h, n, q3, "(a)", ctx.andrew)
  end

  test "example 9: every activity move naming a question is refused by name, saying which question move fits",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q1} = ask(ctx, n, i, ctx.lily)

    moves = [
      {:finish, fn -> Service.finish(ctx.h, n, q1, %{note: "(a)"}, ctx.andrew) end},
      {:skip, fn -> Service.skip(ctx.h, n, q1, "Not needed.", ctx.andrew) end},
      {:block, fn -> Service.block(ctx.h, n, q1, "Stuck.", nil, ctx.andrew) end},
      {:fail, fn -> Service.fail(ctx.h, n, q1, "Failed.", ctx.andrew) end},
      {:take, fn -> Service.take(ctx.h, n, q1, ctx.andrew) end},
      {:reopen, fn -> Service.reopen(ctx.h, n, q1, "Again.", ctx.andrew) end}
    ]

    for {move, run} <- moves do
      assert {:error,
              %{kind: :sunna_queue_question_refused, site: :sunna_queue_move_on_question} = e} =
               run.(),
             inspect(move)

      named = e.details[:named]
      assert named =~ q1, inspect(move)

      if move == :finish,
        do: assert(named =~ "queue_answer"),
        else: assert(named =~ "withdraw" and named =~ "supersede", inspect(move))
    end

    assert %{status: "open"} = q(ctx, n, q1)
  end

  # ---- the step's close waits ----

  test "example 10: the step's finish waits for its open question; answered, its next run finishes and the next layer opens",
       ctx do
    {n, i, next, notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q} = ask(ctx, n, i, ctx.lily)

    assert {:error,
            %{kind: :sunna_queue_question_open, site: :sunna_queue_step_question_open} = e} =
             Service.finish(ctx.h, n, i, %{note: "built"}, ctx.lily)

    assert e.details[:named] =~ q
    assert e.details[:named] =~ "answer"
    assert e.details[:named] =~ "withdraw"
    assert e.details[:named] =~ "supersede"
    assert %{status: "active"} = act(ctx, n, i)
    assert %{view: "waiting"} = act(ctx, n, next)

    :ok = Service.answer_question(ctx.h, n, q, "(a); changes no documents.", ctx.andrew)
    assert QueueGuidance.questions(page(ctx, n), act(ctx, n, i)) =~ "(a); changes no documents."
    :ok = Service.finish(ctx.h, n, i, %{note: "built"}, ctx.lily)

    assert %{view: "ready"} = act(ctx, n, next)
    assert %{view: "ready"} = act(ctx, n, notes)
  end

  test "example 11: a send-back leaves an answered and an open question as they were, sends nothing again, and the open one still holds its step",
       ctx do
    n =
      open(ctx, [
        [step("Prepare", "draft", ctx.cc_lily)],
        [step("Resident review", "review", ctx.a_scarlett), step("Final", "review", ctx.a_andrew)]
      ])

    [x, y, z] = ["#{n}.1", "#{n}.2", "#{n}.3"]
    :ok = Service.take(ctx.h, n, x, ctx.lily)
    {:ok, xq} = ask(ctx, n, x, ctx.lily)
    :ok = Service.answer_question(ctx.h, n, xq, "(a); changes no documents.", ctx.andrew)
    answered = q(ctx, n, xq)
    :ok = Service.finish(ctx.h, n, x, %{note: "prepared"}, ctx.lily)

    # Scarlett asks beside her review, and her decision waits for it.
    {:ok, yq} = ask(ctx, n, y, ctx.scarlett)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             decide(ctx, n, y, "approved", ctx.scarlett)

    # The wakes are enqueued by an eventual handler: count once its asked
    # job has landed, so a late one is not read as the decide's.
    assert [_] = eventually(fn -> jobs("asked", yq) end)
    jobs_before = length(all_enqueued(worker: QuestionWorker))
    bell_before = Enum.count(bell(ctx), &(&1.ref == yq))
    assert bell_before == 1

    # Andrew sends the work back.
    :ok = decide(ctx, n, z, "changes", ctx.andrew, %{return_to: x})
    assert %{status: "pending"} = act(ctx, n, x)
    assert %{view: "waiting"} = act(ctx, n, y)

    # The answered one keeps its answer, answerer and instant; the open one
    # its answerer; nothing is sent again, and each is counted once.
    assert q(ctx, n, xq) == answered
    assert %{status: "open", answerer: answerer} = q(ctx, n, yq)
    assert answerer == ctx.a_andrew
    assert length(all_enqueued(worker: QuestionWorker)) == jobs_before
    assert Enum.count(bell(ctx), &(&1.ref == yq)) == 1
    assert Enum.count(Reads.open_questions(ctx.h, ctx.a_andrew), &(&1.citation == yq)) == 1

    # No question reads waiting, skipped or reopened anywhere.
    refute Enum.any?(page(ctx, n).questions, &(&1.status not in ["open", "answered"]))

    refute Enum.any?(
             history(ctx, n),
             &(&1.act_id in [xq, yq] or
                 (&1.what =~ "/q" and &1.what =~ ~r/returned|reopened|skipped/))
           )

    # Its next run reads the answer from the record.
    assert QueueGuidance.questions(page(ctx, n), act(ctx, n, x)) =~ "(a); changes no documents."

    # Redone: Scarlett's review still waits for her open question.
    :ok = Service.take(ctx.h, n, x, ctx.lily)
    :ok = Service.finish(ctx.h, n, x, %{note: "prepared again"}, ctx.lily)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             decide(ctx, n, y, "approved", ctx.scarlett)

    :ok = decide(ctx, n, z, "approved", ctx.andrew)
    assert page(ctx, n).task.status == "open"

    # Answered after the send-back: once, to whoever holds the step now.
    :ok = Service.answer_question(ctx.h, n, yq, "(b); changes no documents.", ctx.andrew)
    assert [_once] = eventually(fn -> jobs("answered", yq) end)
    :ok = decide(ctx, n, y, "approved", ctx.scarlett)
    assert page(ctx, n).task.status == "complete"
  end

  test "example 12: a dropped task's open questions are withdrawn by the platform, and the bell no longer counts them",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q} = ask(ctx, n, i, ctx.lily)
    assert Enum.any?(bell(ctx), &(&1.ref == q))

    :ok = Service.drop(ctx.h, n, "Not this quarter.", ctx.andrew)

    assert %{status: "withdrawn", closed_by: "platform", note: note} = q(ctx, n, q)
    assert note =~ "dropped"
    assert note =~ "Not this quarter."
    refute Enum.any?(bell(ctx), &(&1.ref == q))
    assert Reads.open_questions(ctx.h, ctx.a_andrew) == []
  end

  # ---- added only by asking ----

  test "example 17: a task, a template or a layer edit holding a question is refused", ctx do
    question = %{name: "Q", type: "question", assignee: ctx.a_andrew}

    {_n, _i, _next, _notes} = build_task(ctx)

    assert {:error, %{kind: :sunna_queue_question_refused, site: :sunna_queue_task_question}} =
             Oneiroi.Fixtures.queue_open_task(
               ctx.h,
               %{
                 project: "q",
                 slug: "t#{System.unique_integer([:positive])}",
                 title: "Q",
                 outcome: "q",
                 layers: [[step("Draft", "draft", ctx.a_lily), question]]
               },
               ctx.andrew
             )

    assert {:error, %{kind: :sunna_queue_question_refused, site: :sunna_queue_template_question}} =
             Service.define_template(
               ctx.h,
               "asks",
               %{
                 title: "Asks",
                 layers: [
                   [%{name: "Draft", type: "draft", role: "author"}, %{question | assignee: nil}]
                 ]
               },
               ctx.andrew
             )

    {n, i, next, notes} = build_task(ctx)

    added = [[%{id: i}], [%{id: next}, %{id: notes}, question]]

    assert {:error, %{kind: :sunna_queue_question_refused, site: :sunna_queue_edit_question}} =
             Service.edit_layers(ctx.h, n, added, "Add a question.", ctx.andrew)
  end

  test "example 18: where a question cannot be asked, #158's route stands", ctx do
    {n, _i, next, _notes} = build_task(ctx)

    assert {:error, %{site: :sunna_queue_question_step_not_open}} = ask(ctx, n, next, ctx.lily)

    text = QueueGuidance.asking(n, next)
    assert text =~ "Where a question cannot be asked"
    assert text =~ "three actions, all required"
    assert text =~ "post the same question in the thread of the document"
    assert text =~ "direct letter"
  end

  # ---- when the layers change ----

  test "example 19: an edit removing a step with an open question is refused until it is withdrawn; its questions stay citable, marked removed",
       ctx do
    n =
      open(ctx, [
        [step("Implement", "draft", ctx.cc_lily), step("Side", "notes", ctx.cc_lily)],
        [step("Next", "draft", ctx.cc_lily)]
      ])

    [i, side, next] = ["#{n}.1", "#{n}.2", "#{n}.3"]
    {:ok, q1} = ask(ctx, n, side, ctx.lily)
    :ok = Service.answer_question(ctx.h, n, q1, "(a)", ctx.andrew)
    for _ <- 2..4, do: {:ok, _} = ask(ctx, n, side, ctx.lily)
    q4 = "#{side}/q4"
    :ok = Service.withdraw_question(ctx.h, n, "#{side}/q2", "Not needed.", ctx.lily)
    :ok = Service.withdraw_question(ctx.h, n, "#{side}/q3", "Not needed.", ctx.lily)

    without = [[%{id: i}], [%{id: next}]]

    assert {:error,
            %{kind: :sunna_queue_question_open, site: :sunna_queue_edit_question_open} = e} =
             Service.edit_layers(ctx.h, n, without, "Drop the side step.", ctx.andrew)

    assert e.details[:named] =~ q4
    assert e.details[:named] =~ "withdraw"

    :ok = Service.withdraw_question(ctx.h, n, q4, "The lean stands.", ctx.lily)
    :ok = Service.edit_layers(ctx.h, n, without, "Drop the side step.", ctx.andrew)

    refute act(ctx, n, side)

    for k <- 1..4 do
      assert %{removed: true, asks: ^side} = q(ctx, n, "#{side}/q#{k}")
    end

    assert Enum.count(page(ctx, n).questions, & &1.removed) == 4
  end

  test "example 20: an asking step moves to its own layer with its questions unchanged; its new layer waits on the open one, the one it left no longer",
       ctx do
    n =
      open(ctx, [
        [
          step("Next", "draft", ctx.cc_lily),
          step("Notes", "notes", ctx.cc_lily)
        ],
        [step("After", "draft", ctx.cc_lily)]
      ])

    [nx, notes, after_] = ["#{n}.1", "#{n}.2", "#{n}.3"]
    :ok = Service.take(ctx.h, n, nx, ctx.lily)
    {:ok, q1} = ask(ctx, n, nx, ctx.lily)
    {:ok, q2} = ask(ctx, n, nx, ctx.lily)
    :ok = Service.answer_question(ctx.h, n, q2, "(b)", ctx.andrew)
    before = {q(ctx, n, q1), q(ctx, n, q2)}
    # The wakes are enqueued by an eventual handler: count once the asks'
    # and the answer's jobs have landed, so a late one is not read as the move's.
    assert [_] = eventually(fn -> jobs("asked", q1) end)
    assert [_] = eventually(fn -> jobs("asked", q2) end)
    assert [_] = eventually(fn -> jobs("answered", q2) end)
    jobs_before = length(all_enqueued(worker: QuestionWorker))

    assert :ok = Service.own_layer(ctx.h, n, nx, "Its own layer.", ctx.andrew)

    assert {q(ctx, n, q1), q(ctx, n, q2)} == before
    assert length(all_enqueued(worker: QuestionWorker)) == jobs_before

    # Next moves to a layer of its own directly after Notes' (sunna#131).
    # Notes' layer is no longer held by q1: Notes done, it closes, and the
    # moved step's new layer opens and waits on q1.
    assert act(ctx, n, nx).layer > act(ctx, n, notes).layer
    :ok = Service.take(ctx.h, n, notes, ctx.lily)
    :ok = Service.finish(ctx.h, n, notes, %{note: "noted"}, ctx.lily)
    assert %{view: "ready"} = act(ctx, n, nx)
    assert %{view: "waiting"} = act(ctx, n, after_)

    :ok = Service.take(ctx.h, n, nx, ctx.lily)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             Service.finish(ctx.h, n, nx, %{note: "done"}, ctx.lily)

    :ok = Service.answer_question(ctx.h, n, q1, "(a)", ctx.andrew)
    :ok = Service.finish(ctx.h, n, nx, %{note: "done"}, ctx.lily)
    assert %{view: "ready"} = act(ctx, n, after_)
  end

  test "example 21: an own-layer move or a layer edit naming a question is refused by name",
       ctx do
    {n, i, next, notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)
    {:ok, q1} = ask(ctx, n, i, ctx.lily)

    assert {:error, %{kind: :sunna_queue_question_refused, site: :sunna_queue_move_on_question}} =
             Service.own_layer(ctx.h, n, q1, "Its own layer.", ctx.andrew)

    named = [[%{id: i}], [%{id: next}, %{id: notes}], [%{id: q1}]]

    assert {:error,
            %{kind: :sunna_queue_question_refused, site: :sunna_queue_edit_names_question}} =
             Service.edit_layers(ctx.h, n, named, "Move the question.", ctx.andrew)
  end

  test "example 22: a question with no lean is refused, saying what a lean is; with one it is asked",
       ctx do
    {n, i, _next, _notes} = build_task(ctx)
    :ok = Service.take(ctx.h, n, i, ctx.lily)

    for none <- [nil, "", "  "] do
      assert {:error, %{kind: :sunna_queue_question_refused, site: :sunna_queue_question_no_lean}} =
               ask(ctx, n, i, ctx.lily, %{lean: none})
    end

    assert {:ok, "#{i}/q1"} == ask(ctx, n, i, ctx.lily, %{lean: "(a), keep the current wording"})
  end

  # ---- review decisions wait ----

  test "example 24: a reviewer who asks cannot approve until it is answered; then the approval freezes at its pin",
       ctx do
    n =
      open(ctx, [
        [step("Draft", "draft", ctx.cc_lily)],
        [step("Final review", "review", ctx.a_andrew)]
      ])

    [d, r] = ["#{n}.1", "#{n}.2"]
    :ok = Service.take(ctx.h, n, d, ctx.lily)
    :ok = Service.finish(ctx.h, n, d, %{note: "drafted"}, ctx.lily)

    {:ok, q1} = ask(ctx, n, r, ctx.andrew, %{answerer: ctx.a_lily})

    assert {:error, %{site: :sunna_queue_step_question_open} = e} =
             decide(ctx, n, r, "approved", ctx.andrew)

    assert e.details[:named] =~ q1
    assert %{approved_pin: nil} = act(ctx, n, r)
    assert page(ctx, n).task.status == "open"

    :ok = Service.answer_question(ctx.h, n, q1, "Keep it; changes no documents.", ctx.lily)
    :ok = decide(ctx, n, r, "approved", ctx.andrew)
    assert page(ctx, n).task.status == "complete"
    assert Enum.any?(history(ctx, n), &(&1.act_id == r and &1.what == "#{q1} answered"))
  end

  # Failed on a review is refused from any member (sunna/queue#23), so on
  # this review block stands for the move its question leaves open.
  test "example 25: block stays allowed; skip and every decision wait; a withdrawal records the lean as the decision",
       ctx do
    n =
      open(
        ctx,
        [
          [step("Draft", "draft", ctx.cc_lily)],
          [step("Resident review", "review", ctx.a_scarlett)]
        ],
        ctx.andrew
      )

    [d, r] = ["#{n}.1", "#{n}.2"]
    :ok = Service.take(ctx.h, n, d, ctx.lily)
    :ok = Service.finish(ctx.h, n, d, %{note: "drafted"}, ctx.lily)
    :ok = Service.take(ctx.h, n, r, ctx.scarlett)
    {:ok, q1} = ask(ctx, n, r, ctx.scarlett)

    assert :ok = Service.block(ctx.h, n, r, "Waiting on Andrew.", nil, ctx.scarlett)
    assert %{status: "blocked"} = act(ctx, n, r)
    :ok = Service.reopen(ctx.h, n, r, "Back.", ctx.scarlett)

    assert {:error, %{site: :sunna_queue_fail_review}} =
             Service.fail(ctx.h, n, r, "The check broke.", ctx.scarlett)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             Service.skip(ctx.h, n, r, "Not needed.", ctx.andrew)

    for {outcome, extra} <- [{"approved", %{}}, {"changes", %{return_to: d}}, {"declined", %{}}] do
      assert {:error, %{site: :sunna_queue_step_question_open} = e} =
               decide(ctx, n, r, outcome, ctx.scarlett, extra),
             outcome

      assert e.details[:named] =~ q1
    end

    :ok = Service.withdraw_question(ctx.h, n, q1, "The lean stands.", ctx.andrew)
    :ok = decide(ctx, n, r, "approved", ctx.scarlett)
    assert page(ctx, n).task.status == "complete"

    assert [%{note: note}] =
             Enum.filter(history(ctx, n), &(&1.act_id == r and &1.what == "#{q1} withdrawn"))

    assert note =~ "The lean stands."
    assert note =~ "The lean stands as the decision: #{@lean}"
  end
end
