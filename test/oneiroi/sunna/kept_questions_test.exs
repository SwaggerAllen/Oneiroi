defmodule Oneiroi.Sunna.KeptQuestionsTest do
  @moduledoc """
  An answered question stays answered when the work is sent back
  (sunna#195): a refusal never returns a finished question, answered or
  skipped; its layer closes over it; its answer stays on the asking
  step's record and is never delivered again; the refusal's history
  names it kept; open questions are unchanged; a finished question has
  not moved past, for a reopen (#132) or an own-layer move (#131); and a
  refusal recorded before replays as recorded. One test per named case
  of #195, through the real queue.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Queues
  alias Oneiroi.Sunna.QueueTask

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)

    %{
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }
  end

  defp task(ctx, layers) do
    slug = "q#{System.unique_integer([:positive])}"
    :ok = Queues.open_project(ctx.h, %{slug: slug, name: "Q"}, ctx.andrew)

    {:ok, n} =
      Queues.open_task(
        ctx.h,
        %{
          project: slug,
          slug: "t#{System.unique_integer([:positive])}",
          title: "Kept",
          outcome: "kept",
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp act(ctx, n, id),
    do:
      ctx.h
      |> QueueReads.task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == id))

  defp history(ctx, n), do: QueueReads.task(ctx.h, n).history

  defp ask(ctx, n, step, by) do
    {:ok, q} =
      Queues.add_question(
        ctx.h,
        n,
        %{asks: step, answerer: ctx.a_andrew, decision: "Which name ships?"},
        by
      )

    q
  end

  defp answer(ctx, n, q), do: :ok = Queues.finish(ctx.h, n, q, %{note: "yes"}, ctx.andrew)

  defp work(ctx, n, id, by) do
    :ok = Queues.take(ctx.h, n, id, by)
    :ok = Queues.finish(ctx.h, n, id, %{note: "done"}, by)
  end

  defp decide(ctx, n, id, outcome, by, extra \\ %{}),
    do:
      Queues.decide(ctx.h, n, id, Map.merge(%{outcome: outcome, note: "#{outcome}."}, extra), by)

  # What wakes for a question is its `QuestionAdded` and its
  # `QuestionAnswered` (QuestionWakes): counted on the task's stream.
  defp q_wakes(ctx, n) do
    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("task-#{ctx.h}-#{n}", 0, 10_000)

    Enum.count(recorded, &match?(%{data: %E.QuestionAdded{}}, &1)) +
      Enum.count(recorded, &match?(%{data: %E.QuestionAnswered{}}, &1))
  end

  # X (Scarlett's draft); then R1 (Lily's review) and R2 (Andrew's), Q
  # asked beside R1 and finished by `finish_q`; R2 refuses back to X.
  defp refusing_layer(ctx, finish_q) do
    n =
      task(ctx, [
        [%{name: "X", type: "draft", assignee: ctx.a_scarlett}],
        [
          %{name: "R1", type: "review", assignee: ctx.a_lily},
          %{name: "R2", type: "review", assignee: ctx.a_andrew}
        ]
      ])

    [x, r1, r2] = ["#{n}.1", "#{n}.2", "#{n}.3"]
    work(ctx, n, x, ctx.scarlett)
    q = ask(ctx, n, r1, ctx.lily)
    finish_q.(n, q)
    :ok = decide(ctx, n, r1, "approved", ctx.lily)
    jobs = q_wakes(ctx, n)
    :ok = decide(ctx, n, r2, "changes", ctx.andrew, %{return_to: x})
    %{n: n, x: x, r1: r1, r2: r2, q: q, jobs: jobs}
  end

  test "refused past an answered question in the refusing layer", ctx do
    t = refusing_layer(ctx, &answer(ctx, &1, &2))

    assert act(ctx, t.n, t.x).status == "pending"
    assert %{status: "pending", approved_pin: nil} = act(ctx, t.n, t.r1)
    assert %{status: "done", note: "yes", assignee: assignee} = act(ctx, t.n, t.q)
    assert assignee == ctx.a_andrew

    # The layer closes when R1 and R2 are done again; Q is never answered twice.
    work(ctx, t.n, t.x, ctx.scarlett)
    :ok = decide(ctx, t.n, t.r1, "approved", ctx.lily)
    :ok = decide(ctx, t.n, t.r2, "approved", ctx.andrew)
    assert QueueReads.task(ctx.h, t.n).task.status == "complete"
    assert Enum.count(history(ctx, t.n), &(&1.what == "answered")) == 1
  end

  test "refused past an answered question in a layer between", ctx do
    n =
      task(ctx, [
        [%{name: "X", type: "draft", assignee: ctx.a_scarlett}],
        [%{name: "Y", type: "draft", assignee: ctx.a_lily}],
        [%{name: "R", type: "review", assignee: ctx.a_andrew}]
      ])

    [x, y, r] = ["#{n}.1", "#{n}.2", "#{n}.3"]
    work(ctx, n, x, ctx.scarlett)
    :ok = Queues.take(ctx.h, n, y, ctx.lily)
    q = ask(ctx, n, y, ctx.lily)
    answer(ctx, n, q)
    :ok = Queues.finish(ctx.h, n, y, %{note: "done"}, ctx.lily)
    :ok = decide(ctx, n, r, "changes", ctx.andrew, %{return_to: x})

    assert act(ctx, n, x).status == "pending"
    assert act(ctx, n, y).status == "pending"
    assert %{status: "done", note: "yes"} = act(ctx, n, q)
  end

  test "answered beside the target", ctx do
    n =
      task(ctx, [
        [%{name: "X", type: "draft", assignee: ctx.a_scarlett}],
        [%{name: "R", type: "review", assignee: ctx.a_andrew}]
      ])

    [x, r] = ["#{n}.1", "#{n}.2"]
    :ok = Queues.take(ctx.h, n, x, ctx.scarlett)
    q = ask(ctx, n, x, ctx.scarlett)
    answer(ctx, n, q)
    :ok = Queues.finish(ctx.h, n, x, %{note: "done"}, ctx.scarlett)
    :ok = decide(ctx, n, r, "changes", ctx.andrew, %{return_to: x})

    assert act(ctx, n, x).status == "pending"
    assert %{status: "done", note: "yes"} = act(ctx, n, q)
  end

  test "the answer still reaches the work", ctx do
    t = refusing_layer(ctx, &answer(ctx, &1, &2))

    # On R1's record, where its next run reads it; nothing sent again.
    assert Enum.any?(
             history(ctx, t.n),
             &(&1.act_id == t.r1 and &1.what == "answered" and &1.note == "#{t.q}: yes")
           )

    assert q_wakes(ctx, t.n) == t.jobs
  end

  test "an open question stays open", ctx do
    t = refusing_layer(ctx, fn _n, _q -> :ok end)

    assert %{status: status, assignee: assignee} = act(ctx, t.n, t.q)
    assert status in ["pending", "active"]
    assert assignee == ctx.a_andrew
    assert q_wakes(ctx, t.n) == t.jobs

    # It waits with its layer, as any activity there does; once the work
    # is back at R1's layer it is answered, onto R1's record (sunna#157),
    # still with no second wake.
    work(ctx, t.n, t.x, ctx.scarlett)
    answer(ctx, t.n, t.q)
    assert q_wakes(ctx, t.n) == t.jobs + 1

    assert Enum.any?(
             history(ctx, t.n),
             &(&1.act_id == t.r1 and &1.what == "answered" and &1.note == "#{t.q}: yes")
           )
  end

  test "the history line", ctx do
    t = refusing_layer(ctx, &answer(ctx, &1, &2))
    rows = history(ctx, t.n)

    assert [%{note: kept}] = Enum.filter(rows, &(&1.act_id == t.r2 and &1.what == "kept"))
    assert kept == "#{t.q} answered"
    refute Enum.any?(rows, &(&1.act_id == t.q and &1.what in ["decided", "kept", "returned"]))
    assert act(ctx, t.n, t.q).note == "yes"
  end

  test "replay", ctx do
    t = refusing_layer(ctx, &answer(ctx, &1, &2))

    # A refusal recorded before #195, its returned list holding the question.
    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("task-#{ctx.h}-#{t.n}", 0, 10_000)
    events = Enum.map(recorded, & &1.data)
    before = Enum.reduce(events, %QueueTask{}, &QueueTask.apply(&2, &1))
    assert before.acts[t.q].status == "done"

    s =
      before
      |> QueueTask.apply(%E.ReviewDecided{
        actor: ctx.andrew,
        at: DateTime.utc_now(),
        id: ctx.h,
        task: t.n,
        act: t.r2,
        outcome: "changes",
        pin: nil,
        return_to: t.x,
        withhold: false,
        returned: [t.x, t.r1, t.q],
        skipped: [],
        note: "changes, before #195."
      })

    assert s.acts[t.q].status == "pending"
  end

  test "a skipped question is kept", ctx do
    t =
      refusing_layer(ctx, fn n, q -> :ok = Queues.skip(ctx.h, n, q, "Not needed.", ctx.andrew) end)

    assert %{status: "skipped", note: "Not needed."} = act(ctx, t.n, t.q)

    assert [%{note: kept}] =
             Enum.filter(history(ctx, t.n), &(&1.act_id == t.r2 and &1.what == "kept"))

    assert kept == "#{t.q} skipped"
  end

  # X in layer 1 done; layer 2 open with Y taken and Q beside Y answered.
  defp past_an_answer(ctx, layer_one) do
    n =
      task(ctx, [
        layer_one,
        [
          %{name: "Y", type: "draft", assignee: ctx.a_lily},
          %{name: "Z", type: "notes", assignee: ctx.a_lily}
        ]
      ])

    {n, "#{n}.#{length(layer_one) + 1}"}
  end

  test "reopen past an answered question", ctx do
    {n, y} = past_an_answer(ctx, [%{name: "X", type: "draft", assignee: ctx.a_scarlett}])
    x = "#{n}.1"
    work(ctx, n, x, ctx.scarlett)
    :ok = Queues.take(ctx.h, n, y, ctx.lily)
    q = ask(ctx, n, y, ctx.lily)
    answer(ctx, n, q)

    assert :ok = Queues.reopen(ctx.h, n, x, "Again.", ctx.andrew)
    assert act(ctx, n, x).status == "pending"
    assert act(ctx, n, y).status == "pending"
    assert %{status: "done", note: "yes"} = act(ctx, n, q)
  end

  test "own-layer move past an answered question", ctx do
    {n, y} =
      past_an_answer(ctx, [
        %{name: "X", type: "draft", assignee: ctx.a_scarlett},
        %{name: "W", type: "draft", assignee: ctx.a_scarlett}
      ])

    [x, w] = ["#{n}.1", "#{n}.2"]
    # X shares its layer and is not done (skipped); Q beside Y, answered.
    :ok = Queues.skip(ctx.h, n, x, "Later.", ctx.andrew)
    work(ctx, n, w, ctx.scarlett)
    :ok = Queues.take(ctx.h, n, y, ctx.lily)
    q = ask(ctx, n, y, ctx.lily)
    answer(ctx, n, q)

    assert :ok = Queues.own_layer(ctx.h, n, x, "Its own layer.", ctx.andrew)
    assert %{status: "done", note: "yes"} = act(ctx, n, q)
  end
end
