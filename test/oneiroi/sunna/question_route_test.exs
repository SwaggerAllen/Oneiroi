defmodule Oneiroi.Sunna.QuestionRouteTest do
  @moduledoc """
  A question asked of a resident and passed by her to a witness
  (sunna#178, as sunna#197 amends it): her route makes him the
  question's named answerer, on the same asking step, never blocking it,
  and wakes him as a question asked of him is woken (his bell and its
  one push); each refusal names its check; his answer (`queue_answer`)
  goes back to the asking step as any answer does; her note is kept on
  the question, shown on it and in her tool's read; and `QuestionRouted`
  replays into the same question.
  """
  # Sync: the push fake is process-global.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Push.Fake, as: Push
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Questions.Routes
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  @apple "https://web.push.apple.com/QGuQyavXutnMjhCkC"

  setup do
    Push.clear()
    on_exit(&Push.clear/0)

    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    stranger = Fixtures.account!()

    %{
      h: witness.id,
      witness_id: witness.id,
      lily_id: lily.id,
      scarlett_id: scarlett.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      a_stranger: "witness:#{stranger.id}"
    }
  end

  # A task of one layer, Scarlett's draft, and a question beside it for
  # Lily: answers `{task, draft, question}`.
  defp asked(ctx) do
    :ok =
      Service.open_project(
        ctx.h,
        %{slug: "q#{System.unique_integer([:positive])}", name: "Q"},
        ctx.andrew
      )

    [%{slug: project} | _] =
      Enum.sort_by(Sunna.queue_projects(ctx.h), & &1.opened_at, {:desc, DateTime})

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: project,
          slug: "t#{System.unique_integer([:positive])}",
          title: "Routed",
          outcome: "answered",
          layers: [
            [%{name: "Draft", type: "draft", assignee: ctx.a_scarlett}],
            [%{name: "Notes", type: "notes", assignee: ctx.a_scarlett}]
          ]
        },
        ctx.scarlett
      )

    draft = "#{n}.1"
    :ok = Service.take(ctx.h, n, draft, ctx.scarlett)

    {:ok, q} =
      Service.add_question(
        ctx.h,
        n,
        %{
          asks: draft,
          answerer: ctx.a_lily,
          decision: "Which name ships?",
          lean: "The short one."
        },
        ctx.scarlett
      )

    {n, draft, q}
  end

  defp q(ctx, n, ref), do: Reads.question(ctx.h, n, ref)

  defp act(ctx, n, id),
    do:
      ctx.h
      |> Reads.task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == id))

  defp route(ctx, n, q, by, attrs \\ %{}) do
    attrs =
      Map.merge(
        %{assignee: ctx.a_andrew, note: "His naming call; I recommend the short one."},
        attrs
      )

    Sunna.queue_route_question(ctx.h, n, q, attrs.assignee, attrs.note, by)
  end

  test "her route passes the question to the witness, in its layer, and wakes him on his bell with one push",
       ctx do
    {n, draft, q} = asked(ctx)

    # His push subscription (the step rings on the bell of the resident
    # who owns its task, Scarlett's, brain#112), and whatever was on his bell pushed first so
    # the push counted below is the routed question's alone.
    :ok = Gaia.subscribe_push(ctx.h, @apple, ctx.andrew)

    case NeedsYouPushWorker.push(ctx.scarlett_id, ctx.h) do
      {:ok, []} -> :ok
      {:ok, _before} -> assert eventually(fn -> Push.sent() != [] end)
    end

    Push.clear()
    refute Enum.any?(NeedsYou.Queue.entries(ctx.scarlett_id), &(&1.ref == q))

    assert :ok = route(ctx, n, q, ctx.lily)

    routed = q(ctx, n, q)
    assert %{answerer: answerer, status: "open", asks: ^draft} = routed
    assert answerer == ctx.a_andrew

    assert %{from: from, note: "His naming call; I recommend the short one."} = routed.routed
    assert from == ctx.a_lily
    # The asking step goes on, unblocked.
    assert %{status: "active"} = act(ctx, n, draft)

    history = Reads.task(ctx.h, n).history

    assert Enum.any?(
             history,
             &(&1.act_id == draft and &1.what == "#{q} routed to #{ctx.a_andrew}" and
                 &1.note =~ "recommend")
           )

    # Woken as a question asked of him is: the worker's route reads his
    # bell, and the bell's minute pushes for it once (brain#77).
    args = %{"direction" => "routed", "household_id" => ctx.h, "task" => n, "act" => q}
    assert_enqueued([worker: QuestionWorker, args: args], 2_000)
    assert :ok = perform_job(QuestionWorker, args)
    assert {:ok, :bell} = Routes.asked(ctx.h, n, q)

    assert Enum.any?(NeedsYou.Queue.entries(ctx.scarlett_id), &(&1.ref == q))

    assert {:ok, [%{"kind" => "activity", "ref" => ^q}]} =
             NeedsYouPushWorker.push(ctx.scarlett_id, ctx.h)

    assert eventually(&Push.sent/0) == [@apple]
    assert {:ok, []} = NeedsYouPushWorker.push(ctx.scarlett_id, ctx.h)
    assert Push.sent() == [@apple]
  end

  test "each refusal names its check", ctx do
    {n, draft, q} = asked(ctx)

    # Not a question: a step, or nothing of the task.
    assert {:error,
            %{kind: :sunna_queue_question_refused, site: :sunna_queue_question_route_not_question}} =
             route(ctx, n, draft, ctx.scarlett)

    # Not the answerer: the asker, the witness himself.
    assert {:error,
            %{kind: :sunna_queue_not_yours, site: :sunna_queue_question_route_not_answerer}} =
             route(ctx, n, q, ctx.scarlett)

    assert {:error, %{site: :sunna_queue_question_route_not_answerer}} =
             route(ctx, n, q, ctx.andrew)

    # Not a witness of the house: a resident, another house's witness, nobody.
    for to <- [ctx.a_scarlett, ctx.a_stranger, "witness:nope", nil] do
      assert {:error,
              %{
                kind: :sunna_queue_question_refused,
                site: :sunna_queue_question_route_not_witness
              }} =
               route(ctx, n, q, ctx.lily, %{assignee: to}),
             inspect(to)
    end

    # No note, or one of nothing.
    for note <- [nil, "  "] do
      assert {:error,
              %{kind: :sunna_queue_question_refused, site: :sunna_queue_question_route_no_note}} =
               route(ctx, n, q, ctx.lily, %{note: note})
    end

    # A witness answerer: asked of him directly (unchanged), he holds it
    # and it is not a resident's to route.
    {:ok, q2} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: draft, answerer: ctx.a_andrew, decision: "Now?", lean: "Now."},
        ctx.scarlett
      )

    assert {:error,
            %{kind: :sunna_queue_question_refused, site: :sunna_queue_question_route_not_resident}} =
             route(ctx, n, q2, ctx.andrew)

    # Not open: answered, it is not routed.
    :ok =
      Service.answer_question(ctx.h, n, q, "The short one; changes no documents.", ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_ready, site: :sunna_queue_question_route_not_open}} =
             route(ctx, n, q, ctx.lily)

    assert %{answerer: lily} = q(ctx, n, q)
    assert lily == ctx.a_lily
  end

  test "the witness answers a routed question as any answerer does, and the answer goes back to the asking step",
       ctx do
    {n, draft, q} = asked(ctx)
    :ok = route(ctx, n, q, ctx.lily)

    # She holds it no more.
    assert {:error, %{site: :sunna_queue_question_not_answerer}} =
             Service.answer_question(ctx.h, n, q, "mine after all", ctx.lily)

    :ok =
      Service.answer_question(ctx.h, n, q, "The short one. Changes no documents.", ctx.andrew)

    back = %{"direction" => "answered", "household_id" => ctx.h, "task" => n, "act" => q}
    assert_enqueued([worker: QuestionWorker, args: back], 2_000)

    page = Reads.task(ctx.h, n)

    assert Enum.any?(
             page.history,
             &(&1.act_id == draft and &1.what == "#{q} answered" and
                 &1.note =~ "The short one.")
           )

    assert %{status: "answered", answer: "The short one. Changes no documents."} = q(ctx, n, q)
    # Her note stays with the question.
    assert %{routed: %{note: "His naming call; I recommend the short one."}} = q(ctx, n, q)
  end

  test "her tool routes it, and reads the route on the task", ctx do
    {n, _draft, q} = asked(ctx)
    Fixtures.agreed!(ctx.lily_id, ctx.witness_id)
    {:ok, key} = Kumbukumbu.main_session(ctx.lily_id, ctx.witness_id, ctx.andrew)

    turn = %{
      resident_id: ctx.lily_id,
      session_key: key,
      turn_ref: "t-route",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.lily_id, "fake/model")
    }

    run = fn name, args -> Tools.run(name, Jason.encode!(args), turn) end

    said =
      run.("queue_move", %{
        task: n,
        act: q,
        move: "route",
        assignee: ctx.a_andrew,
        note: "His call; I'd ship it."
      })

    assert said =~ "#{q}: route recorded."
    assert %{answerer: andrew} = q(ctx, n, q)
    assert andrew == ctx.a_andrew

    assert run.("queue_task", %{task: n}) =~ "passed on by #{ctx.a_lily}: His call; I'd ship it."
  end

  test "QuestionRouted replays into the question it passed on", ctx do
    {n, _draft, q} = asked(ctx)
    :ok = route(ctx, n, q, ctx.lily)

    stream = "task-#{ctx.h}-#{n}"
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream)

    assert [%{data: %E.QuestionRouted{} = routed}] =
             Enum.filter(events, &match?(%{data: %E.QuestionRouted{}}, &1))

    assert routed.from == ctx.a_lily and routed.to == ctx.a_andrew and routed.note =~ "recommend"

    assert routed.question == q

    state = Aggregate.aggregate_state(Oneiroi.Commanded, QueueTask, stream)
    assert state.questions[q].answerer == ctx.a_andrew
    refute Map.has_key?(state.acts, q)
  end
end
