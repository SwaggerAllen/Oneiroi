defmodule Oneiroi.Sunna.ResidentTriageTest do
  @moduledoc """
  Resident triage (sunna/queue#16 to #21, sunna/backlog#5 to #10,
  brain/queue#2): the forty-five acceptance examples of sunna/queue#21,
  each named "example N", and the two further routes to unscheduling a
  resident's change is held to (a placement into an empty closed batch
  ranked above the entry open only because it is first, and a restore a
  closed rule batch claims there).
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue.Task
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
    %{id: resident.id, h: h, me: me, andrew: andrew, witness: witness}
  end

  # ---- helpers ----

  defp open(c, slug, opts \\ []) do
    who = Keyword.get(opts, :who, c.id)

    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: Keyword.get(opts, :project, "p"),
          slug: slug,
          title: slug,
          outcome: Keyword.get(opts, :outcome, "done"),
          layers: [
            [%{type: "draft", assignee: "resident:#{who}"}],
            [%{type: "review", assignee: "witness:#{c.h}"}]
          ]
        },
        Actor.new(:resident, who, "fake/model")
      )

    n
  end

  defp many(c, count, prefix, opts \\ []),
    do: for(i <- 1..count, do: open(c, "#{prefix}-#{i}", opts))

  defp action(c, name, args, actor, opts \\ []),
    do: Sunna.queue_action(c.h, name, keys(args), actor, opts)

  defp keys(%{} = m), do: Map.new(m, fn {k, v} -> {to_string(k), keys(v)} end)
  defp keys(l) when is_list(l), do: Enum.map(l, &keys/1)
  defp keys(v), do: v

  defp ok(c, name, args, actor \\ nil) do
    assert {:ok, result} = action(c, name, args, actor || c.me)
    result
  end

  defp refused(c, name, args, actor \\ nil, opts \\ []) do
    assert {:error, e} = action(c, name, args, actor || c.me, opts)
    e.details[:named] || e.meaning
  end

  defp task(c, n), do: Sunna.queue_task(c.h, n)
  defp history(c, n), do: task(c, n).history

  defp backlog(c), do: Sunna.queue_backlog(c.h)

  defp entry(c, kind, n),
    do: Enum.find(backlog(c).entries, &(&1.kind == kind and &1.number == n))

  defp open?(c, n) do
    Enum.any?(backlog(c).entries, fn
      %{kind: "batch", open: true, tasks: ts} -> n in Enum.map(ts, &number/1)
      %{kind: "task", number: ^n, open: true} -> true
      _ -> false
    end)
  end

  defp number(%{number: n}), do: n
  defp number(n), do: n

  defp members(c, b), do: Enum.map(ok(c, "batch", %{batch: b}).tasks, & &1.number)

  # A batch of the witness's, arranged where the entries say.
  defp hand(c, name), do: ok(c, "batch_make", %{name: name}, c.andrew).batch

  defp arrange(c, entries), do: :ok = Sunna.queue_arrange(c.h, keys(entries), c.andrew)

  defp rule(c, text, actor, extra \\ %{}) do
    p = ok(c, "batch_preview", Map.merge(%{rule: text}, Map.take(extra, [:position])), actor)
    ok(c, "batch_make", Map.merge(%{rule: text, preview: p.preview}, extra), actor).batch
  end

  defp priority(c, n, p, actor \\ nil),
    do: action(c, "task_priority", %{task: n, priority: p}, actor || c.me)

  defp lines(c, groups, actor \\ nil), do: ok(c, "bulk", %{groups: groups}, actor).lines

  defp started(c, n) do
    :ok = Sunna.queue_take(c.h, n, "#{n}.1", c.me)
  end

  # ---- Reading (sunna/backlog#9) ----

  test "examples 1 and 2: the list reads every live task once, in backlog order, and filters with a count",
       c do
    :ok = Sunna.queue_open_project(c.h, %{slug: "tools", name: "Tools"}, c.me)
    batch = many(c, 8, "b")
    tools = many(c, 31, "t", project: "tools")
    rated = many(c, 5, "r", project: "tools")
    rest = many(c, 60, "x")
    for n <- rated, do: {:ok, _} = priority(c, n, 3)
    b = hand(c, "eight")
    arrange(c, [%{batch: b, tasks: Enum.reverse(batch), open: false}])

    read = fn page, filter ->
      ok(c, "task_list", Map.put(filter, :page, page))
    end

    pages =
      Stream.iterate(1, &(&1 + 1))
      |> Enum.reduce_while([], fn page, acc ->
        r = read.(page, %{})
        if r.last, do: {:halt, acc ++ [r]}, else: {:cont, acc ++ [r]}
      end)

    rows = Enum.flat_map(pages, & &1.tasks)
    numbers = Enum.map(rows, & &1.number)
    assert length(numbers) == 104
    assert Enum.sort(numbers) == Enum.sort(batch ++ tools ++ rated ++ rest)
    assert Enum.filter(numbers, &(&1 in batch)) == Enum.reverse(batch)
    assert Enum.all?(Enum.drop(pages, -1), &(&1.next != nil))
    assert List.last(pages).next == nil

    filtered = read.(1, %{project: "tools", priority: "none", batch: "none"})
    assert filtered.count == 31
    assert filtered.total == 104
    assert Enum.sort(Enum.map(filtered.tasks, & &1.number)) == Enum.sort(Enum.take(tools, 25))

    assert Enum.all?(filtered.tasks, fn t ->
             t.project == "tools" and is_nil(t.priority) and is_nil(t.batch) and
               t.owner == "resident:#{c.id}" and is_list(t.labels) and t.outcome == "done" and
               Map.has_key?(t, :template)
           end)
  end

  # ---- Changing (sunna/queue#16 to #20) ----

  test "examples 3 and 4: one call sets priorities and labels, line by line; sent again, unchanged",
       c do
    _top = open(c, "top")
    twelve = many(c, 12, "a")
    five = many(c, 5, "b")
    groups = [%{tasks: twelve, priority: 4}, %{tasks: five, priority: 2, add: ["bug"]}]
    first = lines(c, groups)
    assert length(first) == 12 + 5 * 2
    assert Enum.all?(first, &(&1.result == "done"))

    for n <- twelve do
      assert task(c, n).task.priority == 4
      assert Enum.any?(history(c, n), &(&1.what =~ "priority"))
    end

    for n <- five do
      assert %{priority: 2, labels: ["bug"]} = task(c, n).task
      assert Enum.any?(history(c, n), &(&1.what == "label bug added"))
    end

    counts = Map.new(twelve ++ five, &{&1, length(history(c, &1))})
    again = lines(c, groups)
    assert length(again) == length(first)
    assert Enum.all?(again, &(&1.result == "unchanged"))
    assert counts == Map.new(twelve ++ five, &{&1, length(history(c, &1))})
  end

  test "example 5: an unknown task is refused on its line and the real ones are done", c do
    _top = open(c, "top")
    three = many(c, 3, "a")
    out = lines(c, [%{tasks: [9999 | three], priority: 1}])
    assert [%{task: 9999, result: "refused", reason: reason} | done] = out
    assert reason =~ "9999"
    assert Enum.map(done, & &1.result) == ["done", "done", "done"]
  end

  test "example 6: a label the set does not hold is refused and the priority is done", c do
    _top = open(c, "top")
    n = open(c, "a")
    out = lines(c, [%{tasks: [n], add: ["sev-1"], priority: 1}])
    assert %{result: "refused", reason: reason} = Enum.find(out, &(&1.change =~ "add"))
    assert reason =~ "sev-1"
    assert %{result: "done"} = Enum.find(out, &(&1.change =~ "priority"))
    assert task(c, n).task.priority == 1
    assert task(c, n).task.labels == []
  end

  test "example 7: priority 3 set to 2 is 2 alone, and the history shows 3 → 2", c do
    _top = open(c, "top")
    n = open(c, "a")
    {:ok, _} = priority(c, n, 3)
    {:ok, _} = priority(c, n, 2)
    assert task(c, n).task.priority == 2
    assert Enum.any?(history(c, n), &(&1.what =~ "3" and &1.what =~ "→ 2"))
  end

  describe "a resident's template reset" do
    setup c do
      layers = fn names ->
        for name <- names, do: [%{name: name, type: "draft", assignee: "resident:#{c.id}"}]
      end

      :ok =
        Sunna.queue_define_template(
          c.h,
          "doc-to-pr",
          %{title: "Doc", layers: layers.(["Draft", "Build"])},
          c.andrew
        )

      :ok =
        Sunna.queue_define_template(
          c.h,
          "spot-fix",
          %{title: "Fix", layers: layers.(["Fix"])},
          c.andrew
        )

      from = fn who ->
        {:ok, n} =
          Fixtures.queue_open_task(
            c.h,
            %{project: "p", slug: "t-#{who}", title: "T", outcome: "done", template: "doc-to-pr"},
            Actor.new(:resident, who, "fake/model")
          )

        n
      end

      %{from: from}
    end

    test "example 8: her unstarted task reset onto spot-fix keeps its labels and priority", c do
      _top = open(c, "top")
      n = c.from.(c.id)
      ok(c, "task_labels", %{task: n, add: ["bug"]})
      {:ok, _} = priority(c, n, 2)
      before = task(c, n).layers |> List.flatten() |> Enum.map(& &1.act_id)
      ok(c, "task_reset", %{task: n, template: "spot-fix"})
      p = task(c, n)
      assert [[%{name: "Fix", act_id: id}]] = p.layers
      refute id in before
      assert %{template: "spot-fix", labels: ["bug"], priority: 2} = p.task
    end

    test "example 9: a reset of a task whose first step is taken is refused in the witness's words",
         c do
      _top = open(c, "top")
      n = c.from.(c.id)
      started(c, n)
      before = task(c, n).layers
      words = refused(c, "task_reset", %{task: n, template: "spot-fix"})
      assert {:error, e} = Sunna.queue_reset_template(c.h, n, nil, "spot-fix", c.andrew)
      assert words == e.details[:named]
      assert words =~ "#{n}.1"
      assert task(c, n).layers == before
    end

    test "example 10: her reset of another resident's task is refused naming the owner; her priority lands",
         c do
      other = Fixtures.resident!(c.witness)
      _top = open(c, "top")
      n = c.from.(other.id)
      # The owner by her name, never her id (sunna/queue#22).
      said = refused(c, "task_reset", %{task: n, template: "spot-fix"})
      assert said =~ "is Lily's"
      refute said =~ "resident:#{other.id}"
      assert {:ok, _} = priority(c, n, 1)
      assert task(c, n).task.priority == 1
    end
  end

  test "examples 11 to 14: her drop names what it released; restore brings it back as it was",
       c do
    _top = open(c, "top")
    n = open(c, "dropped")
    waiter = open(c, "waiter")
    begun = open(c, "begun")
    :ok = Sunna.queue_task_wait(c.h, waiter, n, "needs it", c.me)
    ok(c, "task_labels", %{task: n, add: ["bug"]})
    {:ok, _} = priority(c, n, 4)
    layers = task(c, n).layers
    started(c, begun)

    # Example 11.
    out = lines(c, [%{tasks: [n, begun], drop: "not needed"}])

    assert [%{task: ^n, result: "done", released: [^waiter]}, %{task: ^begun, result: "refused"}] =
             out

    assert task(c, n).task.status == "dropped"
    assert task(c, begun).task.status == "open"

    # Example 12.
    assert {:error, _} = action(c, "bulk", %{groups: [%{tasks: [begun], drop: ""}]}, c.me)

    assert {:error, _} =
             action(c, "bulk", %{groups: [%{tasks: [begun], drop: "x", priority: 1}]}, c.me)

    # Example 13.
    r = ok(c, "restore", %{task: n})
    assert r.released == [waiter]
    p = task(c, n)
    assert %{status: "open", labels: ["bug"], priority: 4} = p.task

    assert Enum.map(List.flatten(p.layers), & &1.act_id) ==
             Enum.map(List.flatten(layers), & &1.act_id)

    assert %{open: false} = entry(c, "task", n)
    assert Sunna.queue_task(c.h, waiter).waits_on == []

    # Example 14.
    assert [%{result: "refused"}] = lines(c, [%{tasks: [begun], drop: "a"}], c.andrew)
    :ok = Sunna.queue_drop(c.h, begun, "a", c.andrew)
    assert task(c, begun).task.status == "dropped"
    assert refused(c, "restore", %{task: begun}) =~ "had started"
  end

  test "a bulk call names at most 50 tasks, and one naming more is refused whole", c do
    assert refused(c, "bulk", %{groups: [%{tasks: Enum.to_list(1..51), priority: 1}]}) =~
             "at most 50"

    _top = open(c, "top")
    assert [%{result: "done"}] = lines(c, [%{tasks: [1], priority: 1}])
  end

  test "example 15: her coder's bulk call is refused, and nothing changes", c do
    _top = open(c, "top")
    n = open(c, "a")

    assert refused(c, "bulk", %{groups: [%{tasks: [n], priority: 1}]}, c.me, coder: true) =~
             "coder"

    assert task(c, n).task.priority == nil
  end

  # ---- Batches and priority (sunna/backlog#5 to #8, #10) ----

  defp priority_batches(c) do
    for p <- 1..5, do: {p, rule(c, "priority = #{p}", c.me)}
  end

  test "example 16: five rule batches by priority each hold the tasks of their level, and none of none",
       c do
    _top = open(c, "top")
    rated = Map.new(1..5, &{&1, open(c, "p#{&1}")})
    bare = open(c, "bare")
    for {p, n} <- rated, do: {:ok, _} = priority(c, n, p)
    batches = priority_batches(c)

    for {p, b} <- batches do
      assert members(c, b) == [rated[p]]
      refute entry(c, "batch", b).open
    end

    refute Enum.any?(batches, fn {_, b} -> bare in members(c, b) end)
  end

  test "example 17: a task in a hand batch set to priority 1 stays there, and the preview lists it as held",
       c do
    _top = open(c, "top")
    n = open(c, "a")
    b = hand(c, "twelve")
    arrange(c, [%{batch: b, tasks: [n], open: false}])
    [{1, one} | _] = priority_batches(c)
    {:ok, _} = priority(c, n, 1)
    assert members(c, b) == [n]
    assert members(c, one) == []
    p = ok(c, "batch_preview", %{batch: one, rule: "priority = 1"})
    assert n in Enum.map(p.held, & &1.number)
  end

  test "example 18: three tasks placed after a task in a closed batch keep her order; nothing else moves",
       c do
    top = open(c, "top")
    [t195, after195] = many(c, 2, "in")
    three = many(c, 3, "placed")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [t195, after195], open: false}])
    before = backlog(c).entries |> Enum.reject(&(&1.kind == "task" and &1.number in three))
    placed = Enum.reverse(three)
    ok(c, "batch_place", %{batch: b, tasks: placed, after: t195})
    assert members(c, b) == [t195 | placed] ++ [after195]

    later =
      backlog(c).entries
      |> Enum.reject(&(&1.kind == "task" and &1.number in three))
      |> Enum.map(&Map.drop(&1, [:tasks, :count, :first]))

    assert later == Enum.map(before, &Map.drop(&1, [:tasks, :count, :first]))
  end

  test "example 19: a placement into a rule batch is refused, saying membership is computed", c do
    _top = open(c, "top")
    n = open(c, "a")
    b = rule(c, "label = bug", c.me)
    assert refused(c, "batch_place", %{batch: b, tasks: [n]}) =~ "computed"
  end

  test "example 20: opening the priority 1 batch opens its tasks, and the line picks them up",
       c do
    blocker = open(c, "top")
    :ok = Sunna.queue_assign(c.h, blocker, "#{blocker}.1", "witness:#{c.h}", "his", c.andrew)
    n = open(c, "a")
    {:ok, _} = priority(c, n, 1)
    [{1, one} | _] = priority_batches(c)
    refute open?(c, n)
    ok(c, "batch_open", %{batch: one})
    assert open?(c, n)
    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(c.id)
  end

  test "example 21: closing a batch the witness opened is refused, and so is moving its task to a closed one",
       c do
    top = open(c, "top")
    t154 = open(c, "t154")
    eleven = hand(c, "eleven")
    twelve = hand(c, "twelve")

    arrange(c, [
      %{task: top, open: true},
      %{batch: eleven, tasks: [t154], open: true},
      %{batch: twelve, tasks: [], open: false}
    ])

    assert refused(c, "batch_close", %{batch: eleven}) =~ "T#{t154}"
    assert refused(c, "batch_place", %{batch: twelve, tasks: [t154]}) =~ "T#{t154}"
    assert open?(c, t154)
  end

  test "example 22: a priority that would close an open task is refused, and nothing changes",
       c do
    top = open(c, "top")
    t248 = open(c, "t248")
    arrange(c, [%{task: top, open: true}, %{task: t248, open: true}])
    _ = priority_batches(c)
    assert {:error, e} = priority(c, t248, 4)
    assert e.details[:named] =~ "T#{t248}"
    assert task(c, t248).task.priority == nil
    assert open?(c, t248)
  end

  test "example 23: another batch above her closed batch that is open only because it is first is refused",
       c do
    [a, b] = many(c, 2, "a")
    first = hand(c, "first")
    second = hand(c, "second")

    arrange(c, [
      %{batch: first, tasks: [a], open: false},
      %{batch: second, tasks: [b], open: false}
    ])

    assert open?(c, a)
    assert refused(c, "backlog_move", %{batch: second, to: "top"}) =~ "T#{a}"
    assert open?(c, a)
  end

  test "example 24: she opens a batch by mistake and closes it again; its history shows both",
       c do
    top = open(c, "top")
    n = open(c, "a")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [n], open: false}])
    ok(c, "batch_open", %{batch: b})
    assert open?(c, n)
    ok(c, "batch_close", %{batch: b})
    refute open?(c, n)
    whats = Enum.map(ok(c, "batch", %{batch: b}).history, & &1.what)
    assert Enum.count(whats, &(&1 =~ "moved")) >= 2
  end

  test "example 25: a batch she opened that the witness then placed a task in is not hers to close",
       c do
    top = open(c, "top")
    [n, t160] = many(c, 2, "a")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [n], open: false}])
    ok(c, "batch_open", %{batch: b})
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [n, t160], open: true}])
    words = refused(c, "batch_close", %{batch: b})
    assert words =~ "T#{t160}"
    refute words =~ "T#{n} "
  end

  test "example 26: an open task she placed in a batch she opened is not hers to close", c do
    top = open(c, "top")
    [n, t248] = many(c, 2, "a")
    b = hand(c, "twelve")

    arrange(c, [
      %{task: top, open: true},
      %{task: t248, open: true},
      %{batch: b, tasks: [n], open: false}
    ])

    ok(c, "batch_open", %{batch: b})
    ok(c, "batch_place", %{batch: b, tasks: [t248]})
    assert refused(c, "batch_close", %{batch: b}) =~ "T#{t248}"
  end

  test "example 27: her move lands while the witness drags; his save is refused as stale", c do
    top = open(c, "top")
    n = open(c, "a")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [], open: false}])
    read = backlog(c).revision
    ok(c, "batch_place", %{batch: b, tasks: [n]})

    assert {:error, _} =
             Sunna.queue_arrange(
               c.h,
               keys([%{batch: b, tasks: [], open: true}, %{task: top, open: true}]),
               c.andrew,
               read
             )

    assert members(c, b) == [n]
  end

  test "example 28: her Apply of a sort is refused, only a witness applies one; the preview reads",
       c do
    [a, b] = many(c, 2, "a")
    batch = hand(c, "one")
    arrange(c, [%{batch: batch, tasks: [a, b], open: true}])
    :ok = Sunna.queue_task_wait(c.h, a, b, "after", c.me)
    assert {:ok, p} = Sunna.queue_sort_preview(c.h, batch)

    body = p |> Map.take([:members, :waits, :leftovers]) |> Jason.encode!() |> Jason.decode!()

    assert {:error, e} = Sunna.queue_apply_sort(c.h, batch, body, c.me)
    assert e.details[:named] =~ "Only a witness applies a sort"
    assert {:ok, %{proposed: [^b, ^a]}} = Sunna.queue_sort_preview(c.h, batch)
    assert members(c, batch) == [a, b]
  end

  # ---- The witness's look (sunna/queue#20, #16, #19) ----

  test "examples 29 and 31: ninety tasks triaged wait on nobody and ring no bell", c do
    _top = open(c, "top")
    ninety = many(c, 90, "a")
    me = "witness:#{c.h}"

    acts = fn ->
      Sunna.queue_waiting_on(c.h, me)
      |> Map.new(fn {k, v} -> {k, Enum.map(List.wrap(v), &Map.get(&1, :act))} end)
    end

    waiting = acts.()
    notices = Sunna.queue_witness_notices(c.h, c.h)
    {first, second} = Enum.split(ninety, 45)
    lines(c, [%{tasks: first, priority: 3, add: ["feature"]}])
    lines(c, [%{tasks: second, priority: 5}])
    assert acts.() == waiting
    assert Sunna.queue_witness_notices(c.h, c.h) == notices

    rows = ok(c, "task_list", %{priority: 3}).count
    assert rows == 45
  end

  test "example 30: the witness sets a priority from 5 to 3 and the history names him", c do
    _top = open(c, "top")
    n = open(c, "a")
    {:ok, _} = priority(c, n, 5)
    {:ok, _} = priority(c, n, 3, c.andrew)
    line = Enum.find(history(c, n), &(&1.what =~ "→ 3"))
    assert line.what =~ "5"
    assert line.actor_kind == "witness"
  end

  test "example 32: triage while the queue is paused applies and starts nothing", c do
    blocker = open(c, "top")
    :ok = Sunna.queue_assign(c.h, blocker, "#{blocker}.1", "witness:#{c.h}", "his", c.andrew)
    n = open(c, "a")
    {:ok, _} = priority(c, n, 1)
    [{1, one} | _] = priority_batches(c)
    :ok = Sunna.queue_pause(c.h, "looking", c.andrew)
    ok(c, "batch_open", %{batch: one})
    assert open?(c, n)
    refute match?({:started, _}, Loop.check(c.id))
    :ok = Sunna.queue_resume(c.h, "looked", c.andrew)
    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(c.id)
  end

  test "example 33: the witness finds her dropped task in what finished and restores it", c do
    _top = open(c, "top")
    n = open(c, "a")
    lines(c, [%{tasks: [n], drop: "not now"}])
    assert Enum.any?(backlog(c).finished, &(&1.number == n))
    assert Enum.any?(history(c, n), &(&1.note == "not now"))
    ok(c, "restore", %{task: n}, c.andrew)
    assert task(c, n).task.status == "open"
  end

  # ---- Restore, the house queue, the grammar and the coder's read ----

  test "example 34: a standing wait stands with its reason, and the task waits", c do
    _top = open(c, "top")
    t300 = open(c, "t300")
    t301 = open(c, "t301")
    :ok = Sunna.queue_task_wait(c.h, t300, t301, "needs its order", c.me)
    :ok = Sunna.queue_drop(c.h, t300, "later", c.me)
    r = ok(c, "restore", %{task: t300})
    assert [%{"on" => ^t301, "reason" => "needs its order"}] = r.waits_stand
    assert [%{number: ^t301, reason: "needs its order"}] = task(c, t300).waits_on
    assert Enum.any?(history(c, t300), &(&1.what == "restored" and &1.note =~ "T#{t301}"))
  end

  test "example 35: a wait whose target completed while dropped is cleared, named why", c do
    _top = open(c, "top")
    t300 = open(c, "t300")
    t301 = open(c, "t301")
    :ok = Sunna.queue_task_wait(c.h, t300, t301, "needs it", c.me)
    :ok = Sunna.queue_drop(c.h, t300, "later", c.me)
    :ok = Sunna.queue_skip(c.h, t301, "#{t301}.1", "done", c.me)
    :ok = Sunna.queue_skip(c.h, t301, "#{t301}.2", "done", c.andrew)
    assert task(c, t301).task.status == "complete"
    r = ok(c, "restore", %{task: t300})
    assert [%{"on" => ^t301, "why" => why}] = r.waits_cleared
    assert why =~ "completed"
    assert task(c, t300).waits_on == []
  end

  test "example 36: a target dropped and restored while this task was dropped stays cleared", c do
    _top = open(c, "top")
    t300 = open(c, "t300")
    t301 = open(c, "t301")
    :ok = Sunna.queue_task_wait(c.h, t300, t301, "needs it", c.me)
    :ok = Sunna.queue_drop(c.h, t300, "later", c.me)
    :ok = Sunna.queue_drop(c.h, t301, "later", c.me)
    ok(c, "restore", %{task: t301})
    r = ok(c, "restore", %{task: t300})
    assert [%{"on" => ^t301}] = r.waits_cleared
    assert task(c, t300).waits_on == []
  end

  test "examples 37 and 38: an archived task is never restored, dropped first or not", c do
    _top = open(c, "top")
    a = open(c, "a")
    b = open(c, "b")
    :ok = Sunna.queue_drop(c.h, a, "later", c.me)
    :ok = Sunna.queue_archive(c.h, a, "gone", c.me)
    assert refused(c, "restore", %{task: a}) =~ "archived"
    :ok = Sunna.queue_archive(c.h, b, "gone", c.me)
    assert refused(c, "restore", %{task: b}) =~ "archived"
  end

  test "examples 39 and 40: a check-in's and a delegated session's task are refused restore by kind" do
    base = %{owner: "resident:r", status: "dropped", number: 1, dropped_waits: %{}}
    actor = Actor.new(:resident, "r")

    for {extra, kind} <- [
          {%{scheduled: true}, "check-in"},
          {%{session: "s"}, "delegated session"}
        ] do
      state = %Task{tasks: %{1 => Map.merge(base, extra)}}

      command = %C.RestoreTask{
        id: "h",
        task: 1,
        actor: actor,
        at: Clock.now(),
        house: true,
        waits: %{},
        withdrawn: [],
        released: []
      }

      assert {:error, e} = Task.execute(state, command)
      assert e.details[:named] =~ kind
    end
  end

  test "example 43: no priority matches priority != 5 and not priority != none", c do
    _top = open(c, "top")
    n = open(c, "a")
    not5 = rule(c, "priority != 5", c.andrew)
    assert n in members(c, not5)
    ok(c, "batch_delete", %{batch: not5, note: "x"}, c.andrew)
    rated = rule(c, "priority != none", c.andrew)
    refute n in members(c, rated)
  end

  test "example 44: clearing a priority takes a task out of a priority != none batch; hers is refused when that closes it",
       c do
    top = open(c, "top")
    n = open(c, "a")
    m = open(c, "b")
    {:ok, _} = priority(c, n, 2)
    {:ok, _} = priority(c, m, 2)
    rated = rule(c, "priority != none", c.andrew)
    arrange(c, [%{task: top, open: true}, %{batch: rated, tasks: [n, m], open: true}])
    assert {:error, e} = priority(c, n, "none")
    assert e.details[:named] =~ "T#{n}"
    assert {:ok, _} = priority(c, m, "none", c.andrew)
    assert members(c, rated) == [n]
  end

  test "example 45: her coder's flat list is refused, pointing to its backlog read, which answers",
       c do
    _top = open(c, "top")
    assert refused(c, "task_list", %{}, c.me, coder: true) =~ "backlog"
    assert {:ok, %{entries: [_]}} = action(c, "backlog", %{}, c.me, coder: true)
  end

  # ---- The two further routes (letter 3) ----

  test "a placement into an empty closed batch above the entry open only because it is first is refused",
       c do
    [first, n] = many(c, 2, "a")
    empty = hand(c, "empty")
    arrange(c, [%{batch: empty, tasks: [], open: false}, %{task: first, open: false}])
    assert open?(c, first)
    assert refused(c, "batch_place", %{batch: empty, tasks: [n]}) =~ "T#{first}"
    assert members(c, empty) == []
  end

  test "a restore a closed rule batch above the first entry would claim is refused", c do
    [first, n] = many(c, 2, "a")
    {:ok, _} = priority(c, n, 1)
    :ok = Sunna.queue_drop(c.h, n, "later", c.me)
    one = rule(c, "priority = 1", c.andrew, %{position: "top"})
    arrange(c, [%{batch: one, tasks: [], open: false}, %{task: first, open: false}])
    assert open?(c, first)
    assert refused(c, "restore", %{task: n}) =~ "T#{first}"
    assert task(c, n).task.status == "dropped"
    ok(c, "restore", %{task: n}, c.andrew)
    assert members(c, one) == [n]
  end

  # ---- The coder's labels (brain/queue#2, an addition) ----

  test "a label her coder may give as a step's holder is refused when it would close an open task",
       c do
    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(c.id, "laptop", [c.h], Actor.new(:resident, c.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: "coded",
          title: "Coded",
          outcome: "done",
          owner: "witness:#{c.h}",
          layers: [[%{type: "implement", assignee: "coder:#{c.id}", artifact: "pr"}]]
        },
        c.andrew
      )

    top = open(c, "top")
    _ = rule(c, "label = bug", c.andrew)
    arrange(c, [%{task: top, open: true}, %{task: n, open: true}])
    assert open?(c, n)
    coder = [coder: true]
    assert {:ok, _} = action(c, "task_labels", %{task: n, add: ["feature"]}, c.me, coder)
    assert {:error, e} = action(c, "task_labels", %{task: n, add: ["bug"]}, c.me, coder)
    assert e.details[:named] =~ "T#{n}"
    assert task(c, n).task.labels == ["feature"]
  end

  test "her coder gains no labelling by her wider right", c do
    _top = open(c, "top")
    other = Fixtures.resident!(c.witness)
    n = open(c, "theirs", who: other.id)
    assert {:ok, _} = action(c, "task_labels", %{task: n, add: ["bug"]}, c.me)

    assert {:error, _} =
             action(c, "task_labels", %{task: n, remove: ["bug"]}, c.me, coder: true)

    assert task(c, n).task.labels == ["bug"]
  end
end
