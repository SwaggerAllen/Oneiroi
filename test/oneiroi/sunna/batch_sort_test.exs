defmodule Oneiroi.Sunna.BatchSortTest do
  @moduledoc "Dependency Apply against real queue and task streams (sunna#244 and sunna#247)."
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Events.Queue.BatchSorted
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  @timeout 15_000

  setup do
    account = Fixtures.account!()
    h = account.id
    resident = Fixtures.resident!(account)
    owner = Actor.new(:resident, resident.id)
    witness = Actor.new(:witness, h)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, owner)
    {:ok, 1} = Sunna.queue_make_batch(h, "First", witness)
    %{h: h, w: witness, me: owner}
  end

  defp open(c, n) do
    {:ok, task} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: "t-#{n}",
          title: "Task #{n}",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{c.me.id}"}]]
        },
        c.me
      )

    task
  end

  defp batch(order), do: %{"batch" => 1, "tasks" => order, "open" => true}
  defp arrange(c, order, rest \\ []), do: Sunna.queue_arrange(c.h, [batch(order) | rest], c.w)
  defp wait(c, a, b), do: Sunna.queue_task_wait(c.h, a, b, "needs it", c.me)

  defp preview(c) do
    {:ok, p} = Sunna.queue_sort_preview(c.h, 1)
    p
  end

  defp body(p),
    do: p |> Map.take([:members, :waits, :leftovers]) |> Jason.encode!() |> Jason.decode!()

  defp sort(c, p), do: Sunna.queue_apply_sort(c.h, 1, body(p), c.w)
  defp entry(c), do: hd(Sunna.queue_backlog(c.h).entries)

  defp rows(c, schema),
    do:
      Scope.platform(fn ->
        Repo.all(from(r in schema, where: r.household_id == ^c.h)) |> Enum.sort()
      end)

  defp record(c),
    do:
      {rows(c, S.State), rows(c, S.Batch),
       rows(c, S.Task) |> Enum.map(&{&1.number, &1.batch, &1.rank}) |> Enum.sort(),
       Enum.filter(rows(c, S.History), &String.starts_with?(&1.what, "sorted"))}

  defp stored_wait(c, task, on) do
    Scope.platform(fn ->
      Repo.insert!(%S.TaskWait{
        household_id: c.h,
        task: task,
        waits_on: on,
        reason: "old",
        set_by: "witness:#{c.h}",
        set_at: Clock.now()
      })
    end)
  end

  defp ready(c) do
    [hidden, b, a] = Enum.map([140, 150, 151], &open(c, &1))
    :ok = arrange(c, [hidden, a, b])
    :ok = Sunna.queue_skip(c.h, hidden, "#{hidden}.1", "finished", c.w)
    :ok = wait(c, a, b)
    {hidden, a, b}
  end

  defp board(c, action, args) do
    assert {:ok, result} = Sunna.queue_action(c.h, action, args, c.w)
    result
  end

  test "a deleted hand batch loses its order and the rule claiming its tasks can sort them", c do
    [a, b] = Enum.map(1..2, &open(c, &1))
    :ok = arrange(c, [a, b])
    :ok = wait(c, a, b)
    old = preview(c)
    rule = %{"rule" => "project = p"}
    token = board(c, "batch_preview", rule).preview
    n = board(c, "batch_make", Map.put(rule, "preview", token)).batch
    board(c, "batch_delete", %{"batch" => 1, "note" => "release"})
    stale(c, old, c.w, "deleted")

    state =
      Commanded.aggregate_state(Oneiroi.Commanded, Oneiroi.Sunna.Queue.Household, "queue-#{c.h}")

    refute Map.has_key?(state.orders, 1)

    hidden = open(c, 4)
    archived = open(c, 5)
    :ok = Sunna.queue_skip(c.h, hidden, "#{hidden}.1", "finished", c.w)
    :ok = Sunna.queue_archive(c.h, archived, "mistake", c.me)
    board(c, "task_labels", %{"task" => a, "add" => ["bug"]})
    assert {:ok, %{members: [^a, ^b]} = p} = Sunna.queue_sort_preview(c.h, n)
    before = unchanged_by_sort(c, a, b)

    assert {:error, %{site: :sunna_queue_sort_witness_only}} =
             Sunna.queue_apply_sort(c.h, n, body(p), c.me)

    assert :ok = Sunna.queue_apply_sort(c.h, n, body(p), c.w)
    assert unchanged_by_sort(c, a, b) == before
    assert entry(c).tasks == [b, a]

    assert Enum.any?(
             board(c, "batch", %{"batch" => n}).history,
             &(&1.what == "sorted by dependencies")
           )

    d = open(c, 3)
    assert entry(c).tasks == [b, a, d]
    assert {:ok, fresh} = Sunna.queue_sort_preview(c.h, n)
    assert :ok = Sunna.queue_apply_sort(c.h, n, body(fresh), c.w)
  end

  test "the frozen BatchSorted v1 line restores the whole order and revision", c do
    line =
      Path.expand("../../fixtures/sima_qian/queue/batch_sorted.jsonl", __DIR__)
      |> File.read!()
      |> String.replace("$household", c.h)
      |> Jason.decode!()

    assert line["version"] == 1
    assert line["version"] <= BatchSorted.__version__()

    event =
      line["data"]
      |> Jason.encode!()
      |> JsonSerializer.deserialize(type: "Elixir." <> line["type"])
      |> Upcaster.upcast(%{})

    assert %BatchSorted{
             batch: 11,
             before: [151, 150],
             after: [150, 151],
             at: ~U[2026-10-26 12:00:00.000000Z],
             revision: "320f31f6-9f0b-462e-b856-277c33be6d00"
           } = event

    assert event.actor == c.w
    assert event.id == c.h
  end

  test "1. A simple move", c do
    order = Enum.map([145, 146, 147, 148, 149, 151, 150, 152], &open(c, &1))
    [a, b] = Enum.slice(order, 5, 2)
    :ok = arrange(c, order)
    :ok = wait(c, a, b)
    before = record(c)
    revision = Sunna.queue_backlog(c.h).revision
    p = preview(c)
    assert p.members == order
    assert p.proposed == List.replace_at(List.replace_at(order, 5, b), 6, a)
    assert p.reasons == [[a, b]]
    assert record(c) == before
    assert :ok = sort(c, p)
    assert entry(c).tasks == p.proposed
    last = entry(c).last_sort
    assert last["before"] == order
    assert last["after"] == p.proposed
    assert last["actor"] == "witness:#{c.h}"

    for n <- [a, b] do
      line = List.last(Sunna.queue_task(c.h, n).history)
      assert line.what == "sorted by dependencies in batch 1"
      assert line.actor_id == c.h
      assert DateTime.to_iso8601(line.at) == last["at"]

      assert line.note ==
               "Before [#{Enum.join(order, ", ")}] → after [#{Enum.join(p.proposed, ", ")}]"
    end

    assert {:error, %{site: :sunna_queue_stale_backlog}} =
             Sunna.queue_arrange(c.h, [batch(order)], c.w, revision)

    sorted = record(c)
    assert :ok = sort(c, preview(c))
    assert record(c) == sorted
  end

  test "9. A stale preview, refused", c do
    [a, b, d] = Enum.map(1..3, &open(c, &1))
    :ok = arrange(c, [a, b, d])
    :ok = wait(c, a, b)
    old = preview(c)
    :ok = wait(c, b, d)
    stale(c, old, c.me, "Wait")
    old = preview(c)
    :ok = arrange(c, [a, d, b])
    stale(c, old, c.w, "order")
    {:ok, 2} = Sunna.queue_make_batch(c.h, nil, c.w)
    old = preview(c)
    :ok = arrange(c, [a, b], [%{"batch" => 2, "tasks" => [d]}])
    stale(c, old, c.w, "membership")
  end

  defp stale(c, p, who, what) do
    before = record(c)
    assert {:error, %{kind: :sunna_queue_sort_changed, details: details}} = sort(c, p)
    assert details[:named] =~ who.id
    assert details[:named] =~ what
    assert details[:named] =~ " at "
    assert record(c) == before
  end

  test "10. An unrelated change, not refused, and kept", c do
    [a, b, x, y, z] = Enum.map(1..5, &open(c, &1))
    {:ok, 2} = Sunna.queue_make_batch(c.h, nil, c.w)
    :ok = arrange(c, [a, b], [%{"batch" => 2, "tasks" => [x, y]}, %{"task" => z}])
    :ok = wait(c, a, b)
    p = preview(c)
    :ok = arrange(c, [a, b], [%{"batch" => 2, "tasks" => [y, x]}, %{"task" => z, "open" => true}])
    [_, second, loose] = Sunna.queue_backlog(c.h).entries
    assert :ok = sort(c, p)
    assert [%{tasks: [^b, ^a]}, ^second, ^loose] = Sunna.queue_backlog(c.h).entries
  end

  test "11. A hidden member kept", c do
    {hidden, a, b} = ready(c)
    assert :ok = sort(c, preview(c))
    assert entry(c).tasks == [b, a]
    assert %{batch: 1, rank: 0} = Enum.find(rows(c, S.Task), &(&1.number == hidden))
  end

  # sunna/backlog#14: Apply asks only the lines whose next step it could
  # move, so a resident who joined holding nothing is not asked, and one
  # whose next step moved is.
  test "Apply asks the lines whose order it moved, never one that holds nothing", c do
    ready(c)
    newcomer = Fixtures.resident!(%{id: c.h})

    job = fn id ->
      [worker: Worker, args: %{"resident_id" => id, "turn" => "check"}]
    end

    next = fn -> Map.get(Loop.next_card(c.me.id) || %{}, :act) end
    mine = next.()
    Scope.platform(fn -> Repo.delete_all(Oban.Job) end)

    assert :ok = sort(c, preview(c))
    refute_enqueued(job.(newcomer.id))
    if next.() != mine, do: assert_enqueued(job.(c.me.id))
  end

  test "an outside prerequisite reopened with a leftover wait invalidates the preview", c do
    {hidden, a, b} = ready(c)
    :ok = arrange(c, [a, b], [%{"task" => hidden}])

    stored_wait(c, a, hidden)

    p = preview(c)
    assert [%{reason: "complete"}] = p.leftovers
    assert :ok = Sunna.queue_reopen(c.h, hidden, "#{hidden}.1", "again", c.me)
    stale(c, p, c.me, "reopened")
  end

  test "13. At its release, the stored wait survives preview and Apply", c do
    release = %{
      type: "release",
      assignee: "witness:#{c.h}",
      artifact: "github:pr/9",
      destination: "main"
    }

    {:ok, b} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: "rel",
          title: "Release",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{c.me.id}"}], [release]]
        },
        c.me
      )

    a = open(c, 151)
    :ok = arrange(c, [a, b])
    :ok = Sunna.queue_finish(c.h, b, "#{b}.1", %{}, c.me)
    # The release manager normally clears the wait at this point.
    stored_wait(c, a, b)
    p = preview(c)
    assert p.proposed == [a, b]
    assert p.waits == []
    assert p.leftovers == [%{task: a, on: b, reason: "release"}]
    assert :ok = sort(c, p)
    assert preview(c) == p
  end

  test "archiving a shown member leaves the remaining members sortable", c do
    [a, removed, b] = Enum.map(1..3, &open(c, &1))
    :ok = arrange(c, [a, removed, b])
    :ok = wait(c, a, b)
    old = preview(c)
    :ok = Sunna.queue_archive(c.h, removed, "mistake", c.me)
    stale(c, old, c.me, "archived")
    assert :ok = sort(c, preview(c))
    assert entry(c).tasks == [b, a]
  end

  test "a fresh preview sorts after an archived member leaves the batch", c do
    {hidden, a, b} = ready(c)
    :ok = Sunna.queue_archive(c.h, hidden, "mistake", c.me)
    # This projector retains the old place. Exercise the same archive
    # with the place cleared, while the queue stream still holds it.
    p = preview(c)

    Scope.platform(fn ->
      {1, _} =
        Repo.update_all(from(t in S.Task, where: t.household_id == ^c.h and t.number == ^hidden),
          set: [batch: nil]
        )
    end)

    assert preview(c) == p
    assert :ok = sort(c, p)
    assert entry(c).tasks == [b, a]
    assert :ok = sort(c, preview(c))
  end

  test "14. One-shot", c do
    {_, a, b} = ready(c)
    assert :ok = sort(c, preview(c))
    last = entry(c).last_sort
    :ok = arrange(c, [a, b])
    x = open(c, 160)
    :ok = wait(c, b, x)
    assert entry(c).tasks == [a, b]
    assert entry(c).last_sort == last
  end

  test "15. Authority", c do
    ready(c)
    p = preview(c)
    before = record(c)

    assert {:error, %{site: :sunna_queue_sort_witness_only}} =
             Sunna.queue_apply_sort(c.h, 1, body(p), c.me)

    assert record(c) == before
  end

  defp unchanged_by_sort(c, a, b) do
    {rows(c, S.Activity), rows(c, S.TaskWait),
     Enum.map(rows(c, S.Batch), &Map.delete(&1, :last_sort)),
     Enum.map(rows(c, S.Task), fn t ->
       if t.number in [a, b], do: Map.delete(t, :rank), else: t
     end)}
  end

  test "17. The scope", c do
    {hidden, a, b} = ready(c)
    # Simulate clearing failure without asking the manager to set the wait.
    stored_wait(c, a, hidden)

    p = preview(c)
    assert p.leftovers == [%{task: a, on: hidden, reason: "complete"}]

    before = unchanged_by_sort(c, a, b)
    assert :ok = sort(c, p)
    assert unchanged_by_sort(c, a, b) == before
    assert entry(c).tasks == [b, a]
    {batch_lines, task_lines} = Enum.split_with(elem(record(c), 3), &is_nil(&1.task))
    assert [%{batch: 1}] = batch_lines
    assert Enum.sort(Enum.map(task_lines, & &1.task)) == Enum.sort([a, b])
  end

  test "18. A close races Apply", c do
    {_, _, b} = ready(c)
    race(c, "dropped", fn -> Sunna.queue_drop(c.h, b, "done", c.me) end)
  end

  test "18. Finishing the last step races Apply", c do
    {_, _, b} = ready(c)
    race(c, "complete", fn -> Sunna.queue_finish(c.h, b, "#{b}.1", %{note: "done"}, c.me) end)
  end

  test "19. An archive races Apply", c do
    {_, a, _} = ready(c)
    race(c, "archived", fn -> Sunna.queue_archive(c.h, a, "mistake", c.me) end)
  end

  test "20. A reopen races Apply", c do
    {hidden, _, _} = ready(c)
    race(c, "reopened", fn -> Sunna.queue_reopen(c.h, hidden, "#{hidden}.1", "again", c.me) end)
  end

  test "21. A label change races Apply on a rule batch", c do
    [a, b, d] = Enum.map(1..3, &open(c, &1))
    label = fn t -> board(c, "task_labels", %{"task" => t, "add" => ["bug"]}) end
    label.(a)
    label.(b)
    rule = %{"rule" => "label = bug"}
    token = board(c, "batch_preview", rule).preview
    n = board(c, "batch_make", Map.put(rule, "preview", token)).batch
    :ok = wait(c, a, b)
    {:ok, p} = Sunna.queue_sort_preview(c.h, n)

    {task, expected} =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        task = Task.async(fn -> Sunna.queue_apply_sort(c.h, n, body(p), c.w) end)
        assert eventually(fn -> waiting_for_lock?(task.pid) end)
        label.(d)
        {task, record(c)}
      end)

    assert {:error, %{kind: :sunna_queue_sort_changed, details: details, remedy: remedy}} =
             Task.await(task, @timeout)

    joined = Enum.find(rows(c, S.History), &(&1.task == d and &1.what == "joined batch #{n}"))

    assert details[:named] =~
             "task ##{d} joined batch #{n} by witness:#{c.h} at #{DateTime.to_iso8601(joined.at)}"

    assert remedy =~ "Recompute"
    assert record(c) == expected

    # Rejoining at the tail changes the order with exactly the same set.
    {:ok, before} = Sunna.queue_sort_preview(c.h, n)
    board(c, "task_labels", %{"task" => a, "remove" => ["bug"]})

    # Check the other direction too. A label write must wait while
    # Apply holds the lock, even when it would restore the same set.
    rejoin =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        move = Task.async(fn -> label.(a) end)
        assert eventually(fn -> waiting_for_lock?(move.pid) end)
        move
      end)

    assert %{ok: true} = Task.await(rejoin, @timeout)

    assert {:error, %{kind: :sunna_queue_sort_changed, details: changed}} =
             Sunna.queue_apply_sort(c.h, n, body(before), c.w)

    assert changed[:named] =~ "task ##{a} joined batch #{n}"
    assert {:ok, %{members: [^b, ^d, ^a]}} = Sunna.queue_sort_preview(c.h, n)
  end

  # The mover already holds the household lock. Wait for Apply's
  # optimistic read to finish and its process to contend for that same
  # lock before making the move. No sleeps or assumptions about timing.
  defp race(c, what, move) do
    p = preview(c)
    # The competing move itself advances the rule preview input (#233).
    {[state], batches, ranks, history} = record(c)
    # Archiving a live task drops it first.
    revisions = Map.update!(state.input_revisions, "status", &(&1 + 1))
    revisions = if what == "archived", do: Map.put(revisions, "archive", 1), else: revisions
    expected = {[%{state | input_revisions: revisions}], batches, ranks, history}

    task =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        task = Task.async(fn -> sort(c, p) end)
        assert eventually(fn -> waiting_for_lock?(task.pid) end)
        assert :ok = move.()
        task
      end)

    assert {:error, %{kind: :sunna_queue_sort_changed, details: details, remedy: remedy}} =
             Task.await(task, @timeout)

    assert details[:named] =~ what
    assert details[:named] =~ c.me.id
    assert details[:named] =~ " at "
    assert remedy =~ "Recompute"
    assert record(c) == expected
  end

  defp waiting_for_lock?(pid) do
    case Process.info(pid, :current_stacktrace) do
      {:current_stacktrace, stack} -> Enum.any?(stack, fn {mod, _, _, _} -> mod == :global end)
      nil -> false
    end
  end

  test "the queue stream rejects an arrangement racing the write", c do
    {_, a, b} = ready(c)
    p = preview(c)

    {task, after_arrange} =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        task = Task.async(fn -> sort(c, p) end)
        assert eventually(fn -> waiting_for_lock?(task.pid) end)
        assert :ok = arrange(c, [b, a])
        {task, record(c)}
      end)

    assert {:error, %{site: :sunna_queue_sort_order_changed, details: details}} =
             Task.await(task, @timeout)

    assert details[:named] =~ "arranged by witness:#{c.h}"
    assert record(c) == after_arrange
  end

  test "lock contention refuses Apply by name but lets a note through", c do
    {_, a, _} = ready(c)
    p = preview(c)

    :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
      note = Task.async(fn -> Service.note_task(c.h, a, "progress", c.me) end)
      assert :ok = Task.await(note, @timeout)
      task = Task.async(fn -> sort(c, p) end)

      assert {:error, %{kind: :sunna_queue_lock_busy, site: :sunna_queue_household_lock}} =
               Task.await(task, @timeout)
    end)

    assert preview(c) == p
  end

  # The races above hold the lock themselves. These independent movers
  # exercise the other direction. Drop and settlement pass through the
  # same locked dispatch_move clause as finish, archive and reopen.
  test "task moves wait for Apply's critical section", c do
    {hidden, a, b} = ready(c)

    tasks =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        moves = [
          Task.async(fn -> Sunna.queue_finish(c.h, b, "#{b}.1", %{note: "done"}, c.me) end),
          Task.async(fn -> Sunna.queue_archive(c.h, a, "mistake", c.me) end),
          Task.async(fn -> Sunna.queue_reopen(c.h, hidden, "#{hidden}.1", "again", c.me) end)
        ]

        assert eventually(fn -> Enum.all?(moves, &waiting_for_lock?(&1.pid)) end)
        assert entry(c).tasks == [a, b]
        moves
      end)

    assert Task.await_many(tasks, @timeout) == [:ok, :ok, :ok]
  end

  test "opening, board changes and marks contend for the same household lock", c do
    a = open(c, 1)
    :ok = arrange(c, [a])

    moves =
      :global.trans({{:"Elixir.Oneiroi.Sunna.Queues", :waits, c.h}, self()}, fn ->
        moves = [
          Task.async(fn -> open(c, 2) end),
          Task.async(fn -> board(c, "batch_delete", %{"batch" => 1, "note" => "release"}) end),
          Task.async(fn -> board(c, "task_labels", %{"task" => a, "add" => ["bug"]}) end),
          Task.async(fn -> board(c, "mark", %{"task" => a, "question" => "Still needed?"}) end)
        ]

        assert eventually(fn -> Enum.all?(moves, &waiting_for_lock?(&1.pid)) end)
        assert entry(c).tasks == [a]
        moves
      end)

    assert [2, %{ok: true}, %{ok: true}, %{ok: true}] = Task.await_many(moves, @timeout)
  end

  test "a cleared wait invalidates the proposal even after an unrelated arrangement", c do
    {_, a, b} = ready(c)
    p = preview(c)
    :ok = Sunna.queue_task_unwait(c.h, a, b, "no longer needed", c.me)
    :ok = Sunna.queue_arrange(c.h, [%{"task" => open(c, 160)}], c.w)
    stale(c, p, c.me, "cleared")
  end

  test "a stored cycle blocks a direct Apply and leaves its waits in place", c do
    {_, a, b} = ready(c)

    stored_wait(c, b, a)

    before = {record(c), rows(c, S.TaskWait)}
    p = preview(c)
    assert p.cycles == [[a, b, a]]
    assert {:error, %{details: details}} = sort(c, p)
    assert details[:named] =~ "cycle"
    assert {record(c), rows(c, S.TaskWait)} == before
  end

  test "malformed inputs name the offending argument", c do
    ready(c)
    good = body(preview(c))

    for {key, value} <- [
          {"members", ["1"]},
          {"waits", [[2]]},
          {"leftovers", nil},
          {"proposed", [2, 1]}
        ] do
      assert {:error, %{details: details}} =
               Sunna.queue_apply_sort(c.h, 1, Map.put(good, key, value), c.w)

      assert details[:named] =~ key
    end
  end
end
