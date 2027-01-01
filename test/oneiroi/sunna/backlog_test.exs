defmodule Oneiroi.Sunna.BacklogTest do
  @moduledoc """
  The backlog (sunna#264; the witness, 2026-11-24): the house's work in
  one ranked list of entries, a numbered batch or a task in no batch,
  each open or closed, the top always open. Lines work only what is
  open, in its order; a new task lands at the bottom, closed; what
  finished lists newest first, tasks only, empty batches staying in the order.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Clock.Fake, as: FakeClock
  alias Oneiroi.Brain.NeedsYou.Queue, as: QueueBell
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Queue.BatchMigration
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Work.Loop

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
        Oneiroi.Fixtures.queue_open_task(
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

    refute State.running?(ctx.h)

    assert :ok = Sunna.queue_resume(ctx.h, "using the saved order", ctx.andrew, current)
    assert State.running?(ctx.h)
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
    assert {:started, ^act} = Loop.check(ctx.id)
    :ok = Sunna.queue_finish(ctx.h, c, act, %{note: "drafted"}, ctx.me)
    end_run(ctx)

    act = "#{b}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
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
    assert {:started, ^act} = Loop.check(ctx.id)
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

    assert {:rested, reason} = Loop.check(ctx.id)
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
             Loop.check(ctx.id)

    :ok =
      Sunna.queue_arrange(
        ctx.h,
        [%{"task" => a, "open" => true}, %{"task" => b, "open" => true}],
        ctx.andrew
      )

    act = "#{b}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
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

    assert {:error, err} = action(c, "task_labels", [task: n, add: ["questionable"]], c.me)
    assert err.details[:named] =~ "mark the task instead"
    ok(c, "label_define", name: "work", meaning: "Extra", note: "introduced")
    ok(c, "label_retire", name: "work", note: "removed")

    assert [
             %{what: "label retired", note: "removed"},
             %{what: "label defined", note: "introduced", actor_kind: "witness"}
           ] = ok(c, "backlog", []).history

    for name <- ["questionable", "Bad_Label", "a b", "-x", String.duplicate("a", 65)] do
      assert {:error, _} =
               action(c, "label_define", [name: name, meaning: "new", note: "why"], c.andrew)
    end

    b = rule(c, "label = bug")
    ok(c, "label_retire", name: "bug", note: "old")
    assert ok(c, "labels", [])["bug"]["retired"]
    assert ok(c, "batch", batch: b).retired == ["bug"]
    assert [%{labels: ["bug"], retired_labels: ["bug"]}] = ok(c, "batch", batch: b).tasks

    assert {:error, _} =
             action(c, "label_define", [name: "bug", meaning: "new", note: "why"], c.andrew)

    assert {:error, _} = action(c, "task_labels", [task: n, add: ["bug"]], c.me)
    assert {:error, _} = action(c, "batch_preview", [rule: "label = bug"], c.me)
    edit = [batch: b, rule: "label = bug OR label = feature"]
    ok(c, "batch_edit", edit ++ [preview: ok(c, "batch_preview", edit).preview])
    assert ok(c, "batch", batch: b).retired == ["bug"]
  end

  test "1, 20: a holder can label another member's task, but cannot skip its optional step past a mark",
       c do
    holder = "resident:#{c.id}"

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: "optional",
          title: "Optional",
          outcome: "done",
          layers: [
            [%{type: "draft", assignee: holder, optional: true}],
            [%{type: "draft", assignee: holder}]
          ]
        },
        c.andrew
      )

    assert {:ok, _} = action(c, "task_labels", [task: n, add: ["bug"]], c.me)
    assert %{task: %{labels: ["bug"], owner: owner}} = Sunna.queue_task(c.h, n)
    assert owner != holder
    ok(c, "mark", task: n, question: "Still needed?")
    assert {:error, e} = Sunna.queue_skip(c.h, n, "#{n}.1", "optional", c.me)
    assert e.details[:named] =~ "Still needed?"
    assert [[%{status: "pending"}], [%{view: "waiting"}]] = Sunna.queue_task(c.h, n).layers
    ok(c, "mark_answer", task: n, answer: "proceed", note: "yes")
    assert :ok = Sunna.queue_skip(c.h, n, "#{n}.1", "optional", c.me)
    assert [_, [%{view: "ready"}]] = Sunna.queue_task(c.h, n).layers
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
    assert {:rested, _} = Loop.check(c.id)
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

    assert Enum.any?(
             Sunna.queue_task(c.h, n).history,
             &(&1.what == "clarification" and &1.note =~ "done → new")
           )

    assert :ok = Sunna.queue_take(c.h, n, a, c.me)
    ok(c, "mark", task: n, question: "Why now?")

    assert {:error, %{site: :sunna_questionable}} =
             Sunna.queue_finish(c.h, n, a, %{note: "done"}, c.me)

    assert {:error, %{site: :sunna_questionable}} =
             Sunna.queue_decide(c.h, n, a, %{outcome: "approved", note: "yes"}, c.andrew)

    assert {:error, %{site: :sunna_questionable}} = Sunna.queue_hand_off(c.h, n, a, "go", c.me)

    assert {:error, %{site: :sunna_queue_marked}} =
             HouseQueue.promote(c.me, "a.md", c.h, n, a, %{})

    assert :ok = Sunna.queue_block(c.h, n, a, "stuck", nil, c.me)
    assert :ok = Sunna.queue_assign(c.h, n, a, "witness:#{c.h}", "his", c.andrew)
  end

  test "6: proceed releases a taken draft to finish", c do
    n = c.open.("active")
    a = "#{n}.1"
    assert :ok = Sunna.queue_take(c.h, n, a, c.me)
    ok(c, "mark", task: n, question: "Continue?")

    assert {:error, %{site: :sunna_questionable}} =
             Sunna.queue_finish(c.h, n, a, %{note: "done"}, c.me)

    assert {:rested, _} = Loop.check(c.id)
    ok(c, "mark_answer", task: n, answer: "proceed", note: "yes")
    assert {:started, ^a} = Loop.check(c.id)
    assert :ok = Sunna.queue_finish(c.h, n, a, %{note: "done"}, c.me)
    assert Sunna.queue_task(c.h, n).task.status == "complete"
  end

  defp told_once(c, n, direction) do
    args = %{
      "household_id" => c.h,
      "task" => n,
      "holder" => "witness:#{c.h}",
      "direction" => direction
    }

    assert_enqueued([worker: QuestionWorker, args: args], 2000)

    assert [_] =
             Enum.filter(
               all_enqueued(worker: QuestionWorker),
               &(Map.take(&1.args, Map.keys(args)) == args)
             )
  end

  test "8, 9, 23: withdrawal belongs to the marker, both drops end the mark", c do
    for how <- ["answer", "drop", "archive"] do
      n = c.open.(how)
      ok(c, "mark", task: n, question: "Why?")
      assert {:error, _} = action(c, "mark_withdraw", [task: n, reason: "gone"], c.me)
      ok(c, "mark_withdraw", task: n, reason: "gone")
      assert %{what: "mark withdrawn", note: "gone"} = List.last(Sunna.queue_task(c.h, n).history)
      ok(c, "mark", task: n, question: "Why?")

      case how do
        "answer" -> ok(c, "mark_answer", task: n, answer: "drop", note: "obsolete")
        "drop" -> assert :ok = Sunna.queue_drop(c.h, n, "obsolete", c.me)
        "archive" -> assert :ok = Sunna.queue_archive(c.h, n, "obsolete", c.me)
      end

      assert [] == Sunna.queue_waiting_on(c.h, "witness:#{c.h}").marks
      if how != "answer", do: told_once(c, n, "mark_closed")

      assert Enum.any?(
               Sunna.queue_task(c.h, n).history,
               &(&1.what == "dropped" and &1.note == "obsolete")
             )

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
    assert [%{earlier: earlier}] = Sunna.queue_records(c.h, %{task: n}, c.andrew)
    assert Enum.any?(earlier, &(&1.note && String.contains?(&1.note, "of the outcome before")))
    assert List.last(earlier).what == "outcome changed"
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
    assert_move(c, a, "left batch #{first}", "label bug removed")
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
    assert_move(c, b, "joined batch #{second}", "backlog rearranged")
    refute ok(c, "batch", batch: second).open
    ok(c, "batch_open", batch: second)
    assert ok(c, "batch", batch: second).open
    assert :ok = Sunna.queue_drop(c.h, a, "done", c.me)
    ok(c, "batch_delete", batch: second, note: "remove")
    assert read.(first) == [b]
    assert_move(c, b, "joined batch #{first}", "batch #{second} deleted")
    assert %{details: %{"rule" => "label = bug"}} = hd(ok(c, "backlog", []).history)
    assert [%{number: ^a, batch_deleted: true}] = ok(c, "batch", batch: second).finished
  end

  test "37–41: removal is attributed, preserves order and returns the last state", c do
    a = c.open.("a")
    b = c.open.("b")
    done = c.open.("done")
    n = ok(c, "batch_make", name: "two").batch

    assert :ok =
             Sunna.queue_arrange(c.h, [%{batch: n, tasks: [b, a, done], open: true}], c.andrew)

    assert :ok = Sunna.queue_drop(c.h, done, "finished", c.me)
    assert {:error, err} = action(c, "batch_delete", [batch: n, note: "gone"], c.me)
    assert err.details[:named] =~ "witness:#{c.h}"
    assert {:error, unknown} = action(c, "batch", [batch: 99], c.me)
    assert unknown.details[:named] =~ "99"
    ok(c, "batch_delete", batch: n, note: "gone")

    assert %{
             deleted: %{
               "note" => "gone",
               "tasks" => [^b, ^a],
               "rank" => 1,
               "name" => "two",
               "by" => by,
               "at" => at
             },
             finished: [%{number: ^done, batch_deleted: true}]
           } = ok(c, "batch", batch: n)

    assert by == "witness:#{c.h}"
    assert {:ok, _, _} = DateTime.from_iso8601(at)

    label(c, b)
    assert [%{"labels" => [], "number" => ^b} | _] = ok(c, "batch", batch: n).tasks

    assert %{entries: [%{number: ^b, open: true}, %{number: ^a, open: true}], last: true} =
             ok(c, "backlog", [])

    for t <- [a, b], do: assert_move(c, t, "left batch #{n}", "batch #{n} deleted")
    assert ok(c, "batch_make", []).batch > n
  end

  defp assert_move(c, n, what, note) do
    assert Enum.any?(
             Sunna.queue_task(c.h, n).history,
             &(&1.what == what and &1.note == note and &1.actor_id == c.h)
           )
  end

  test "2, 15, 16: the answerer may refer, without authority to drop, relabel or revise", c do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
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

    # Any resident labels a live task (sunna/queue#17); her coder gains
    # nothing by that, and is held to the holder's check.
    assert {:error, e} =
             Sunna.queue_action(c.h, "task_labels", %{"task" => n, "add" => ["bug"]}, c.me,
               coder: true
             )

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
    told_once(c, n, "mark_referred")

    assert Enum.any?(
             QueueBell.entries(c.id),
             &(&1.about.subject =~ "recommends revise better" and &1.about.rings)
           )

    assert Sunna.queue_task(c.h, n).task.outcome == "old"

    ok(c, "mark_answer",
      task: n,
      answer: "proceed_revised",
      class: "clarification",
      outcome: "better",
      note: "yes"
    )

    line = List.last(Sunna.queue_task(c.h, n).history)
    assert line.actor_id == c.h
    assert line.note =~ "Wording proposed by resident:#{c.id}"

    ok(c, "mark", task: n, question: "Keep it?", answerer: "resident:#{c.id}")

    assert {:ok, _} =
             action(c, "mark_refer", [task: n, recommendation: "drop", note: "obsolete"], c.me)

    assert Enum.any?(
             QueueBell.entries(c.id),
             &(&1.about.subject =~ "recommends drop" and &1.about.rings)
           )

    assert Sunna.queue_task(c.h, n).task.status == "open"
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
    only_feature = c.open.("feature")
    ok(c, "task_labels", task: only_feature, add: ["feature"])
    assert [%{number: ^a}, %{number: ^only_feature}] = ok(c, "batch", batch: n).tasks

    assert {:error, err} =
             action(
               c,
               "batch_make",
               [rule: "label = bug AND project = p OR label = feature", preview: "bad"],
               c.andrew
             )

    assert err.details[:named] =~ "parentheses"
    assert rule(c, "(label = bug AND project = p) OR label = feature") > n
  end

  test "30, 35, 39: competing claim, empty batch refill and a read by a member", c do
    n = c.open.("member")
    label(c, n)
    first = rule(c, "label = feature")
    lower = rule(c, "label = bug")
    edit = [batch: first, rule: "label = bug"]
    assert %{add: [%{number: ^n, from: ^lower}]} = p = ok(c, "batch_preview", edit)

    :ok =
      Sunna.queue_arrange(
        c.h,
        [%{batch: lower, tasks: [n]}, %{batch: first, tasks: []}],
        c.andrew
      )

    assert {:error, err} = action(c, "batch_edit", edit ++ [preview: p.preview], c.andrew)
    assert err.details[:named] =~ "rule rank"
    assert %{held: [%{number: ^n}]} = ok(c, "batch_preview", edit)
    ok(c, "task_labels", task: n, remove: ["bug"])
    assert %{rank: 1, tasks: []} = ok(c, "batch", batch: lower)
    ok(c, "batch_edit", batch: lower, name: "Bugs")
    label(c, n)
    ok(c, "mark", task: n, question: "Why?")

    assert {:ok,
            %{
              rank: 1,
              name: "Bugs",
              rule: "label = bug",
              saved_by: by,
              saved_at: %DateTime{},
              open: true,
              tasks: [%{number: ^n, mark: %{}, batch_rule: "label = bug"}]
            }} = action(c, "batch", [batch: lower], c.me)

    assert by == "witness:#{c.h}"
  end

  test "14, 29, 47: a save names the moved input and both revisions, even after reversal", c do
    t = c.open.("one")
    batch = rule(c, "label = feature")
    args = [batch: batch, rule: "label = bug AND project = p"]
    p = ok(c, "batch_preview", args)
    label(c, t)
    assert {:error, e} = action(c, "batch_edit", args ++ [preview: p.preview], c.andrew)
    assert e.details[:named] =~ "labels moved from revision 0 to revision 1"
    assert %{add: [%{number: ^t}]} = fresh = ok(c, "batch_preview", args)
    ok(c, "task_labels", task: t, remove: ["bug"])
    assert {:error, e} = action(c, "batch_edit", args ++ [preview: p.preview], c.andrew)
    assert e.details[:named] =~ "labels moved from revision 0 to revision 2"
    assert e.details[:named] =~ "fresh preview"
    assert %{add: []} = ok(c, "batch_preview", args)
    label(c, t)
    assert {:error, _} = action(c, "batch_edit", args ++ [preview: fresh.preview], c.andrew)
    fresh = ok(c, "batch_preview", args)
    # There is no project-move command. Model its committed input in this sandbox.
    :ok = Sunna.queue_open_project(c.h, %{slug: "site", name: "Site"}, c.me)

    Oneiroi.Scope.platform(fn ->
      task = Oneiroi.Repo.get_by!(Oneiroi.Sunna.Store.Queue.Task, household_id: c.h, number: t)
      Oneiroi.Repo.update!(Ecto.Changeset.change(task, project: "site"))
    end)

    assert {:error, e} = action(c, "batch_edit", args ++ [preview: fresh.preview], c.andrew)
    assert e.details[:named] =~ "project moved from revision"
    assert ok(c, "batch_preview", args).add == []
  end

  test "25, 47: only the order inside changes, then a finished member keeps its rule", c do
    [a, b] = for s <- ~w(a b), do: c.open.(s)
    n = rule(c, "project = p")
    args = [batch: n, rule: "label != bug"]
    p = ok(c, "batch_preview", args)
    :ok = Sunna.queue_arrange(c.h, [%{batch: n, tasks: [b, a]}], c.andrew)
    ok(c, "batch_edit", args ++ [preview: p.preview])

    assert [
             %{details: %{"rule" => "project = p"}},
             %{details: %{"tasks" => [^b, ^a]}},
             %{details: %{"rule" => "label != bug"}}
           ] = ok(c, "batch", batch: n).history

    :ok = Sunna.queue_take(c.h, a, "#{a}.1", c.me)
    :ok = Sunna.queue_finish(c.h, a, "#{a}.1", %{note: "done"}, c.me)
    history = Sunna.queue_task(c.h, a).history
    edit = [batch: n, rule: "label = feature"]
    ok(c, "batch_edit", edit ++ [preview: ok(c, "batch_preview", edit).preview])
    assert [%{number: ^a, batch_rule: "label != bug"}] = ok(c, "batch", batch: n).finished
    assert Sunna.queue_task(c.h, a).history == history
  end

  test "24, 26: closing holds both members, marking holds only one", c do
    [top, a, b] = for s <- ~w(top a b), do: c.open.(s)
    :ok = Sunna.queue_assign(c.h, top, "#{top}.1", "witness:#{c.h}", "his", c.andrew)
    for t <- [a, b], do: label(c, t)
    n = rule(c, "label = bug")
    lower = rule(c, "label = bug")
    ok(c, "batch_close", batch: n)
    assert {:rested, _} = Loop.check(c.id)
    assert length(ok(c, "batch", batch: n).tasks) == 2
    assert ok(c, "batch", batch: lower).tasks == []
    ok(c, "mark", task: a, question: "Why?")
    ok(c, "batch_open", batch: n)
    act = "#{b}.1"
    assert {:started, ^act} = Loop.check(c.id)
    assert :ok = Sunna.queue_finish(c.h, b, act, %{note: "done"}, c.me)
    end_run(c)
    ok(c, "mark_answer", task: a, answer: "proceed", note: "yes")
    act = "#{a}.1"
    assert {:started, ^act} = Loop.check(c.id)
  end

  test "5: ordinals restart per task and event, including board and queue writes together", c do
    [a, b] = for s <- ~w(a b), do: c.open.(s)
    [first, second] = for _ <- 1..2, do: ok(c, "batch_make", []).batch

    for batch <- [first, second] do
      :ok = Sunna.queue_arrange(c.h, [%{batch: batch, tasks: [a, b], open: true}], c.andrew)
    end

    ok(c, "batch_delete", batch: second, note: "ungroup")
    left = "left batch #{first}"
    joined = "joined batch #{second}"
    deleted = "left batch #{second}"

    numbers =
      for task <- [a, b] do
        assert [
                 %{task: ^task, what: ^left, event_number: move, ordinal: 0},
                 %{task: ^task, what: ^joined, event_number: move, ordinal: 1},
                 %{task: ^task, what: ^deleted, event_number: removal, ordinal: 0}
               ] = Enum.take(Sunna.queue_task(c.h, task).history, -3)

        assert is_integer(move) and move < removal
        {move, removal}
      end

    assert [one, one] = numbers

    # A rule that claims a task as soon as it opens shares its event
    # with the queue projector's opening receipt.
    batch = rule(c, "project = p")
    new_task = c.open.("new")
    joined = "joined batch #{batch}"

    assert [
             %{what: "opened", event_number: n, ordinal: 0},
             %{what: ^joined, event_number: n, ordinal: 1} | _
           ] = Sunna.queue_task(c.h, new_task).history
  end

  test "48: a deleted hand batch releases members in place and rules claim matches immediately",
       c do
    [a, b, d] = for s <- ~w(a b d), do: c.open.(s)
    label(c, b)
    hand = ok(c, "batch_make", []).batch
    :ok = Sunna.queue_arrange(c.h, [%{batch: hand, tasks: [a, b, d], open: true}], c.andrew)
    computed = rule(c, "label = bug")
    ok(c, "batch_delete", batch: hand, note: "ungroup")

    assert [
             %{number: ^a, open: true},
             %{number: ^d, open: true},
             %{number: ^computed, tasks: [^b]}
           ] = Sunna.queue_backlog(c.h).entries

    assert Enum.all?([a, b, d], &(Sunna.queue_task(c.h, &1).task.status == "open"))
  end

  test "27, 35: an empty rule holds rank as tasks arrive, then deletion releases an unmatched member",
       c do
    batch = rule(c, "label = bug")
    n = c.open.("later")

    assert [%{kind: "batch", tasks: []}, %{kind: "task", number: ^n, top: true}] =
             Sunna.queue_backlog(c.h).entries

    label(c, n)
    assert %{rank: 1, tasks: [%{number: ^n}]} = ok(c, "batch", batch: batch)
    ok(c, "batch_delete", batch: batch, note: "finished grouping")
    assert [%{kind: "task", number: ^n}] = Sunna.queue_backlog(c.h).entries
    assert_move(c, n, "left batch #{batch}", "batch #{batch} deleted")
  end

  test "41: next page reads all 45 entries in order, finished is independent", c do
    for _ <- 1..45, do: ok(c, "batch_make", [])
    a = ok(c, "backlog", [])
    b = ok(c, "backlog", page: a.next.page)
    d = ok(c, "backlog", page: b.next.page)
    assert Enum.map(a.entries ++ b.entries ++ d.entries, & &1.number) == Enum.to_list(1..45)
    assert d.last
    assert %{last: true, entries: []} = ok(c, "backlog", finished: true)

    now = Clock.now()
    on_exit(fn -> FakeClock.put(now) end)

    numbers =
      for i <- 1..21 do
        FakeClock.put(DateTime.add(now, i))
        n = c.open.("finished-#{i}")
        :ok = Sunna.queue_drop(c.h, n, "done", c.me)
        n
      end

    first = ok(c, "backlog", finished: true)
    assert %{page: 2, finished: true} = first.next
    last = ok(c, "backlog", page: 2, finished: true)
    assert last.last
    assert Enum.map(first.entries ++ last.entries, & &1.number) == Enum.reverse(numbers)
  end

  test "42: only a batch in the old Finished list is migrated to deleted", c do
    a = c.open.("old")
    b = c.open.("live")
    archived = c.open.("archived")
    for _ <- 1..4, do: ok(c, "batch_make", [])

    assert :ok =
             Sunna.queue_arrange(
               c.h,
               [
                 %{batch: 1, tasks: [a]},
                 %{batch: 2, tasks: [], open: true},
                 %{batch: 4, tasks: [archived], open: true},
                 %{batch: 3, tasks: [b]}
               ],
               c.andrew
             )

    assert :ok = Sunna.queue_drop(c.h, a, "done", c.me)
    :ok = Sunna.queue_archive(c.h, archived, "past", c.me)
    # Simulate rows present at the schema cutover.
    Oneiroi.Scope.platform(fn ->
      import Ecto.Query

      Oneiroi.Repo.update_all(
        from(b in Oneiroi.Sunna.Store.Queue.Batch, where: b.household_id == ^c.h),
        set: [legacy_order: true]
      )
    end)

    for _ <- 1..2, do: assert(:ok == BatchMigration.run(%{}))

    assert %{"by" => "platform", "note" => "Previously listed as finished"} =
             ok(c, "batch", batch: 1).deleted

    assert [%{number: 4, open: true}, %{number: 3, top: true}, %{number: 2, open: false}] =
             Sunna.queue_backlog(c.h).entries

    events = Enum.map(Oneiroi.EventStore.stream_forward("queue-" <> c.h), & &1.data)
    assert 1 == Enum.count(events, &is_struct(&1, Oneiroi.Sunna.Events.Queue.BatchDeleted))

    rebuilt =
      Enum.reduce(
        events,
        %Oneiroi.Sunna.Queue.Household{},
        &Household.apply(&2, &1)
      )

    assert rebuilt.batches[1].deleted
    refute rebuilt.batches[4].deleted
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
