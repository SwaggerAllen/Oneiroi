defmodule Oneiroi.Sunna.BatchSortTest do
  @moduledoc "Dependency Apply against real queue and task streams (sunna#244 and sunna#247)."
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queues
  alias Oneiroi.Sunna.QueueStore, as: S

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
      Sunna.queue_open_task(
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

  test "Apply checks even a line that joined after the hand arrangement", c do
    ready(c)
    newcomer = Fixtures.resident!(%{id: c.h})

    job = [
      worker: Oneiroi.Sunna.WorkWorker,
      args: %{"resident_id" => newcomer.id, "turn" => "check"}
    ]

    refute_enqueued(job)
    assert :ok = sort(c, preview(c))
    assert_enqueued(job)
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

    assert {:error, %{site: :sunna_queue_backlog_witness_only}} =
             Sunna.queue_apply_sort(c.h, 1, body(p), c.me)

    assert record(c) == before
  end

  test "17. The scope", c do
    {hidden, a, b} = ready(c)
    # Simulate clearing failure without asking the manager to set the wait.
    stored_wait(c, a, hidden)

    p = preview(c)
    assert p.leftovers == [%{task: a, on: hidden, reason: "complete"}]

    snapshot = fn ->
      {rows(c, S.Activity), rows(c, S.TaskWait),
       Enum.map(rows(c, S.Batch), &Map.delete(&1, :last_sort)),
       Enum.map(rows(c, S.Task), fn t ->
         if t.number in [a, b], do: Map.delete(t, :rank), else: t
       end)}
    end

    before = snapshot.()
    assert :ok = sort(c, p)
    assert snapshot.() == before
    assert entry(c).tasks == [b, a]
    assert length(elem(record(c), 3)) == 2
  end

  test "18. A close races Apply", c do
    {_, _, b} = ready(c)
    race(c, "dropped", fn -> Sunna.queue_drop(c.h, b, "done", c.me) end)
  end

  test "19. An archive races Apply", c do
    {_, a, _} = ready(c)
    race(c, "archived", fn -> Sunna.queue_archive(c.h, a, "mistake", c.me) end)
  end

  test "20. A reopen races Apply", c do
    {hidden, _, _} = ready(c)
    race(c, "reopened", fn -> Sunna.queue_reopen(c.h, hidden, "#{hidden}.1", "again", c.me) end)
  end

  # The mover already holds the household lock. Wait for Apply's
  # optimistic read to finish and its process to contend for that same
  # lock before making the move. No sleeps or assumptions about timing.
  defp race(c, what, move) do
    p = preview(c)
    before = record(c)

    task =
      :global.trans({{Queues, :waits, c.h}, self()}, fn ->
        task = Task.async(fn -> sort(c, p) end)
        assert eventually(fn -> waiting_for_lock?(task.pid) end)
        assert :ok = move.()
        task
      end)

    assert {:error, %{kind: :sunna_queue_sort_changed, details: details, remedy: remedy}} =
             Task.await(task)

    assert details[:named] =~ what
    assert details[:named] =~ c.me.id
    assert details[:named] =~ " at "
    assert remedy =~ "Recompute"
    assert record(c) == before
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
      :global.trans({{Queues, :waits, c.h}, self()}, fn ->
        task = Task.async(fn -> sort(c, p) end)
        assert eventually(fn -> waiting_for_lock?(task.pid) end)
        assert :ok = arrange(c, [b, a])
        {task, record(c)}
      end)

    assert {:error, %{site: :sunna_queue_sort_order_changed, details: details}} = Task.await(task)
    assert details[:named] =~ "arranged by witness:#{c.h}"
    assert record(c) == after_arrange
  end

  test "task moves wait for Apply's critical section", c do
    {hidden, a, b} = ready(c)

    tasks =
      :global.trans({{Queues, :waits, c.h}, self()}, fn ->
        moves = [
          Task.async(fn -> Sunna.queue_finish(c.h, b, "#{b}.1", %{note: "done"}, c.me) end),
          Task.async(fn -> Sunna.queue_archive(c.h, a, "mistake", c.me) end),
          Task.async(fn -> Sunna.queue_reopen(c.h, hidden, "#{hidden}.1", "again", c.me) end)
        ]

        assert eventually(fn -> Enum.all?(moves, &waiting_for_lock?(&1.pid)) end)
        assert entry(c).tasks == [a, b]
        moves
      end)

    assert Task.await_many(tasks) == [:ok, :ok, :ok]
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
