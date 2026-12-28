defmodule Oneiroi.Sunna.ResidentTriageBulkTest do
  @moduledoc """
  The bulk call's placements and its value checks (sunna/queue#20,
  sunna/backlog#5): a group's tasks land in the batch in the order
  given, after the place it names, a refused one skipped; a task reads
  unchanged only when it is already there or no place is named; and a
  malformed value in any group refuses the whole call, naming the group
  and the field, before anything changes.
  """
  # the bulk call takes the household lock, as resident_triage_test.exs
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna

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

  # ---- helpers (as resident_triage_test.exs has them) ----

  defp open(c, slug) do
    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: "p",
          slug: slug,
          title: slug,
          outcome: "done",
          layers: [
            [%{type: "draft", assignee: "resident:#{c.id}"}],
            [%{type: "review", assignee: "witness:#{c.h}"}]
          ]
        },
        c.me
      )

    n
  end

  defp many(c, count, prefix), do: for(i <- 1..count, do: open(c, "#{prefix}-#{i}"))

  defp action(c, name, args, actor),
    do: Sunna.queue_action(c.h, name, keys(args), actor)

  defp keys(%{} = m), do: Map.new(m, fn {k, v} -> {to_string(k), keys(v)} end)
  defp keys(l) when is_list(l), do: Enum.map(l, &keys/1)
  defp keys(v), do: v

  defp ok(c, name, args, actor \\ nil) do
    assert {:ok, result} = action(c, name, args, actor || c.me)
    result
  end

  defp refused(c, groups) do
    assert {:error, e} = action(c, "bulk", %{groups: groups}, c.me)
    e.details[:named] || e.meaning
  end

  defp task(c, n), do: Sunna.queue_task(c.h, n)
  defp history(c, n), do: task(c, n).history

  defp members(c, b), do: Enum.map(ok(c, "batch", %{batch: b}).tasks, & &1.number)

  defp hand(c, name), do: ok(c, "batch_make", %{name: name}, c.andrew).batch

  defp arrange(c, entries), do: :ok = Sunna.queue_arrange(c.h, keys(entries), c.andrew)

  defp lines(c, groups), do: ok(c, "bulk", %{groups: groups}).lines

  defp results(lines), do: Enum.map(lines, &{&1.task, &1.result})

  # A batch of the witness's, closed, holding `inside` in that order,
  # below an open loose task.
  defp batch_of(c, inside) do
    top = open(c, "top")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: inside, open: false}])
    b
  end

  # ---- where a bulk placement lands (sunna/queue#20, sunna/backlog#5) ----

  test "a group placed after a task lands in the order given, directly after it", c do
    [x, y] = many(c, 2, "in")
    [a, b2, d] = many(c, 3, "placed")
    b = batch_of(c, [x, y])
    out = lines(c, [%{tasks: [a, b2, d], batch: b, after: x}])
    assert results(out) == [{a, "done"}, {b2, "done"}, {d, "done"}]
    assert members(c, b) == [x, a, b2, d, y]
  end

  test "a group placed at the top lands first, in the order given", c do
    [x, y] = many(c, 2, "in")
    [a, b2, d] = many(c, 3, "placed")
    b = batch_of(c, [x, y])
    out = lines(c, [%{tasks: [a, b2, d], batch: b, at: "top"}])
    assert results(out) == [{a, "done"}, {b2, "done"}, {d, "done"}]
    assert members(c, b) == [a, b2, d, x, y]
  end

  test "a group placed at the bottom lands last, in the order given", c do
    [x, y] = many(c, 2, "in")
    [a, b2, d] = many(c, 3, "placed")
    b = batch_of(c, [x, y])
    lines(c, [%{tasks: [a, b2, d], batch: b, at: "bottom"}])
    assert members(c, b) == [x, y, a, b2, d]
  end

  test "a refused task in the middle is skipped, and the rest keep their order", c do
    [x, y] = many(c, 2, "in")
    [a, d] = many(c, 2, "placed")
    b = batch_of(c, [x, y])
    out = lines(c, [%{tasks: [a, 9999, d], batch: b, after: x}])
    assert results(out) == [{a, "done"}, {9999, "refused"}, {d, "done"}]
    assert members(c, b) == [x, a, d, y]
  end

  test "a task already in the batch elsewhere is moved to the place named, done", c do
    [x, y, a] = many(c, 3, "in")
    d = open(c, "placed")
    b = batch_of(c, [x, y, a])
    out = lines(c, [%{tasks: [a, d], batch: b, after: x}])
    assert results(out) == [{a, "done"}, {d, "done"}]
    assert members(c, b) == [x, a, d, y]
  end

  test "a task already in the batch at the top is moved to the bottom when that is named", c do
    [a, x] = many(c, 2, "in")
    b = batch_of(c, [a, x])
    assert results(lines(c, [%{tasks: [a], batch: b, at: "bottom"}])) == [{a, "done"}]
    assert members(c, b) == [x, a]
  end

  test "a task already at its place reads unchanged, and the next lands after it", c do
    [x, a, y] = many(c, 3, "in")
    d = open(c, "placed")
    b = batch_of(c, [x, a, y])
    count = length(history(c, a))
    out = lines(c, [%{tasks: [a, d], batch: b, after: x}])
    assert results(out) == [{a, "unchanged"}, {d, "done"}]
    assert members(c, b) == [x, a, d, y]
    assert length(history(c, a)) == count
  end

  test "a task at its place once the group's later tasks are set aside reads unchanged", c do
    [x, b2, a, y] = many(c, 4, "in")
    b = batch_of(c, [x, b2, a, y])
    out = lines(c, [%{tasks: [a, b2], batch: b, after: x}])
    assert results(out) == [{a, "unchanged"}, {b2, "done"}]
    assert members(c, b) == [x, a, b2, y]
  end

  test "with no place named, a task already in the batch reads unchanged and newcomers land at the bottom in order",
       c do
    [x, a, y] = many(c, 3, "in")
    [d, e] = many(c, 2, "placed")
    b = batch_of(c, [x, a, y])
    out = lines(c, [%{tasks: [d, a, e], batch: b}])
    assert results(out) == [{d, "done"}, {a, "unchanged"}, {e, "done"}]
    assert members(c, b) == [x, a, y, d, e]
  end

  test "the same placement sent again reads unchanged throughout and adds no history", c do
    [x, y] = many(c, 2, "in")
    [a, b2, d] = many(c, 3, "placed")
    [e, f] = many(c, 2, "topped")
    b = batch_of(c, [x, y])

    groups = [
      %{tasks: [a, b2, d], batch: b, after: x},
      %{tasks: [e, f], batch: b, at: "top"}
    ]

    assert Enum.all?(lines(c, groups), &(&1.result == "done"))
    assert members(c, b) == [e, f, x, a, b2, d, y]
    counts = Map.new([x, y, a, b2, d, e, f], &{&1, length(history(c, &1))})
    again = lines(c, groups)
    assert Enum.all?(again, &(&1.result == "unchanged"))
    assert members(c, b) == [e, f, x, a, b2, d, y]
    assert counts == Map.new([x, y, a, b2, d, e, f], &{&1, length(history(c, &1))})
  end

  # ---- every group's values checked first (sunna/queue#20) ----

  describe "a malformed value refuses the whole call, naming the group and the field" do
    setup c do
      [x, y] = many(c, 2, "in")
      [n, m] = many(c, 2, "placed")
      b = batch_of(c, [x, y])
      %{x: x, n: n, m: m, b: b}
    end

    for {name, bad, field} <- [
          {"at middle", %{batch: :the_batch, at: "middle"}, "at"},
          {"add as text", %{add: "bug"}, "add"},
          {"remove as text", %{remove: "bug"}, "remove"},
          {"out false", %{out: false}, "out"},
          {"batch x", %{batch: "x"}, "batch"},
          {"batch 0", %{batch: 0}, "batch"},
          {"after x", %{batch: :the_batch, after: "x"}, "after"},
          {"priority 9", %{priority: 9}, "priority"},
          {"template a number", %{template: 7}, "template"}
        ] do
      test "#{name}", %{n: n, m: m, b: b} = c do
        bad =
          Map.new(
            unquote(Macro.escape(bad)),
            &if(elem(&1, 1) == :the_batch, do: {:batch, b}, else: &1)
          )

        groups = [%{tasks: [n], priority: 2}, Map.put(bad, :tasks, [m])]
        reason = refused(c, groups)
        assert reason =~ "Group 2"
        assert reason =~ unquote(field)
        assert reason =~ "nothing changed"
        assert task(c, n).task.priority == nil
        assert task(c, m).task.batch == nil
        assert task(c, m).task.labels == []
      end
    end

    test "out false leaves a task in its batch", %{x: x} = c do
      reason = refused(c, [%{tasks: [x], out: false}])
      assert reason =~ "Group 1"
      assert reason =~ "out"
      assert task(c, x).task.batch != nil
    end
  end

  test "a batch and an after given as number text are read as numbers", c do
    [x, y] = many(c, 2, "in")
    [a, d] = many(c, 2, "placed")
    b = batch_of(c, [x, y])
    out = lines(c, [%{tasks: [a, d], batch: "#{b}", after: "#{x}"}])
    assert results(out) == [{a, "done"}, {d, "done"}]
    assert members(c, b) == [x, a, d, y]
  end

  test "an unknown batch is refused on its line alone, and the group's other change lands", c do
    _top = open(c, "top")
    n = open(c, "a")
    out = lines(c, [%{tasks: [n], priority: 2, batch: 9999}])
    assert %{result: "refused", reason: reason} = Enum.find(out, &(&1.change =~ "batch"))
    assert reason =~ "9999"
    assert %{result: "done"} = Enum.find(out, &(&1.change =~ "priority"))
    assert task(c, n).task.priority == 2
  end
end
