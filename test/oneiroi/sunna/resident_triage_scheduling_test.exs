defmodule Oneiroi.Sunna.ResidentTriageSchedulingTest do
  @moduledoc """
  Her own scheduling, exactly as narrow as sunna/backlog#5 writes it: the
  record ends when anyone else moves that task or that batch, or the task
  leaves the batch by any route, and another entry moved past it ends
  nothing; and a move's history only on the batches it changed.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.State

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

  defp backlog(c), do: Sunna.queue_backlog(c.h)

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

  defp priority(c, n, p, actor),
    do: action(c, "task_priority", %{task: n, priority: p}, actor)

  # Her batch twelve, closed, holding the given tasks, below an open top
  # entry and a loose task; she opens it, so its tasks are hers.
  defp hers(c, count \\ 1) do
    top = open(c, "top")
    tasks = many(c, count, "mine")
    other = open(c, "other")
    b = hand(c, "twelve")

    arrange(c, [
      %{task: top, open: true},
      %{batch: b, tasks: tasks, open: false},
      %{task: other, open: false}
    ])

    ok(c, "batch_open", %{batch: b})
    for n <- tasks, do: assert(open?(c, n))
    %{top: top, tasks: tasks, other: other, batch: b}
  end

  defp entries(c, order) do
    for {kind, n, open} <- order do
      case kind do
        :batch -> %{batch: n, tasks: members(c, n), open: open}
        :task -> %{task: n, open: open}
      end
    end
  end

  describe "her own scheduling ends on anyone else's move of that task or batch" do
    test "the witness moves her batch in the backlog by a whole arrangement: hers no longer", c do
      s = hers(c)
      extra = open(c, "extra")

      arrange(
        c,
        entries(c, [
          {:task, s.top, true},
          {:task, s.other, false},
          {:task, extra, false},
          {:batch, s.batch, true}
        ])
      )

      [n] = s.tasks
      assert refused(c, "batch_close", %{batch: s.batch}) =~ "T#{n}"
      assert open?(c, n)
    end

    test "the witness moves her batch by a move: hers no longer", c do
      s = hers(c)
      ok(c, "backlog_move", %{batch: s.batch, to: "bottom"}, c.andrew)
      [n] = s.tasks
      assert refused(c, "batch_close", %{batch: s.batch}) =~ "T#{n}"
    end

    test "the witness moves one of her tasks within the batch: that one is no longer hers", c do
      s = hers(c, 3)
      [a, b, d] = s.tasks

      arrange(
        c,
        entries(c, [{:task, s.top, true}, {:task, s.other, false}])
        |> List.insert_at(1, %{batch: s.batch, tasks: [b, d, a], open: true})
      )

      words = refused(c, "batch_close", %{batch: s.batch})
      assert words =~ "T#{a} "
      refute words =~ "T#{b} "
      refute words =~ "T#{d} "
      assert open?(c, a)
    end

    test "a swap whose mover cannot be told ends both records", c do
      s = hers(c, 2)
      [a, b] = s.tasks

      arrange(c, [
        %{task: s.top, open: true},
        %{batch: s.batch, tasks: [b, a], open: true},
        %{task: s.other, open: false}
      ])

      words = refused(c, "batch_close", %{batch: s.batch})
      assert words =~ "T#{a} "
      assert words =~ "T#{b} "
    end

    test "the witness places her task again within the batch by a move: hers no longer", c do
      s = hers(c, 2)
      [a, b] = s.tasks
      ok(c, "batch_place", %{batch: s.batch, tasks: [a], after: b}, c.andrew)
      words = refused(c, "batch_close", %{batch: s.batch})
      assert words =~ "T#{a} "
      refute words =~ "T#{b} "
    end

    test "another entry moved past her batch ends nothing, by a move or a whole arrangement", c do
      s = hers(c)
      [far, farther] = many(c, 2, "far")
      ok(c, "backlog_move", %{task: s.other, to: "top"}, c.andrew)

      arrange(
        c,
        entries(c, [
          {:task, far, false},
          {:task, s.other, false},
          {:task, s.top, true},
          {:batch, s.batch, true},
          {:task, farther, false}
        ])
      )

      ok(c, "batch_close", %{batch: s.batch})
      refute open?(c, hd(s.tasks))
    end

    test "a whole arrangement swapping her batch with its neighbour ends her claim", c do
      s = hers(c)
      [n] = s.tasks

      arrange(c, [
        %{task: s.top, open: true},
        %{task: s.other, open: false},
        %{batch: s.batch, tasks: [n], open: true}
      ])

      assert refused(c, "batch_close", %{batch: s.batch}) =~ "T#{n}"
    end

    test "a whole arrangement taking another entry two places past her batch keeps her claim",
         c do
      s = hers(c)
      [n] = s.tasks

      arrange(c, [
        %{task: s.top, open: true},
        %{batch: s.batch, tasks: [n], open: true},
        %{task: s.other, open: false}
      ])

      arrange(c, [
        %{task: s.other, open: false},
        %{task: s.top, open: true},
        %{batch: s.batch, tasks: [n], open: true}
      ])

      ok(c, "batch_close", %{batch: s.batch})
      refute open?(c, n)
    end

    test "a whole arrangement opening or closing another entry, the order unchanged, keeps her claim",
         c do
      s = hers(c)
      [n] = s.tasks

      for open <- [true, false] do
        arrange(c, [
          %{task: s.top, open: true},
          %{batch: s.batch, tasks: [n], open: true},
          %{task: s.other, open: open}
        ])
      end

      ok(c, "batch_close", %{batch: s.batch})
      refute open?(c, n)
    end

    test "a whole arrangement closing and opening her batch, the order unchanged, ends her claim",
         c do
      s = hers(c)
      [n] = s.tasks

      for open <- [false, true] do
        arrange(c, [
          %{task: s.top, open: true},
          %{batch: s.batch, tasks: [n], open: open},
          %{task: s.other, open: false}
        ])
      end

      assert open?(c, n)
      assert refused(c, "batch_close", %{batch: s.batch}) =~ "T#{n}"
    end

    test "her own move of her task within the batch keeps it hers", c do
      s = hers(c, 2)
      [a, b] = s.tasks
      ok(c, "batch_place", %{batch: s.batch, tasks: [a], after: b})
      ok(c, "batch_close", %{batch: s.batch})
      refute open?(c, a)
      refute open?(c, b)
    end
  end

  describe "her own scheduling ends when the task leaves the batch by any route" do
    test "b: the witness takes a rule batch's member out by a label and puts it back", c do
      top = open(c, "top")
      n = open(c, "a")
      ok(c, "task_labels", %{task: n, add: ["bug"]}, c.andrew)
      b = rule(c, "label = bug", c.andrew)
      arrange(c, [%{task: top, open: true}, %{batch: b, tasks: members(c, b), open: false}])
      ok(c, "batch_open", %{batch: b})
      assert open?(c, n)
      ok(c, "task_labels", %{task: n, remove: ["bug"]}, c.andrew)
      ok(c, "task_labels", %{task: n, add: ["bug"]}, c.andrew)
      assert open?(c, n)
      assert refused(c, "batch_close", %{batch: b}) =~ "T#{n}"
    end

    test "b: the witness takes a rule batch's member out by a priority and puts it back", c do
      top = open(c, "top")
      n = open(c, "a")
      {:ok, _} = priority(c, n, 1, c.andrew)
      b = rule(c, "priority = 1", c.andrew)
      arrange(c, [%{task: top, open: true}, %{batch: b, tasks: members(c, b), open: false}])
      ok(c, "batch_open", %{batch: b})
      assert open?(c, n)
      {:ok, _} = priority(c, n, 2, c.andrew)
      {:ok, _} = priority(c, n, 1, c.andrew)
      assert open?(c, n)
      assert refused(c, "batch_close", %{batch: b}) =~ "T#{n}"
    end

    test "c: dropped, restored and placed back in her batch by the witness: hers no longer", c do
      s = hers(c)
      [n] = s.tasks
      :ok = Sunna.queue_drop(c.h, n, "by mistake", c.andrew)
      ok(c, "restore", %{task: n}, c.andrew)
      # Placed back as his Work screen does, by a whole arrangement.
      arrange(c, [
        %{task: s.top, open: true},
        %{batch: s.batch, tasks: [n], open: true},
        %{task: s.other, open: false}
      ])

      assert open?(c, n)
      assert refused(c, "batch_close", %{batch: s.batch}) =~ "T#{n}"
    end

    test "an archive ends the record", c do
      s = hers(c, 2)
      [a, _b] = s.tasks
      assert Map.has_key?(State.get(c.h).scheduled, to_string(a))
      :ok = Sunna.queue_archive(c.h, a, "made by mistake", c.andrew)
      refute Map.has_key?(State.get(c.h).scheduled, to_string(a))
    end
  end

  describe "a move's history" do
    test "a move logs only the batches whose place, state or members it changed", c do
      top = open(c, "top")
      [x, y, z, n] = many(c, 4, "t")
      [one, two, three] = for name <- ~w(one two three), do: hand(c, name)

      arrange(c, [
        %{task: top, open: true},
        %{batch: one, tasks: [x], open: false},
        %{batch: two, tasks: [y], open: false},
        %{batch: three, tasks: [z], open: false}
      ])

      count = fn b ->
        Enum.count(ok(c, "batch", %{batch: b}).history, &(&1.what == "order arranged"))
      end

      before = Map.new([one, two, three], &{&1, count.(&1)})
      since = fn -> Map.new([one, two, three], &{&1, count.(&1) - before[&1]}) end

      ok(c, "batch_place", %{batch: two, tasks: [n]})
      assert since.() == %{one => 0, two => 1, three => 0}

      ok(c, "backlog_move", %{batch: three, to: "bottom"})
      assert since.()[one] == 0
      assert since.()[two] == 1

      ok(c, "batch_open", %{batch: one})
      assert since.()[one] == 1
      assert since.()[two] == 1
    end

    test "a witness's whole arrangement still logs every batch", c do
      top = open(c, "top")
      [one, two] = for name <- ~w(one two), do: hand(c, name)

      arrange(c, [
        %{task: top, open: true},
        %{batch: one, tasks: [], open: false},
        %{batch: two, tasks: [], open: false}
      ])

      count = fn b ->
        Enum.count(ok(c, "batch", %{batch: b}).history, &(&1.what == "order arranged"))
      end

      was = {count.(one), count.(two)}

      arrange(c, [
        %{task: top, open: true},
        %{batch: one, tasks: [], open: false},
        %{batch: two, tasks: [], open: false}
      ])

      assert {count.(one), count.(two)} == {elem(was, 0) + 1, elem(was, 1) + 1}
    end
  end
end
