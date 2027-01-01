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
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.MergePass.AutoMerge
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Queue.TriageSort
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
      lily_id: lily.id,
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

  # Whether n's wait on `on` is a spin-off wait (sunna/queue#11).
  defp kind(ctx, n, on),
    do:
      ctx.h
      |> Reads.task_waits([n])
      |> Map.get(n, [])
      |> Enum.find(&(&1.number == on))
      |> Map.get(:spin_off)

  defp folded_lines(ctx, s, f),
    do:
      Enum.count(
        Reads.task(ctx.h, s).history,
        &(&1.what == "folded" and &1.outcome == to_string(f))
      )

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
    # A moved waiter keeps its kind: b's wait on a was ordinary.
    assert kind(ctx, b, s) == false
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
    assert kind(ctx, b, s) == false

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
    assert kind(ctx, b, s) == false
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
        # b's wait on its sibling a, still in triage, is a spin-off wait
        # on the source: a names s as its source.
        assert kind(ctx, s, a) == true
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

  # sunna/queue#22 and #44: the owed work is a reason in the review's
  # list and its hold on the document screen, in the route's own words.
  test "owed folded work holds the review's approval and waiver in the list and the review read, as the route refuses them",
       ctx do
    s = source(ctx)
    :ok = finish(ctx, s)
    r = "#{s}.2"
    :ok = Service.take(ctx.h, s, r, ctx.andrew)
    {:ok, a} = file(ctx, "a", %{source: %{task: s, act: r}, filing: @work})
    assert {:ok, ^a} = fold(ctx, a, s, %{owing: "#{s}.1"})
    assert owed(ctx, s) == [a]

    refused =
      Service.decide(
        ctx.h,
        s,
        r,
        %{outcome: "approved", note: "fine", pin: "abc1234"},
        ctx.andrew
      )

    assert {:error, %{kind: :sunna_queue_owed_work} = e} = refused
    words = Sunna.queue_refusal_words(e)

    steps = Sunna.queue_actions(ctx.h, s, ctx.andrew).steps[r]

    for name <- ~w(approve waive) do
      assert %{enabled: false, reasons: reasons} = Enum.find(steps, &(&1.action == name)), name
      assert Enum.any?(reasons, &(&1.kind == "sunna_queue_owed_work")), name
    end

    assert words in Enum.map(Enum.find(steps, &(&1.action == "approve")).reasons, & &1.words)

    {:ok, read} = Sunna.queue_review_read(ctx.h, s, r, ctx.a_andrew)
    controls = Sunna.queue_review_controls(read, "abc1234")
    assert %{kind: "owed_before", words: ^words} = controls.approve
    assert controls.waive.kind == "owed_before"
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
    before = row(ctx, g)

    assert {:error, %{site: :sunna_desk_clear_note}} =
             accept(ctx, g, %{source_waits: false, template: "spot-fix"})

    # Refused, the accept changed nothing: template, labels, batch,
    # triage, waits.
    after_refusal = row(ctx, g)

    for field <- [:template, :labels, :batch, :triage, :layer],
        do: assert(Map.get(after_refusal, field) == Map.get(before, field), "#{field} changed")

    assert waits(ctx, t) == [g]
    assert kind(ctx, t, g) == true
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
    # Its kind is the relation's: f names s as its source.
    assert kind(ctx, s, f) == true
    bell = Enum.filter(Sunna.queue_triage_list(ctx.h).open, &(&1.number == f))
    assert [%{source_waits: true, attached: nil}] = bell
  end

  test "3 (sunna/queue#11): a wait set with the task-wait move on a task's own spin-off is a spin-off wait",
       ctx do
    s = source(ctx)
    :ok = finish(ctx, s, "drafted")
    {:ok, f} = file(ctx, "late", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    :ok = Service.set_task_wait(ctx.h, s, f, "needs it", ctx.lily)
    assert kind(ctx, s, f) == true

    # Both merge routes read it.
    assert AutoMerge.spin_offs(ctx.h, s) == [f]

    # The bell rings once, for the unattached filing its source waits on.
    assert 1 ==
             Enum.count(
               Sunna.queue_triage_list(ctx.h).open,
               &(&1.number == f and &1.source_waits)
             )

    # The task's end waits: the last review's approval is held.
    approve(ctx, s)
    assert %{status: "open"} = row(ctx, s)
    assert %{held_close: %{}} = act(ctx, s, "#{s}.2")

    # A step rests on it, in a second task waiting on its own spin-off.
    t = source(ctx, "t")
    {:ok, g} = file(ctx, "g", %{source: %{task: t, act: "#{t}.1"}, filing: @work})

    {:ok, _} =
      Sunna.queue_triage_accept(ctx.h, g, %{batch: ctx.batch, labels: ["bug"]}, ctx.andrew, %{})

    :ok = Service.set_task_wait(ctx.h, t, g, "can't go on without it", ctx.lily)
    assert kind(ctx, t, g) == true
    assert {:ok, :rested} = Service.rest_step(ctx.h, t, "#{t}.1", "run-1")

    # An ordinary wait stays ordinary.
    u = backlog(ctx, "u")
    :ok = Service.set_task_wait(ctx.h, u, g, "after it", ctx.lily)
    assert kind(ctx, u, g) == false
  end

  # ---- a filing closed outside the triage buttons ----

  test "43 (sunna/queue#6, #7): her own drop or archive, or a witness's drop, releases the hold; the held finish is taken",
       ctx do
    for {how, closer, close} <- [
          {"withdrawn", :lily, :drop},
          {"withdrawn", :lily, :archive},
          {"dropped", :andrew, :drop}
        ] do
      tag = "#{closer}-#{close}"
      s = source(ctx, "src-#{tag}")
      f = found(ctx, s, "f-#{tag}")
      :ok = finish(ctx, s, "drafted")
      assert %{status: "active", held_close: %{}} = act(ctx, s, "#{s}.1")

      :ok = apply(Service, close, [ctx.h, f, "not needed", Map.fetch!(ctx, closer)])

      assert %{triage: ^how} = row(ctx, f)
      assert %{held_by: [], status: "done", held_close: nil} = act(ctx, s, "#{s}.1")
    end
  end

  test "2 (sunna/questions#5): a mark answered drop ends the filing's triage and releases the hold",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    {:ok, _} = action(ctx, "mark", task: a, question: "Is this needed at all?")
    {:ok, _} = action(ctx, "mark_answer", task: a, answer: "drop", note: "not needed")
    assert %{triage: "dropped", status: "dropped"} = row(ctx, a)
    assert act(ctx, s, "#{s}.1").held_by == []
    assert act(ctx, s, "#{s}.1").status == "active"
  end

  test "7 (sunna/queue#7): the step's holder withdraws its waiting finish; no one else may",
       ctx do
    s = source(ctx)
    f = found(ctx, s, "f")
    :ok = finish(ctx, s, "drafted")
    assert %{held_close: %{}} = act(ctx, s, "#{s}.1")

    assert {:error, %{site: :sunna_triage_not_yours}} =
             Sunna.queue_withdraw_held_close(ctx.h, s, "#{s}.1", "not mine", ctx.scarlett)

    assert :ok = Sunna.queue_withdraw_held_close(ctx.h, s, "#{s}.1", "more to do", ctx.lily)
    assert %{held_close: nil, status: "active", held_by: [^f]} = act(ctx, s, "#{s}.1")

    # Released later, nothing is taken up: the step stays active.
    assert {:ok, ^f} = accept(ctx, f)
    assert %{held_close: nil, status: "active", held_by: []} = act(ctx, s, "#{s}.1")
  end

  # ---- a fold stopped partway ----

  # The fold's first write alone, as a stop after it leaves it.
  defp fold_in(ctx, s, f),
    do:
      {:ok, _} =
        Moves.dispatch_move(%C.FoldIn{
          id: ctx.h,
          at: Clock.now(),
          actor: ctx.andrew,
          task: s,
          filing: f,
          act: "#{s}.1",
          owing: nil,
          line: "folded ##{f}",
          read: row(ctx, s).outcome,
          waits: [],
          waits_in: Reads.waits(ctx.h),
          note: "folded"
        })

  test "5 (sunna/queue#9): a fold stopped after each write reads as folding, takes no other decision, and is finished at boot",
       ctx do
    for stop <- [:fold_in, :waiters, :decided] do
      tag = stop |> to_string() |> String.replace("_", "-")
      s = source(ctx, "src-#{tag}")
      a = found(ctx, s, "a-#{tag}")
      b = found(ctx, s, "b-#{tag}")
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
      fold_in(ctx, s, a)

      if stop in [:waiters, :decided] do
        :ok = Service.set_task_wait(ctx.h, b, s, "##{a} folded", ctx.lily)
      end

      if stop == :decided do
        {:ok, _} =
          Moves.dispatch_move(%C.DecideTriage{
            id: ctx.h,
            at: Clock.now(),
            actor: ctx.andrew,
            task: a,
            what: "folded",
            fold: %{source: s, act: "#{s}.1"},
            note: "folded"
          })
      end

      if stop != :decided do
        # Meanwhile: no other decision, and no waiter released.
        for refused <- [
              accept(ctx, a),
              fold(ctx, a, s),
              Sunna.queue_triage_drop(ctx.h, a, "no", ctx.andrew, %{}),
              Service.drop(ctx.h, a, "no", ctx.lily),
              Service.archive(ctx.h, a, "no", ctx.andrew)
            ],
            do: assert({:error, %{site: :sunna_desk_folding}} = refused)

        assert %{folding: ^s, actions: %{accept: "folding into #" <> _}} =
                 Enum.find(Sunna.queue_triage_list(ctx.h).open, &(&1.number == a))

        {:ok, _} = action(ctx, "mark", task: a, question: "Still needed?")

        assert {:error, %{site: :sunna_desk_folding}} =
                 action(ctx, "mark_answer", task: a, answer: "drop", note: "no")

        {:ok, _} = action(ctx, "mark_withdraw", task: a, reason: "never mind")
        assert a in waits(ctx, b)
        assert act(ctx, s, "#{s}.1").held_by == [a, b]
      end

      # The boot's job finishes it, and a repeat changes nothing.
      :ok = TriageSort.run(%{})
      :ok = TriageSort.run(%{})

      assert %{triage: "folded"} = row(ctx, a)
      assert waits(ctx, b) == [s]
      assert act(ctx, s, "#{s}.1").held_by == [b]
      assert owed(ctx, s) == [a]
      assert folded_lines(ctx, s, a) == 1
    end
  end

  # ---- a held approval checked against its head on every path (sunna/queue#7) ----

  # A source whose review names a pull request, its draft done and its
  # review taken: 196 with its review held for a filing from it.
  defp pr_source(ctx, slug, pr) do
    pull = "https://github.com/SwaggerAllen/Oneiroi/pull/#{pr}"

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "the #{slug}",
          layers: [
            [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
            [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: pull}]
          ]
        },
        ctx.lily
      )

    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = finish(ctx, n, "drafted")
    :ok = Service.take(ctx.h, n, "#{n}.2", ctx.andrew)
    n
  end

  defp pull_head(pr, sha),
    do: Pulls.put(pr, %{"number" => pr, "head" => %{"sha" => sha}}, [])

  defp approve_at(ctx, n, sha),
    do:
      :ok =
        Service.decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: sha, head: sha, note: "fine"},
          ctx.andrew
        )

  # Approved at aaaa1111 while a filing from it holds it, the head then
  # moved to bbbb2222.
  defp held_then_moved(ctx, slug, pr) do
    pull_head(pr, "aaaa1111")
    s = pr_source(ctx, "src-" <> slug, pr)
    {:ok, f} = file(ctx, "f-" <> slug, %{source: %{task: s, act: "#{s}.2"}, filing: @work})
    approve_at(ctx, s, "aaaa1111")
    assert %{held_close: %{"why" => "triage"}} = act(ctx, s, "#{s}.2")
    pull_head(pr, "bbbb2222")
    {s, f}
  end

  defp returned_note(ctx, s) do
    Enum.find_value(Reads.task(ctx.h, s).history, fn
      %{what: "held close returned", note: note} -> note
      _ -> nil
    end)
  end

  defp assert_returned(ctx, s, words) do
    assert %{held_close: nil} = act(ctx, s, "#{s}.2")
    refute act(ctx, s, "#{s}.2").status == "done"
    assert %{status: "open"} = row(ctx, s)
    assert returned_note(ctx, s) =~ words
  end

  test "29, 21 (sunna/queue#7): an ordinary drop and a mark answered drop check the held approval against the head now",
       ctx do
    on_exit(fn -> Pulls.clear() end)

    {s, f} = held_then_moved(ctx, "drop", 901)
    :ok = Service.drop(ctx.h, f, "not needed", ctx.andrew)
    assert %{triage: "dropped"} = row(ctx, f)
    assert_returned(ctx, s, "the head having moved to bbbb2222")

    {s, f} = held_then_moved(ctx, "mark", 902)
    {:ok, _} = action(ctx, "mark", task: f, question: "Is this needed at all?")
    {:ok, _} = action(ctx, "mark_answer", task: f, answer: "drop", note: "not needed")
    assert %{triage: "dropped"} = row(ctx, f)
    assert_returned(ctx, s, "the head having moved to bbbb2222")

    # Unmoved, the approval takes effect as it was decided.
    pull_head(903, "cccc3333")
    s = pr_source(ctx, "src-still", 903)
    {:ok, f} = file(ctx, "f-still", %{source: %{task: s, act: "#{s}.2"}, filing: @work})
    approve_at(ctx, s, "cccc3333")
    :ok = Service.drop(ctx.h, f, "not needed", ctx.andrew)
    assert %{held_close: nil, status: "done"} = act(ctx, s, "#{s}.2")
  end

  test "29 (sunna/queue#7): the boot's release of a decided filing checks the held approval against the head",
       ctx do
    on_exit(fn -> Pulls.clear() end)
    {s, f} = held_then_moved(ctx, "boot", 904)

    # Decided, and stopped before its release.
    {:ok, _} =
      Moves.dispatch_move(%C.DecideTriage{
        id: ctx.h,
        at: Clock.now(),
        actor: ctx.andrew,
        task: f,
        what: "dropped",
        note: "not needed"
      })

    assert act(ctx, s, "#{s}.2").held_by == [f]
    :ok = TriageSort.run(%{})
    assert act(ctx, s, "#{s}.2").held_by == []
    assert_returned(ctx, s, "the head having moved to bbbb2222")
  end

  test "80, 29 (sunna/queue#7, #11): a spin-off wait cleared on a task's last review, by the release or by hand, checks the approval against the head; the task does not complete",
       ctx do
    on_exit(fn -> Pulls.clear() end)

    for {how, pr} <- [{:done, 905}, {:removed, 906}] do
      tag = to_string(how)
      pull_head(pr, "aaaa1111")
      s = pr_source(ctx, "src-" <> tag, pr)
      {:ok, f} = file(ctx, "f-" <> tag, %{source: %{task: s, act: "#{s}.1"}, filing: @work})
      {:ok, ^f} = accept(ctx, f)
      :ok = Service.set_task_wait(ctx.h, s, f, "needs it", ctx.lily)
      assert kind(ctx, s, f) == true
      approve_at(ctx, s, "aaaa1111")
      # Every wait holds alike, its close held as a wait's (sunna/queue#55).
      assert %{held_close: %{"why" => "wait"}} = act(ctx, s, "#{s}.2")
      pull_head(pr, "bbbb2222")

      case how do
        :done -> complete(ctx, f)
        :removed -> :ok = Service.clear_task_wait(ctx.h, s, f, "not needed", ctx.lily)
      end

      assert [] = eventually(fn -> waits(ctx, s) end, &(&1 == []))
      assert_returned(ctx, s, "the head having moved to bbbb2222")
    end
  end

  test "29 (sunna/queue#7): a head that can't be read returns the held approval, saying why",
       ctx do
    on_exit(fn -> Pulls.clear() end)
    {s, f} = held_then_moved(ctx, "unread", 907)
    Pulls.fail(907, :timeout)
    :ok = Service.drop(ctx.h, f, "not needed", ctx.andrew)
    assert_returned(ctx, s, "could not be checked")
    assert returned_note(ctx, s) =~ "not being readable"
  end

  test "29 (sunna/queue#7): a clearing that read no head leaves the approval held; the boot reads it and returns it",
       ctx do
    on_exit(fn -> Pulls.clear() end)
    pull_head(908, "aaaa1111")
    s = pr_source(ctx, "src-noread", 908)
    {:ok, f} = file(ctx, "f-noread", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    {:ok, ^f} = accept(ctx, f)
    :ok = Service.set_task_wait(ctx.h, s, f, "needs it", ctx.lily)
    approve_at(ctx, s, "aaaa1111")
    pull_head(908, "bbbb2222")

    {:ok, _} =
      Moves.dispatch_move(%C.ClearTaskWait{
        id: ctx.h,
        at: Clock.now(),
        actor: ctx.andrew,
        task: s,
        on: f,
        how: "removed",
        note: "no head read"
      })

    assert %{held_close: %{}} = act(ctx, s, "#{s}.2")
    assert %{status: "open"} = row(ctx, s)
    :ok = TriageSort.run(%{})
    assert_returned(ctx, s, "the head having moved to bbbb2222")
  end

  test "21, 29 (sunna/queue#7): a held approval given with a short pin is the same revision as the full head; it takes effect unmoved and is returned moved",
       ctx do
    on_exit(fn -> Pulls.clear() end)
    full = "aaaa1111cccc2222dddd3333eeee4444ffff5555"

    for {tag, pr, moved_to} <- [{"short-still", 911, nil}, {"short-moved", 912, "bbbb2222"}] do
      pull_head(pr, full)
      s = pr_source(ctx, "src-" <> tag, pr)
      {:ok, f} = file(ctx, "f-" <> tag, %{source: %{task: s, act: "#{s}.2"}, filing: @work})

      :ok =
        Service.decide(
          ctx.h,
          s,
          "#{s}.2",
          %{outcome: "approved", pin: "aaaa111", head: full, note: "fine"},
          ctx.andrew
        )

      assert %{held_close: %{"why" => "triage"}} = act(ctx, s, "#{s}.2")
      if moved_to, do: pull_head(pr, moved_to)
      {:ok, ^f} = accept(ctx, f)

      case moved_to do
        nil ->
          assert %{held_close: nil, status: "done"} = act(ctx, s, "#{s}.2")
          refute returned_note(ctx, s)

        sha ->
          assert_returned(ctx, s, "the head having moved to #{sha}")
      end
    end
  end

  test "80, 29 (sunna/queue#7, #11): a close taken up that completes its task frees the next held close in the same move",
       ctx do
    on_exit(fn -> Pulls.clear() end)
    pull_head(921, "aaaa1111")
    pull_head(922, "aaaa1111")
    pull = "https://github.com/SwaggerAllen/Oneiroi/pull/922"

    # c waits on its spin-off a; a waits on its own spin-off b.
    c = pr_source(ctx, "src-chain", 921)

    {:ok, a} =
      file(ctx, "a-chain", %{
        source: %{task: c, act: "#{c}.1"},
        filing: @work,
        layers: [
          [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
          [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: pull}]
        ]
      })

    {:ok, ^a} = accept(ctx, a)
    :ok = Service.take(ctx.h, a, "#{a}.1", ctx.lily)
    :ok = finish(ctx, a, "drafted")
    :ok = Service.take(ctx.h, a, "#{a}.2", ctx.andrew)
    {:ok, b} = file(ctx, "b-chain", %{source: %{task: a, act: "#{a}.1"}, filing: @work})
    {:ok, ^b} = accept(ctx, b)
    :ok = Service.set_task_wait(ctx.h, a, b, "needs it", ctx.lily)
    :ok = Service.set_task_wait(ctx.h, c, a, "needs it", ctx.lily)
    approve_at(ctx, c, "aaaa1111")
    approve_at(ctx, a, "aaaa1111")
    assert %{held_close: %{"why" => "wait"}} = act(ctx, c, "#{c}.2")
    assert %{held_close: %{"why" => "wait"}} = act(ctx, a, "#{a}.2")

    # b completes: a's close is taken up and a completes, which frees c's.
    complete(ctx, b)

    assert %{status: "done"} =
             eventually(fn -> act(ctx, a, "#{a}.2") end, &(&1.status == "done"))

    assert [] = eventually(fn -> waits(ctx, c) end, &(&1 == []))

    assert %{held_close: nil, status: "done"} =
             eventually(fn -> act(ctx, c, "#{c}.2") end, &(&1.status == "done"))
  end

  # ---- a filing that is a source itself (sunna/queue#7, #9) ----

  # f filed from s's draft and in triage; g filed from f's draft,
  # attached to f; h filed from f's draft and left mid-fold into f.
  defp nested(ctx, tag) do
    s = source(ctx, "src-" <> tag)
    f = found(ctx, s, "f-" <> tag)
    g = found(ctx, f, "g-" <> tag)
    k = found(ctx, f, "k-" <> tag)
    assert %{triage: "open", filing: %{"attached" => %{"task" => ^f}}} = row(ctx, g)
    fold_in(ctx, f, k)
    {s, f, g, k}
  end

  defp assert_released_children(ctx, f, g, k) do
    assert %{triage: "open", filing: %{"attached" => nil} = filing} =
             eventually(fn -> row(ctx, g) end, &(&1.filing["attached"] == nil))

    assert filing["named"] =~ "its source ##{f} was"
    assert %{triage: "folded"} = row(ctx, k)
    assert folded_lines(ctx, f, k) == 1
  end

  test "23, 5 (sunna/queue#7, #9): a filing dropped from triage unattaches its own filings and finishes a fold into it first",
       ctx do
    {_s, f, g, k} = nested(ctx, "drop")
    assert {:ok, ^f} = Sunna.queue_triage_drop(ctx.h, f, "not needed", ctx.andrew, %{})
    assert %{triage: "dropped"} = row(ctx, f)
    assert_released_children(ctx, f, g, k)
  end

  test "23, 5 (sunna/queue#7, #9): a filing folded into its source unattaches its own filings and finishes a fold into it first",
       ctx do
    {s, f, g, k} = nested(ctx, "fold")
    assert {:ok, ^f} = fold(ctx, f, s)
    assert %{triage: "folded"} = row(ctx, f)
    assert_released_children(ctx, f, g, k)
  end

  # ---- a fold stopped partway, its source then closed (sunna/queue#9) ----

  test "5, 7 (sunna/queue#7, #9): a fold stopped after its first write is finished as its source is dropped, archived, dropped by a mark's answer or dropped settled at an expiry, and its other filings are unattached",
       ctx do
    for close <- [:drop, :archive, :mark, :settled] do
      tag = to_string(close)
      s = source(ctx, "src-" <> tag)
      a = found(ctx, s, "a-" <> tag)
      b = found(ctx, s, "b-" <> tag)
      fold_in(ctx, s, a)

      case close do
        :drop ->
          :ok = Service.drop(ctx.h, s, "not now", ctx.andrew)

        # The settled drop, the path a schedule's next claim takes for the
        # last occurrence's task (sunna/checkins#5, sunna/queue#37).
        :settled ->
          :ok = Sunna.drop_settled(ctx.h, s, ctx.andrew, "Expired at claim")

        :archive ->
          :ok = Service.archive(ctx.h, s, "not now", ctx.andrew)

        :mark ->
          {:ok, _} = action(ctx, "mark", task: s, question: "Still wanted?")
          {:ok, _} = action(ctx, "mark_answer", task: s, answer: "drop", note: "not now")
      end

      assert %{status: "dropped"} = row(ctx, s)
      assert %{triage: "folded"} = row(ctx, a)
      assert folded_lines(ctx, s, a) == 1
      # Its other filing stays in triage, unattached (sunna/queue#7).
      assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, b)

      # The boot's job finds nothing left.
      :ok = TriageSort.run(%{})
      assert %{triage: "folded"} = row(ctx, a)
      assert folded_lines(ctx, s, a) == 1
    end
  end

  test "5 (sunna/queue#9): a filing left folding into a source closed before this build is finished at boot",
       ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    fold_in(ctx, s, a)

    # Closed as before: the source dropped, its filing unattached.
    {:ok, _} =
      Moves.dispatch_move(%C.DropTask{
        id: ctx.h,
        at: Clock.now(),
        actor: ctx.andrew,
        task: s,
        note: "not now"
      })

    {:ok, _} =
      Moves.dispatch_move(%C.UnattachFiling{
        id: ctx.h,
        at: Clock.now(),
        actor: ctx.andrew,
        task: a,
        note: "its source was dropped"
      })

    assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, a)
    assert {:error, %{site: :sunna_desk_folding}} = accept(ctx, a)
    :ok = TriageSort.run(%{})
    assert %{triage: "folded"} = row(ctx, a)
  end

  # ---- triage meets the activity plugins (T150) ----

  @plugins Actor.new(:job, "plugins")

  defp nothing_skip(ctx, n, acts),
    do:
      Moves.dispatch_move(%C.SkipNothingToDo{
        id: ctx.h,
        at: Clock.now(),
        actor: @plugins,
        task: n,
        skips: for(a <- acts, do: %{"act" => a, "words" => "nothing today"}),
        note: "Nothing to do"
      })

  test "7, 9 (sunna/queue#7, #10, #35): the platform's nothing-to-do skip skips no step a filing holds, none owing folded work, and nothing of a task in triage",
       ctx do
    s = source(ctx)
    f = found(ctx, s, "f")

    assert {:error, %{site: :sunna_triage_step_held_2}} = nothing_skip(ctx, s, ["#{s}.1"])
    assert %{status: "active", held_by: [^f]} = act(ctx, s, "#{s}.1")

    assert {:error, %{kind: :sunna_queue_in_triage}} = nothing_skip(ctx, f, ["#{f}.1"])
    assert act(ctx, f, "#{f}.1").status == "pending"

    # Folded, the step owes its work: still never skipped.
    assert {:ok, ^f} = fold(ctx, f, s)
    assert owed(ctx, s) == [f]
    assert {:error, %{site: :sunna_triage_owed_work}} = nothing_skip(ctx, s, ["#{s}.1"])
    assert act(ctx, s, "#{s}.1").status == "active"
  end

  test "7 (sunna/queue#7, #29): a review approved with its close held for a filing is decided, and the gate act refuses its drop",
       ctx do
    s = source(ctx)
    :ok = finish(ctx, s, "drafted")
    review = "#{s}.2"
    :ok = Service.take(ctx.h, s, review, ctx.andrew)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: review}, filing: @work})
    assert act(ctx, s, review).held_by == [f]

    :ok =
      Service.decide(
        ctx.h,
        s,
        review,
        %{outcome: "approved", pin: "abc1234", note: "fine"},
        ctx.andrew
      )

    assert %{status: "active", held_close: %{"why" => "triage"}} = act(ctx, s, review)

    assert {:error, %{site: :sunna_queue_gate_drop_decided, details: [named: named]}} =
             Service.change_gate(
               ctx.h,
               s,
               %{change: "drop", review: review, note: "not needed"},
               ctx.andrew
             )

    assert named == "#{review} already approved; reopen it to change it"
    assert Enum.any?(List.flatten(Reads.task(ctx.h, s).layers), &(&1.act_id == review))

    # Released by the accept, the held approval is taken up.
    assert {:ok, ^f} = accept(ctx, f)
    assert act(ctx, s, review).status == "done"
  end

  test "82, 3 (sunna/queue#13): the bell rings once for an unattached filing its source waits on, and never for one no source waits on",
       ctx do
    s = source(ctx)
    :ok = finish(ctx, s, "drafted")
    {:ok, waited} = file(ctx, "waited", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    {:ok, loose} = file(ctx, "loose", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    assert %{filing: %{"attached" => nil}} = row(ctx, waited)
    :ok = Service.set_task_wait(ctx.h, s, waited, "needs it", ctx.lily)

    bell = NeedsYou.Queue.entries(ctx.lily_id)
    assert [entry] = Enum.filter(bell, &(&1.ref == "#{waited}/triage"))
    assert entry.about.type == "triage"
    assert entry.about.rings == true
    assert entry.about.subject =~ "its source waits on it"
    assert [] = Enum.filter(bell, &(&1.ref == "#{loose}/triage"))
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
