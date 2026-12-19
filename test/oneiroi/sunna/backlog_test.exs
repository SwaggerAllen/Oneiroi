defmodule Oneiroi.Sunna.BacklogTest do
  @moduledoc """
  The backlog (sunna#103; the witness, 2026-11-24): the house's work in
  one ranked list of entries, a numbered batch or a task in no batch,
  each open or closed, the top always open. Lines work only what is
  open, in its order; a new task lands at the bottom, closed; what
  finished lists newest first, tasks only, empty batches staying in the order.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.Queue, as: QueueBell
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.QueueBoard
  alias Oneiroi.Sunna.QueueState
  alias Oneiroi.Sunna.WorkLoop
  alias Oneiroi.Sunna.WorkRouter

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    open = fn slug ->
      {:ok, n} =
        Sunna.queue_open_task(
          h,
          %{
            project: "p",
            slug: slug,
            title: slug,
            outcome: "done",
            layers: [[%{type: "draft", assignee: "resident:#{resident.id}"}]]
          },
          me
        )

      n
    end

    %{id: resident.id, h: h, me: me, andrew: andrew, open: open}
  end

  test "new tasks land at the bottom, closed; the top is open whatever it says", ctx do
    a = ctx.open.("a")
    b = ctx.open.("b")

    assert %{
             entries: [
               %{kind: "task", number: ^a, open: true, top: true},
               %{kind: "task", number: ^b, open: false, top: false}
             ],
             finished: []
           } = Sunna.queue_backlog(ctx.h)
  end

  test "an old backlog revision can neither replace the order nor resume the queue", ctx do
    a = ctx.open.("a")
    b = ctx.open.("b")
    before = Sunna.queue_backlog(ctx.h).revision
    :ok = Sunna.queue_pause(ctx.h, "editing", ctx.andrew)
    entries = [%{"task" => b, "open" => true}, %{"task" => a, "open" => false}]

    assert :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew, before)

    assert %{revision: current, entries: [%{number: ^b}, %{number: ^a}]} =
             Sunna.queue_backlog(ctx.h)

    refute current == before

    assert {:error, %{kind: :sunna_queue_invalid}} =
             Sunna.queue_arrange(ctx.h, Enum.reverse(entries), ctx.andrew, before)

    assert {:error, %{kind: :sunna_queue_invalid}} =
             Sunna.queue_resume(ctx.h, "stale request", ctx.andrew, before)

    refute QueueState.running?(ctx.h)

    assert :ok = Sunna.queue_resume(ctx.h, "using the saved order", ctx.andrew, current)
    assert QueueState.running?(ctx.h)
  end

  test "a witness makes numbered batches and arranges the backlog; she cannot", ctx do
    a = ctx.open.("a")
    b = ctx.open.("b")
    c = ctx.open.("c")

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_make_batch(ctx.h, "mine", ctx.me)

    assert {:ok, 1} = Sunna.queue_make_batch(ctx.h, "Consent", ctx.andrew)
    assert {:ok, 2} = Sunna.queue_make_batch(ctx.h, nil, ctx.andrew)

    entries = [
      %{"task" => c, "open" => false},
      %{"batch" => 1, "tasks" => [b, a], "open" => false}
    ]

    assert {:error, %{kind: :sunna_queue_not_yours}} = Sunna.queue_arrange(ctx.h, entries, ctx.me)
    assert :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)

    assert %{
             entries: [
               %{kind: "task", number: ^c, open: true, top: true},
               %{kind: "batch", number: 1, name: "Consent", tasks: [^b, ^a], open: false},
               %{kind: "batch", number: 2, tasks: [], open: false}
             ]
           } = Sunna.queue_backlog(ctx.h)

    # A task twice, or a batch never made, is refused whole.
    assert {:error, %{kind: :sunna_queue_invalid}} =
             Sunna.queue_arrange(
               ctx.h,
               [%{"task" => a}, %{"batch" => 1, "tasks" => [a]}],
               ctx.andrew
             )

    assert {:error, %{kind: :sunna_queue_invalid}} =
             Sunna.queue_arrange(ctx.h, [%{"batch" => 9, "tasks" => [a]}], ctx.andrew)
  end

  test "her line works only what is open, in its order, and holds when nothing of hers is",
       ctx do
    a = ctx.open.("a")
    b = ctx.open.("b")
    c = ctx.open.("c")
    {:ok, 1} = Sunna.queue_make_batch(ctx.h, nil, ctx.andrew)

    # Top: a batch of c then b; then a, closed.
    :ok =
      Sunna.queue_arrange(
        ctx.h,
        [%{"batch" => 1, "tasks" => [c, b], "open" => false}, %{"task" => a, "open" => false}],
        ctx.andrew
      )

    act = "#{c}.1"
    assert {:started, ^act} = WorkLoop.check(ctx.id)
    :ok = Sunna.queue_finish(ctx.h, c, act, %{note: "drafted"}, ctx.me)
    end_run(ctx)

    act = "#{b}.1"
    assert {:started, ^act} = WorkLoop.check(ctx.id)
    :ok = Sunna.queue_finish(ctx.h, b, act, %{note: "drafted"}, ctx.me)
    end_run(ctx)

    # Examples 34 and 36. The empty batch keeps its rank and a opens.
    assert %{
             entries: [
               %{kind: "batch", tasks: [], top: false},
               %{kind: "task", number: ^a, open: true, top: true}
             ],
             finished: finished
           } =
             Sunna.queue_backlog(ctx.h)

    assert Enum.all?(finished, &(&1.kind == "task" and &1.batch == 1))
    act = "#{a}.1"
    assert {:started, ^act} = WorkLoop.check(ctx.id)
  end

  test "resuming after closing a lower batch starts none of its ready steps", ctx do
    top = ctx.open.("top")
    tasks = Enum.map(1..4, &ctx.open.("batch-task-#{&1}"))
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, nil, ctx.andrew)

    :ok =
      Sunna.queue_assign(ctx.h, top, "#{top}.1", "witness:#{ctx.andrew.id}", "his", ctx.andrew)

    entries = fn open ->
      [%{"task" => top, "open" => true}, %{"batch" => batch, "tasks" => tasks, "open" => open}]
    end

    :ok = Sunna.queue_pause(ctx.h, "hold changes", ctx.andrew)
    :ok = Sunna.queue_arrange(ctx.h, entries.(true), ctx.andrew)
    :ok = Sunna.queue_arrange(ctx.h, entries.(false), ctx.andrew)
    :ok = Sunna.queue_resume(ctx.h, "resume checks", ctx.andrew)

    assert {:rested, reason} = WorkLoop.check(ctx.id)
    assert reason =~ "its backlog entry is closed"

    assert %{entries: [%{number: ^top}, %{number: ^batch, open: false}]} =
             Sunna.queue_backlog(ctx.h)
  end

  test "a closed entry is never started; opening it lets the line reach it", ctx do
    a = ctx.open.("a")
    b = ctx.open.("b")

    # The top waits on him: its one step reassigned to the witness.
    :ok = Sunna.queue_assign(ctx.h, a, "#{a}.1", "witness:#{ctx.andrew.id}", "his", ctx.andrew)

    :ok =
      Sunna.queue_arrange(
        ctx.h,
        [%{"task" => a, "open" => true}, %{"task" => b, "open" => false}],
        ctx.andrew
      )

    # The rest names the step held back and why (sunna#94).
    assert {:rested, "running, holding: #{b}.1 is ready but its backlog entry is closed"} ==
             WorkLoop.check(ctx.id)

    :ok =
      Sunna.queue_arrange(
        ctx.h,
        [%{"task" => a, "open" => true}, %{"task" => b, "open" => true}],
        ctx.andrew
      )

    act = "#{b}.1"
    assert {:started, ^act} = WorkLoop.check(ctx.id)
  end

  defp action(ctx, name, args, actor) do
    Sunna.queue_action(ctx.h, name, Map.new(args, fn {k, v} -> {to_string(k), v} end), actor)
  end

  defp ok(ctx, name, args) do
    assert {:ok, result} = action(ctx, name, args, ctx.andrew)
    result
  end

  defp label(c, n), do: ok(c, "task_labels", task: n, add: ["bug"])

  defp rule(c, text) do
    p = ok(c, "batch_preview", rule: text)
    ok(c, "batch_make", rule: text, preview: p.preview).batch
  end

  test "1–3, 10, 33: exact label names, attributed changes, retirement preserves matches", c do
    n = c.open.("a")
    assert {:ok, _} = action(c, "task_labels", [task: n, add: ["bug"]], c.me)

    assert Enum.any?(
             Sunna.queue_task(c.h, n).history,
             &(&1.what == "label bug added" and &1.actor_id == c.id)
           )

    assert {:error, _} =
             action(
               c,
               "task_labels",
               [task: n, add: ["feature"]],
               Actor.new(:resident, Ecto.UUID.generate())
             )

    for name <- ["questionable", "Bad_Label", "a b", "-x", String.duplicate("a", 65)] do
      assert {:error, _} =
               action(c, "label_define", [name: name, meaning: "new", note: "why"], c.andrew)
    end

    b = rule(c, "label = bug")
    ok(c, "label_retire", name: "bug", note: "old")
    assert ok(c, "labels", [])["bug"]["retired"]
    assert [%{labels: ["bug"], retired_labels: ["bug"]}] = ok(c, "batch", batch: b).tasks

    assert {:error, _} =
             action(c, "label_define", [name: "bug", meaning: "new", note: "why"], c.andrew)

    assert {:error, _} = action(c, "task_labels", [task: n, add: ["bug"]], c.me)
    assert {:error, _} = action(c, "batch_preview", [rule: "label = bug"], c.me)
    assert {:ok, _} = action(c, "batch_preview", [batch: b, rule: "label = bug"], c.me)
  end

  test "4–7, 19–22: one mark counts once, holds a ready and a taken step and retains concerns",
       c do
    n = c.open.("a")
    a = "#{n}.1"
    assert {:ok, _} = action(c, "mark", [task: n, question: "Why?"], c.me)
    assert {:error, _} = action(c, "mark", [task: n, question: "Again?"], c.andrew)
    ok(c, "mark_concern", task: n, concern: "Cost")

    assert [%{mark: %{"concerns" => [%{"concern" => "Cost"}]}}] =
             Sunna.queue_waiting_on(c.h, "witness:#{c.h}").marks

    assert [%{about: %{type: "questionable", rings: true, subject: subject}}] =
             QueueBell.entries(c.id)

    assert subject =~ "Cost"
    assert {:rested, _} = WorkLoop.check(c.id)
    assert {:error, %{site: :sunna_questionable}} = Sunna.queue_take(c.h, n, a, c.me)
    assert {:error, %{site: :sunna_questionable}} = Sunna.queue_skip(c.h, n, a, "skip", c.me)

    assert {:error, _} =
             action(
               c,
               "mark_answer",
               [task: n, answer: "proceed_revised", note: "why", outcome: "new"],
               c.andrew
             )

    ok(c, "mark_answer",
      task: n,
      answer: "proceed_revised",
      note: "why",
      outcome: "new",
      class: "clarification"
    )

    assert "new" == Sunna.queue_task(c.h, n).task.outcome
    assert :ok = Sunna.queue_take(c.h, n, a, c.me)
    ok(c, "mark", task: n, question: "Why now?")

    assert {:error, %{site: :sunna_questionable}} =
             Sunna.queue_finish(c.h, n, a, %{note: "done"}, c.me)

    assert :ok = Sunna.queue_block(c.h, n, a, "stuck", nil, c.me)
    assert :ok = Sunna.queue_assign(c.h, n, a, "witness:#{c.h}", "his", c.andrew)
  end

  test "8, 9, 23: withdrawal belongs to the marker, both drops end the mark", c do
    for how <- ["answer", "drop", "archive"] do
      n = c.open.(how)
      ok(c, "mark", task: n, question: "Why?")
      assert {:error, _} = action(c, "mark_withdraw", [task: n, reason: "gone"], c.me)
      ok(c, "mark_withdraw", task: n, reason: "gone")
      ok(c, "mark", task: n, question: "Why?")

      case how do
        "answer" -> ok(c, "mark_answer", task: n, answer: "drop", note: "obsolete")
        "drop" -> assert :ok = Sunna.queue_drop(c.h, n, "obsolete", c.me)
        "archive" -> assert :ok = Sunna.queue_archive(c.h, n, "obsolete", c.me)
      end

      assert %{task: %{mark: nil, status: "dropped"}} = Sunna.queue_task(c.h, n)
      assert {:error, _} = action(c, "mark", [task: n, question: "Again?"], c.me)
    end
  end

  test "17: outcome change restarts a taken step with the same holder and documents", c do
    n = c.open.("a")
    a = "#{n}.1"
    assert :ok = Sunna.queue_take(c.h, n, a, c.me)
    assert :ok = Sunna.queue_attach_document(c.h, n, "lily:a.md", "source", c.me)
    attrs = %{asks: a, answerer: "witness:#{c.h}", decision: "Which one?", lean: "first"}
    assert {:ok, answered} = Sunna.queue_add_question(c.h, n, attrs, c.me)
    assert :ok = Sunna.queue_answer_question(c.h, n, answered, "second", c.andrew)
    assert {:ok, pending} = Sunna.queue_add_question(c.h, n, %{attrs | decision: "Where?"}, c.me)
    ok(c, "mark", task: n, question: "Why?")

    ok(c, "mark_answer",
      task: n,
      answer: "proceed_revised",
      outcome: "different",
      class: "change",
      note: "new scope"
    )

    page = Sunna.queue_task(c.h, n)
    assert [[%{view: "ready", assignee: holder}]] = page.layers
    assert holder == "resident:#{c.id}"

    assert %{status: "withdrawn", answer: nil, note: "Outcome changed" <> _} =
             Sunna.queue_question(c.h, n, pending)

    assert %{status: "answered", answer: "second", note: "of the outcome before " <> _} =
             Sunna.queue_question(c.h, n, answered)

    assert [] == Sunna.queue_waiting_on(c.h, "witness:#{c.h}").marks
    assert Enum.any?(page.history, &(&1.what == "cancelled"))
    assert Enum.any?(page.history, &(&1.what == "outcome changed"))
    assert [_] = Sunna.queue_documents(c.h, [n])[n]
  end

  test "11–14, 24–28, 30, 35, 39: ranked claims, stale previews, re-entry and finished placement",
       c do
    [a, b, z] = for slug <- ~w(a b z), do: c.open.(slug)
    for n <- [a, b], do: label(c, n)
    first = rule(c, "label = bug AND project = p")
    second = rule(c, "label = bug")
    read = fn n -> Enum.map(ok(c, "batch", batch: n).tasks, & &1.number) end
    assert read.(first) == [a, b]
    assert read.(second) == []
    assert {:error, _} = Sunna.queue_arrange(c.h, [%{batch: first, tasks: [z]}], c.andrew)
    p = ok(c, "batch_preview", batch: first, rule: "label = bug")
    label(c, z)

    assert {:error, e} =
             action(
               c,
               "batch_edit",
               [batch: first, rule: "label = bug", preview: p.preview],
               c.andrew
             )

    assert e.details[:named] =~ "Stale"
    ok(c, "task_labels", task: z, remove: ["bug"])
    refute ok(c, "batch_preview", batch: first, rule: "label = bug").preview == p.preview
    ok(c, "task_labels", task: a, remove: ["bug"])
    label(c, a)
    assert read.(first) == [b, a]
    ok(c, "mark", task: a, question: "Sure?")
    assert [%{}, %{mark: %{}}] = ok(c, "batch", batch: first).tasks
    p = ok(c, "batch_preview", batch: first, rule: "label = bug")

    assert :ok =
             Sunna.queue_arrange(
               c.h,
               [
                 %{task: z, open: true},
                 %{batch: second, tasks: [], open: false},
                 %{batch: first, tasks: [a, b]}
               ],
               c.andrew
             )

    assert {:error, _} =
             action(
               c,
               "batch_edit",
               [batch: first, rule: "label = bug", preview: p.preview],
               c.andrew
             )

    assert read.(second) == [a, b]
    refute ok(c, "batch", batch: second).open
    ok(c, "batch_open", batch: second)
    assert ok(c, "batch", batch: second).open
    assert :ok = Sunna.queue_drop(c.h, a, "done", c.me)
    ok(c, "batch_delete", batch: second, note: "remove")
    assert read.(first) == [b]
    assert [%{number: ^a, batch_deleted: true}] = ok(c, "batch", batch: second).finished
  end

  test "37–41: removal is attributed, preserves order and returns the last state", c do
    a = c.open.("a")
    b = c.open.("b")
    n = ok(c, "batch_make", name: "two").batch
    assert :ok = Sunna.queue_arrange(c.h, [%{batch: n, tasks: [b, a], open: true}], c.andrew)
    assert {:error, _} = action(c, "batch_delete", [batch: n, note: "gone"], c.me)
    ok(c, "batch_delete", batch: n, note: "gone")
    assert %{deleted: %{"note" => "gone", "tasks" => [^b, ^a]}} = ok(c, "batch", batch: n)

    label(c, b)
    assert [%{"labels" => [], "number" => ^b} | _] = ok(c, "batch", batch: n).tasks

    assert %{entries: [%{number: ^b, open: true}, %{number: ^a, open: true}], last: true} =
             ok(c, "backlog", [])
  end

  test "2, 15, 16: the answerer may refer, without authority to drop, relabel or revise", c do
    {:ok, n} =
      Sunna.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: "his",
          title: "His",
          outcome: "old",
          layers: [[%{type: "draft", assignee: "witness:#{c.h}"}]]
        },
        c.andrew
      )

    assert {:error, e} = action(c, "task_labels", [task: n, add: ["bug"]], c.me)
    assert e.details[:named] =~ "holder"
    ok(c, "mark", task: n, question: "Why?", answerer: "resident:#{c.id}")

    for answer <- ["drop", "proceed_revised"] do
      assert {:error, e} = action(c, "mark_answer", [task: n, answer: answer, note: "no"], c.me)
      assert e.details[:named] =~ "refer"
    end

    assert {:ok, _} =
             action(
               c,
               "mark_refer",
               [task: n, recommendation: "revise", outcome: "better", note: "why"],
               c.me
             )

    assert %{"answerer" => who, "referral" => %{"outcome" => "better"}} =
             Sunna.queue_task(c.h, n).task.mark

    assert who == "witness:#{c.h}"
    ok(c, "mark_answer", task: n, answer: "proceed", note: "yes")
    assert Sunna.queue_task(c.h, n).task.outcome == "old"
  end

  test "11, 31, 32: hand precedence, inequality on sets and parentheses", c do
    [a, b, d] = for s <- ~w(a b d), do: c.open.(s)
    ok(c, "task_labels", task: b, add: ["bug", "feature"])
    hand = ok(c, "batch_make", []).batch
    assert :ok = Sunna.queue_arrange(c.h, [%{batch: hand, tasks: [d]}], c.andrew)

    assert {:error, _} =
             action(
               c,
               "batch_preview",
               [rule: "label = bug AND project = p OR label = feature"],
               c.me
             )

    assert %{add: [%{number: ^b}]} =
             ok(c, "batch_preview", rule: "(label = bug AND project = p) OR label = feature")

    assert %{add: [%{number: ^a}], held: [%{number: ^d}]} =
             ok(c, "batch_preview", rule: "label != bug")

    n = rule(c, "label != bug")
    assert [%{number: ^a}] = ok(c, "batch", batch: n).tasks
  end

  test "29: preview includes project and ignores internal arrangement" do
    task = %{number: 1, project: "p", labels: [], batch: 1, status: "open", archived_at: nil}

    row = %{
      kind: "batch",
      number: 1,
      batch_kind: "rule",
      rule: "project = p",
      open: true,
      tasks: [1, 2]
    }

    token = fn t, r ->
      {:ok, p} =
        QueueBoard.preview(
          %{tasks: [t], live: [t], rows: [r], labels: %{}},
          %{"rule" => "project = p", "batch" => 1},
          ["p"]
        )

      p.preview
    end

    assert token.(task, row) == token.(task, %{row | tasks: [2, 1]})
    refute token.(task, row) == token.(%{task | project: "other"}, row)
  end

  test "41: next page reads all 45 entries in order, finished is independent", c do
    for _ <- 1..45, do: ok(c, "batch_make", [])
    a = ok(c, "backlog", [])
    b = ok(c, "backlog", page: a.next.page)
    d = ok(c, "backlog", page: b.next.page)
    assert Enum.map(a.entries ++ b.entries ++ d.entries, & &1.number) == Enum.to_list(1..45)
    assert d.last
    assert %{last: true, entries: []} = ok(c, "backlog", finished: true)
  end

  test "42: only a batch in the old Finished list is migrated to deleted", c do
    a = c.open.("old")
    b = c.open.("live")
    for _ <- 1..3, do: ok(c, "batch_make", [])

    assert :ok =
             Sunna.queue_arrange(
               c.h,
               [
                 %{batch: 1, tasks: [a]},
                 %{batch: 2, tasks: [], open: true},
                 %{batch: 3, tasks: [b]}
               ],
               c.andrew
             )

    assert :ok = Sunna.queue_drop(c.h, a, "done", c.me)
    module = Oneiroi.Repo.Migrations.SunnaRuleBatches

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261219000400_sunna_rule_batches.exs")

    Oneiroi.Scope.platform(fn -> Enum.each(module.statements(), &Oneiroi.Repo.query!(&1, [])) end)
    assert %{"by" => "platform"} = ok(c, "batch", batch: 1).deleted
    assert [%{number: 3, top: true}, %{number: 2, open: false}] = Sunna.queue_backlog(c.h).entries
    assert [%{batch: 1, batch_deleted: true}] = Sunna.queue_backlog(c.h).finished
  end

  defp end_run(ctx) do
    %{running_act: act} = Sunna.work_line(ctx.id)

    if act do
      {:ok, _} =
        WorkRouter.dispatch(%Commands.EndActivityRun{
          actor: Actor.platform(),
          at: Clock.now(),
          id: ctx.id,
          act: act,
          moved: true
        })
    end
  end
end
