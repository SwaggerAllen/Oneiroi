defmodule Oneiroi.Sunna.QueueTriageExamplesTest do
  @moduledoc """
  The rest of sunna/queue#15's examples run through the queue's service
  and projection: filing, what triage stops, folds and the waits they
  move, owed work, the spin-off wait, marks, and a restart after an
  accept and after a fold. Each test names the examples it runs, by
  number.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(h, %{slug: "q", name: "Q"}, andrew)
    {:ok, batch} = Service.make_batch(h, "twelve", andrew)

    %{
      h: h,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_andrew: "witness:#{witness.id}",
      batch: batch
    }
  end

  @work %{conversation: "k-work", surface: "work"}

  defp layers(ctx),
    do: [
      [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
      [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: "lily:design/x"}]
    ]

  # A task already in the backlog, of hers.
  defp backlog(ctx, slug) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "q", slug: slug, title: slug, outcome: "the #{slug}", layers: layers(ctx)},
        ctx.lily
      )

    n
  end

  # 196 in the examples: hers, in the backlog, its draft taken.
  defp source(ctx, slug \\ "src") do
    n = backlog(ctx, slug)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    n
  end

  defp file(ctx, slug, attrs, actor \\ nil) do
    Sunna.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: layers(ctx)
        },
        attrs
      ),
      actor || ctx.lily
    )
  end

  # A filing from the source's draft, attached and holding it.
  defp found(ctx, s, slug, filing \\ @work) do
    {:ok, f} = file(ctx, slug, %{source: %{task: s, act: "#{s}.1"}, filing: filing})
    f
  end

  defp row(ctx, n), do: Reads.task(ctx.h, n).task

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Reads.task(ctx.h, n).layers), &(&1.act_id == id))

  defp waits(ctx, n),
    do: ctx.h |> Reads.task_waits([n]) |> Map.get(n, []) |> Enum.map(& &1.number)

  defp reason(ctx, n, on),
    do:
      ctx.h
      |> Reads.task_waits([n])
      |> Map.get(n, [])
      |> Enum.find(&(&1.number == on))
      |> Map.get(:reason)

  defp accept(ctx, n, extra \\ %{}),
    do:
      Sunna.queue_triage_accept(
        ctx.h,
        n,
        Map.merge(%{batch: ctx.batch, labels: ["bug"]}, extra),
        ctx.andrew,
        %{}
      )

  defp fold(ctx, f, s, extra \\ %{}),
    do:
      Sunna.queue_triage_fold(
        ctx.h,
        f,
        Map.merge(%{read: row(ctx, s).outcome}, extra),
        ctx.andrew,
        %{}
      )

  defp finish(ctx, n, note \\ "done"),
    do: Service.finish(ctx.h, n, "#{n}.1", %{note: note}, ctx.lily)

  # Its draft done and its review approved: complete.
  defp complete(ctx, n) do
    _ = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = finish(ctx, n)
    approve(ctx, n)
  end

  defp approve(ctx, n),
    do:
      :ok =
        Service.decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "abc1234", note: "fine"},
          ctx.andrew
        )

  defp action(ctx, name, args, actor \\ nil),
    do:
      Sunna.queue_action(
        ctx.h,
        name,
        Map.new(args, fn {k, v} -> {to_string(k), v} end),
        actor || ctx.andrew
      )

  defp named({:error, %{details: details}}), do: details[:named] || ""
  defp named(other), do: inspect(other)

  defp owed(ctx, n), do: row(ctx, n).owes |> Map.values() |> List.flatten() |> Enum.sort()

  # ---- filing ----

  test "5: a coder's filing from its step opens in triage and holds it", ctx do
    s = source(ctx)
    f = found(ctx, s, "coder", %{conversation: "k-coder", surface: "coder"})
    assert %{triage: "open", filing: %{"attached" => %{"act" => act}}} = row(ctx, f)
    assert act == "#{s}.1"
    assert act(ctx, s, "#{s}.1").held_by == [f]
  end

  test "8: a check-in's task opens outside triage", ctx do
    {:ok, n} = file(ctx, "morning", %{checkin: %{"schedule" => "morning"}, filing: @work})
    assert is_nil(row(ctx, n).triage)
  end

  # ---- what triage stops ----

  test "10, 11: a proposed batch, open, or a rule its proposed label matches, takes nothing in triage",
       ctx do
    {:ok, p} = action(ctx, "batch_preview", rule: "label = bug")
    {:ok, %{batch: rule}} = action(ctx, "batch_make", rule: "label = bug", preview: p.preview)
    {:ok, f} = file(ctx, "proposed", %{batch: ctx.batch, labels: ["bug"], filing: @work})
    {:ok, g} = file(ctx, "labelled", %{labels: ["bug"], filing: @work})
    {:ok, _} = action(ctx, "batch_open", batch: ctx.batch)

    assert %{triage: "open", batch: nil, labels: []} = row(ctx, f)
    assert %{triage: "open", batch: nil, labels: []} = row(ctx, g)
    {:ok, before} = Sunna.queue_sort_preview(ctx.h, rule)
    refute g in before.members

    assert {:ok, ^g} = Sunna.queue_triage_accept(ctx.h, g, %{}, ctx.andrew, %{})
    {:ok, later} = Sunna.queue_sort_preview(ctx.h, rule)
    assert g in later.members
  end

  # ---- the hold ----

  test "23: the source dropped ends the hold; its filing stays in triage, unattached", ctx do
    s = source(ctx)
    f = found(ctx, s, "found")
    :ok = Service.drop(ctx.h, s, "not now", ctx.andrew)

    assert %{triage: "open", filing: %{"attached" => nil}} =
             eventually(fn -> row(ctx, f) end, &(&1.filing["attached"] == nil))
  end

  # ---- fold, and the waits it moves ----

  test "34: a task waiting on a folded filing waits on its source, saying why", ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^a} = fold(ctx, a, s)
    assert waits(ctx, b) == [s]
    assert reason(ctx, b, s) =~ "##{a}, which it waited on, was folded into ##{s}"
  end

  test "35: a fold whose moved waits would close a loop is refused, naming both, and writes nothing",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^b} = accept(ctx, b)
    :ok = Service.set_task_wait(ctx.h, s, b, "needs b", ctx.lily)

    result = fold(ctx, a, s)
    assert {:error, _} = result
    assert named(result) =~ "##{s}"
    assert named(result) =~ "##{b}"
    assert %{triage: "open"} = row(ctx, a)
    assert row(ctx, s).outcome == "the src"
    assert waits(ctx, b) == [a]
  end

  test "42: a deleted batch leaves its tasks in the backlog, shown as no batch", ctx do
    {:ok, f} = file(ctx, "f", %{filing: @work})
    assert {:ok, ^f} = accept(ctx, f)
    {:ok, _} = action(ctx, "batch_delete", batch: ctx.batch, note: "gone")
    assert %{triage: "accepted", batch: nil} = row(ctx, f)
  end

  test "59: an accepted waiter moves to the source at the fold, and is free once the source completes",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    {:ok, _} = action(ctx, "batch_open", batch: ctx.batch)
    assert {:ok, ^b} = accept(ctx, b)
    assert {:ok, ^a} = fold(ctx, a, s)
    assert waits(ctx, b) == [s]

    :ok = finish(ctx, s, "with a's work")
    assert waits(ctx, b) == [s]
    approve(ctx, s)
    assert [] = eventually(fn -> waits(ctx, b) end, &(&1 == []))
  end

  test "60: a waiter still in triage at the fold waits on the source and still holds its step",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^a} = fold(ctx, a, s)
    assert waits(ctx, b) == [s]
    assert act(ctx, s, "#{s}.1").held_by == [b]
    assert {:ok, ^b} = accept(ctx, b)
    assert waits(ctx, b) == [s]
  end

  test "61: a source dropped owing folded work names it, and its waiters are released saying so",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^b} = accept(ctx, b)
    assert {:ok, ^a} = fold(ctx, a, s)
    :ok = Service.drop(ctx.h, s, "not now", ctx.andrew)

    dropped = Enum.find(Reads.task(ctx.h, s).history, &(&1.what == "dropped"))
    assert dropped.note =~ "##{a}'s folded work"
    assert dropped.note =~ "##{b}"

    assert [] = eventually(fn -> waits(ctx, b) end, &(&1 == []))
    history = eventually(fn -> Reads.task(ctx.h, b).history end, &(length(&1) > 8))
    cleared = Enum.filter(history, &(is_binary(&1.note) and &1.note =~ "folded work"))
    assert cleared != []
  end

  test "62: a folded filing's own wait becomes the source's, and its held finish is returned",
       ctx do
    s = source(ctx)
    x = backlog(ctx, "x")
    a = found(ctx, s, "a")
    :ok = Service.set_task_wait(ctx.h, a, x, "needs x", ctx.lily)
    :ok = finish(ctx, s, "drafted")
    assert %{"why" => "triage"} = act(ctx, s, "#{s}.1").held_close
    assert {:ok, ^a} = fold(ctx, a, s)
    assert waits(ctx, s) == [x]
    assert act(ctx, s, "#{s}.1").status == "active"
    assert act(ctx, s, "#{s}.1").held_close in [nil, %{}]
    complete(ctx, x)
    assert [] = eventually(fn -> waits(ctx, s) end, &(&1 == []))
  end

  test "64: a review's filing that waits, folded: the review sends back at once, and the work waits",
       ctx do
    s = source(ctx)
    x = backlog(ctx, "x")
    :ok = finish(ctx, s, "drafted")
    {:ok, r} = file(ctx, "r", %{source: %{task: s, act: "#{s}.2"}, filing: @work}, ctx.andrew)
    :ok = Service.set_task_wait(ctx.h, r, x, "needs x", ctx.andrew)
    assert {:ok, ^r} = fold(ctx, r, s, %{owing: "#{s}.1"})
    assert waits(ctx, s) == [x]
    :ok = Service.decide(ctx.h, s, "#{s}.2", %{outcome: "changes", note: "do r"}, ctx.andrew)
    assert act(ctx, s, "#{s}.1").status in ["pending", "ready"]
    assert waits(ctx, s) == [x]
  end

  test "65: siblings waiting on each other, both folded, in either order: the source owes both and waits on neither",
       ctx do
    for order <- [:waiter_first, :waited_first] do
      tag = if order == :waiter_first, do: "one", else: "two"
      s = source(ctx, "src-#{tag}")
      a = found(ctx, s, "a-#{tag}")
      b = found(ctx, s, "b-#{tag}")
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)

      if order == :waiter_first do
        assert {:ok, ^b} = fold(ctx, b, s)
        assert waits(ctx, s) == [a]
        assert {:ok, ^a} = fold(ctx, a, s)
      else
        assert {:ok, ^a} = fold(ctx, a, s)
        assert {:ok, ^b} = fold(ctx, b, s)
      end

      assert waits(ctx, s) == []
      assert owed(ctx, s) == Enum.sort([a, b])
    end
  end

  test "66: a sibling accepted, the other folded: the owing step can't finish until it is done",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^a} = accept(ctx, a)
    assert {:ok, ^b} = fold(ctx, b, s)
    assert waits(ctx, s) == [a]
    result = finish(ctx, s)
    assert {:error, %{kind: :sunna_queue_owed_work}} = result
    assert named(result) =~ "##{a}"
  end

  test "67: a fold that would make the source wait round a loop is refused; accepting still works",
       ctx do
    s = source(ctx)
    x = backlog(ctx, "x")
    :ok = Service.set_task_wait(ctx.h, x, s, "after s", ctx.lily)
    a = found(ctx, s, "a")
    :ok = Service.set_task_wait(ctx.h, a, x, "needs x", ctx.lily)
    result = fold(ctx, a, s)
    assert {:error, _} = result
    assert named(result) =~ "##{s}"
    assert named(result) =~ "##{x}"
    assert {:ok, ^a} = accept(ctx, a)
  end

  test "69: a source already waiting keeps one wait, which gains the folded reason and stops the finish",
       ctx do
    s = source(ctx)
    x = backlog(ctx, "x")
    :ok = Service.set_task_wait(ctx.h, s, x, "s needs x", ctx.lily)
    a = found(ctx, s, "a")
    :ok = Service.set_task_wait(ctx.h, a, x, "a needs x", ctx.lily)
    assert {:ok, ^a} = fold(ctx, a, s)
    assert waits(ctx, s) == [x]
    assert reason(ctx, s, x) =~ "s needs x"
    assert reason(ctx, s, x) =~ "a needs x"
    assert {:error, %{kind: :sunna_queue_owed_work}} = finish(ctx, s)
  end

  test "71: two folds needing one wait share it, and its removal ends it for both", ctx do
    s = source(ctx)
    x = backlog(ctx, "x")
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, a, x, "a needs x", ctx.lily)
    :ok = Service.set_task_wait(ctx.h, b, x, "b needs x", ctx.lily)
    assert {:ok, ^a} = fold(ctx, a, s)
    assert {:ok, ^b} = fold(ctx, b, s)
    assert waits(ctx, s) == [x]
    assert {:error, %{kind: :sunna_queue_owed_work}} = finish(ctx, s)
    :ok = Service.clear_task_wait(ctx.h, s, x, "not needed after all", ctx.lily)
    assert :ok = finish(ctx, s)
  end

  test "30, 31: a review's filing folded: the review stays open, and its step is told the line and the outcome",
       ctx do
    {:ok, s} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "src",
          title: "src",
          outcome: "the src",
          layers: [
            [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
            [
              %{
                name: "Peer review",
                type: "review",
                assignee: "resident:#{ctx.scarlett.id}",
                artifact: "lily:design/x"
              }
            ]
          ]
        },
        ctx.lily
      )

    :ok = Service.take(ctx.h, s, "#{s}.1", ctx.lily)
    :ok = finish(ctx, s, "drafted")
    :ok = Service.take(ctx.h, s, "#{s}.2", ctx.scarlett)

    {:ok, r} =
      file(ctx, "r", %{source: %{task: s, act: "#{s}.2"}, filing: @work}, ctx.scarlett)

    assert {:ok, ^r} = fold(ctx, r, s, %{owing: "#{s}.1"})
    assert owed(ctx, s) == [r]
    assert act(ctx, s, "#{s}.2").status == "active"

    args = %{"step" => "folded", "task" => s}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    [job] = all_enqueued(worker: TaskSessionWorker, args: args)
    :ok = perform_job(TaskSessionWorker, job.args)

    [post] =
      all_enqueued(
        worker: Oneiroi.Sunna.Wakes.TaskPostWorker,
        args: %{"task" => s, "about" => %{"act" => "#{s}.2"}}
      )

    assert post.args["recipient"] =~ ctx.scarlett.id
    assert post.args["about"]["line"] =~ "so step #{s}.1 owes its work"
    assert post.args["about"]["line"] =~ "the outcome now ends"
  end

  # ---- the spin-off wait ----

  defp spun(ctx, s, slug),
    do: found(ctx, s, slug, Map.put(@work, :source_waits, true))

  test "73: said at filing, the source waits on its spin-off through the accept until it is done",
       ctx do
    s = source(ctx)
    f = spun(ctx, s, "f")
    assert waits(ctx, s) == [f]
    :ok = finish(ctx, s, "drafted")
    {:ok, _} = action(ctx, "batch_open", batch: ctx.batch)
    assert {:ok, ^f} = accept(ctx, f, %{source_waits: true})
    assert act(ctx, s, "#{s}.1").status == "done"
    assert waits(ctx, s) == [f]
    complete(ctx, f)
    assert [] = eventually(fn -> waits(ctx, s) end, &(&1 == []))
  end

  test "74: a step that can't go on without its spin-off rests until the wait clears", ctx do
    s = source(ctx)
    f = spun(ctx, s, "f")
    assert {:ok, :rested} = Service.rest_step(ctx.h, s, "#{s}.1", "run-1")
    assert %DateTime{} = act(ctx, s, "#{s}.1").rested_at
    assert {:ok, ^f} = accept(ctx, f, %{source_waits: true})
    assert %DateTime{} = act(ctx, s, "#{s}.1").rested_at
    complete(ctx, f)
    assert nil == eventually(fn -> act(ctx, s, "#{s}.1").rested_at end, &is_nil/1)
  end

  test "75, 76: the box ticked at the accept lands with it; cleared with a note, the source goes on",
       ctx do
    s = source(ctx)
    f = found(ctx, s, "f")
    :ok = finish(ctx, s, "drafted")
    assert {:ok, ^f} = accept(ctx, f, %{source_waits: true})
    assert waits(ctx, s) == [f]
    assert act(ctx, s, "#{s}.1").status == "done"

    t = source(ctx, "t")
    g = spun(ctx, t, "g")
    :ok = finish(ctx, t, "drafted")
    assert {:error, _} = accept(ctx, g, %{source_waits: false})
    assert {:ok, ^g} = accept(ctx, g, %{source_waits: false, note: "it can follow"})
    assert waits(ctx, t) == []
    assert act(ctx, t, "#{t}.1").status == "done"
  end

  test "77: a spin-off folded or dropped ends the wait, and the source's step is told", ctx do
    s = source(ctx)
    f = spun(ctx, s, "f")
    assert {:ok, ^f} = fold(ctx, f, s)
    assert waits(ctx, s) == []
    assert owed(ctx, s) == [f]
    assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "folded", "task" => s}], 5_000)

    t = source(ctx, "t")
    g = spun(ctx, t, "g")
    assert {:ok, :rested} = Service.rest_step(ctx.h, t, "#{t}.1", "run-1")
    assert {:ok, ^g} = Sunna.queue_triage_drop(ctx.h, g, "not needed", ctx.andrew, %{})
    assert [] = eventually(fn -> waits(ctx, t) end, &(&1 == []))
    assert nil == eventually(fn -> act(ctx, t, "#{t}.1").rested_at end, &is_nil/1)

    assert_enqueued(
      [worker: TaskSessionWorker, args: %{"step" => "unpaused", "task" => t}],
      5_000
    )
  end

  test "81: a source and its spin-off cannot wait on each other", ctx do
    s = source(ctx)
    f = found(ctx, s, "f")
    :ok = Service.set_task_wait(ctx.h, f, s, "after its source", ctx.lily)

    assert {:error, %{site: :sunna_queue_wait_cycle, details: details}} =
             Service.set_task_wait(ctx.h, s, f, "needs f", ctx.lily)

    assert %{task: ^s, on: ^f} = details[:shown]
  end

  test "82: a source set waiting on an unattached filing holds no step, and its steps wait",
       ctx do
    s = source(ctx)
    :ok = finish(ctx, s, "drafted")
    {:ok, f} = file(ctx, "late", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    assert %{filing: %{"attached" => nil}} = row(ctx, f)
    assert :ok = Service.set_task_wait(ctx.h, s, f, "needs it", ctx.lily)
    assert act(ctx, s, "#{s}.2").held_by == []
    assert waits(ctx, s) == [f]
  end

  # ---- marks ----

  test "85: a mark on a filing ends without folding it; fold back is no answer", ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    {:ok, _} = action(ctx, "mark", task: a, question: "Does this belong in its source?")

    assert {:error, _} =
             action(ctx, "mark_answer", task: a, answer: "fold_back", note: "fold it")

    {:ok, _} = action(ctx, "mark_answer", task: a, answer: "proceed", note: "recommend the fold")
    assert %{triage: "open"} = row(ctx, a)
    assert act(ctx, s, "#{s}.1").held_by == [a]
    assert {:ok, ^a} = fold(ctx, a, s)
  end

  test "86: a marked source refuses the fold until its mark ends; accept and drop still work",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    {:ok, _} = action(ctx, "mark", task: s, question: "Still wanted?")
    assert {:error, _} = fold(ctx, a, s)
    assert {:ok, ^a} = accept(ctx, a)
    assert {:ok, ^b} = Sunna.queue_triage_drop(ctx.h, b, "a duplicate", ctx.andrew, %{})
  end

  # ---- restarts ----

  test "restart: after an accept and after a fold, the task's state reads back from its events",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    assert {:ok, ^a} = accept(ctx, a)
    assert {:ok, ^b} = fold(ctx, b, s)

    # Each task's aggregate stopped, so the next command reads its stream
    # again (and its snapshot): the state rebuilt is the state it had.
    for n <- [s, a, b] do
      live = Aggregate.aggregate_state(Oneiroi.Commanded, QueueTask, "task-#{ctx.h}-#{n}")
      :ok = Aggregate.shutdown(Oneiroi.Commanded, QueueTask, "task-#{ctx.h}-#{n}")
      assert Aggregate.aggregate_state(Oneiroi.Commanded, QueueTask, "task-#{ctx.h}-#{n}") == live
    end

    assert {:error, %{kind: :sunna_queue_triage_decided}} = accept(ctx, a)
    assert {:error, %{kind: :sunna_queue_triage_decided}} = fold(ctx, b, s)
    assert :ok = Service.take(ctx.h, a, "#{a}.1", ctx.lily)
    assert owed(ctx, s) == [b]
    assert :ok = finish(ctx, s, "with b's work")
    assert owed(ctx, s) == []
  end
end
