defmodule Oneiroi.Sunna.ResidentTriageJoinTest do
  @moduledoc """
  Resident triage joined to T153's triage (sunna/queue#20, sunna/backlog#5,
  sunna/backlog#11): a task in triage takes labels and a priority from
  our acts but no placement, move, bulk reset or bulk drop, and is left
  out of the flat list; a resident's accept is held to never
  unscheduling, and one into an open hand batch counts as her own
  placement there.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna

  @main %{conversation: "k-main", surface: "main"}
  @session %{conversation: "k-session", surface: "session"}

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    other = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    Fixtures.agreed!(other.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    %{
      id: resident.id,
      h: h,
      me: me,
      scarlett: Actor.new(:resident, other.id, "fake/model"),
      andrew: andrew
    }
  end

  defp attrs(c, slug, extra \\ %{}) do
    Map.merge(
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
      extra
    )
  end

  # A task in the backlog, as staging's tests open one.
  defp open(c, slug) do
    {:ok, n} = Fixtures.queue_open_task(c.h, attrs(c, slug), c.me)
    n
  end

  # A task she files, in triage.
  defp filed(c, slug, extra \\ %{}) do
    {:ok, n} = Sunna.queue_open_task(c.h, attrs(c, slug, extra), c.me)
    assert Sunna.queue_task(c.h, n).task.triage == "open"
    n
  end

  defp keys(%{} = m), do: Map.new(m, fn {k, v} -> {to_string(k), keys(v)} end)
  defp keys(l) when is_list(l), do: Enum.map(l, &keys/1)
  defp keys(v), do: v

  defp action(c, name, args, actor), do: Sunna.queue_action(c.h, name, keys(args), actor, [])

  defp ok(c, name, args, actor \\ nil) do
    assert {:ok, result} = action(c, name, args, actor || c.me)
    result
  end

  defp refused(c, name, args, actor \\ nil) do
    assert {:error, e} = action(c, name, args, actor || c.me)
    e.details[:named] || e.meaning
  end

  defp lines(c, groups, actor \\ nil), do: ok(c, "bulk", %{groups: groups}, actor).lines
  defp hand(c, name), do: ok(c, "batch_make", %{name: name}, c.andrew).batch
  defp arrange(c, entries), do: :ok = Sunna.queue_arrange(c.h, keys(entries), c.andrew)
  defp task(c, n), do: Sunna.queue_task(c.h, n).task

  defp open?(c, n) do
    Enum.any?(Sunna.queue_backlog(c.h).entries, fn
      %{kind: "batch", open: true, tasks: ts} -> n in Enum.map(ts, &number/1)
      %{kind: "task", number: ^n, open: true} -> true
      _ -> false
    end)
  end

  defp number(%{number: n}), do: n
  defp number(n), do: n

  defp accept(c, n, a, actor \\ nil, ctx \\ @main),
    do:
      Sunna.queue_triage_accept(c.h, n, Map.merge(%{labels: ["feature"]}, a), actor || c.me, ctx)

  # ---- item 9: tasks in triage and our acts ----

  test "a task in triage takes a priority and labels, singly and in bulk, from any resident", c do
    n = filed(c, "filed")

    # Another resident's: her right on a live task reaches a task in triage.
    assert %{changed: true} = ok(c, "task_priority", %{task: n, priority: 2}, c.scarlett)
    assert {:ok, _} = action(c, "task_labels", %{task: n, add: ["bug"]}, c.scarlett)
    assert %{priority: 2, labels: ["bug"], triage: "open"} = task(c, n)

    assert [
             %{task: ^n, change: "add feature", result: "done"},
             %{task: ^n, change: "priority 3", result: "done"}
           ] = lines(c, [%{tasks: [n], priority: 3, add: ["feature"]}])

    assert [%{result: "unchanged"}, %{result: "unchanged"}] =
             lines(c, [%{tasks: [n], priority: 3, add: ["feature"]}])

    assert %{priority: 3, labels: ["bug", "feature"], triage: "open"} = task(c, n)
  end

  test "a placement, move, reset or drop of a task in triage is refused, pointing to triage's acts",
       c do
    top = open(c, "top")
    n = filed(c, "filed")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [], open: true}])

    for actor <- [c.me, c.andrew] do
      placed = refused(c, "batch_place", %{batch: b, tasks: [n]}, actor)
      assert placed =~ ~s{queue (action: "triage_accept")}
      assert refused(c, "batch_unplace", %{tasks: [n]}, actor) =~ "in triage"

      assert refused(c, "backlog_move", %{task: n, to: "top"}, actor) =~
               ~s{queue (action: "triage_accept")}

      # Named as calls, so the verb grammar spells them its way (brain/tools#10).
      verbs = Verbs.respell(placed)
      for tool <- ~w(accept_filing fold_filing drop_filing), do: assert(verbs =~ tool)
      refute verbs =~ "queue (action:"

      out =
        lines(
          c,
          [
            %{tasks: [n], batch: b},
            %{tasks: [n], out: true},
            %{tasks: [n], template: "spot-fix"},
            %{tasks: [n], drop: "not needed"}
          ],
          actor
        )

      assert length(out) == 4
      for line <- out, do: assert(%{result: "refused", reason: "T" <> _} = line)
      assert Enum.all?(out, &(&1.reason =~ ~s{queue (action: "triage_drop")}))
    end

    assert %{triage: "open", status: "open", batch: nil} = task(c, n)

    # Her own single drop stays her withdrawal.
    :ok = Sunna.queue_drop(c.h, n, "withdrawn", c.me)
    assert task(c, n).status == "dropped"
  end

  test "the flat list leaves a task in triage out", c do
    top = open(c, "top")
    n = filed(c, "filed")
    list = ok(c, "task_list", %{})
    assert Enum.map(list.tasks, & &1.number) == [top]
    refute n in Enum.map(list.tasks, & &1.number)
    assert list.total == 1
  end

  # ---- item 10: never unschedule, and accept ----

  test "her accept into an empty closed batch above the entry open only because it is first is refused",
       c do
    first = open(c, "first")
    empty = hand(c, "empty")
    arrange(c, [%{batch: empty, tasks: [], open: false}, %{task: first, open: false}])
    assert open?(c, first)
    n = filed(c, "filed")

    assert {:error, e} = accept(c, n, %{batch: empty})
    assert e.details[:named] =~ "T#{first} is open and would be closed"
    assert task(c, n).triage == "open"
    assert open?(c, first)

    # A delegated session's accept is held the same way.
    assert {:error, e} = accept(c, n, %{batch: empty}, c.me, @session)
    assert e.details[:named] =~ "T#{first}"
    assert task(c, n).triage == "open"

    # The witness's is not.
    assert {:ok, _} = accept(c, n, %{batch: empty}, c.andrew)
    assert task(c, n).batch == empty
    refute open?(c, first)
  end

  test "in a bulk accept only the accept that would close an entry is refused", c do
    first = open(c, "first")
    empty = hand(c, "empty")
    below = hand(c, "below")

    arrange(c, [
      %{batch: empty, tasks: [], open: false},
      %{task: first, open: false},
      %{batch: below, tasks: [], open: false}
    ])

    closer = filed(c, "closer", %{batch: empty})
    fine = filed(c, "fine", %{batch: below})

    assert [{^closer, {:error, e}}, {^fine, {:ok, _}}] =
             Sunna.queue_triage_accept_many(
               c.h,
               [closer, fine],
               %{labels: ["feature"]},
               c.me,
               @main
             )

    assert e.details[:named] =~ "T#{first}"
    assert task(c, closer).triage == "open"
    assert %{triage: "accepted", batch: ^below} = task(c, fine)
    assert open?(c, first)
  end

  # ---- item 11: her own scheduling, and accept ----

  test "a task she accepts into an open hand batch is hers to take out again", c do
    top = open(c, "top")
    b = hand(c, "twelve")
    arrange(c, [%{task: top, open: true}, %{batch: b, tasks: [], open: true}])

    n = filed(c, "hers")
    assert {:ok, _} = accept(c, n, %{batch: b})
    assert open?(c, n)
    assert %{moved: [%{"to" => "loose"}]} = ok(c, "batch_unplace", %{tasks: [n]})
    refute open?(c, n)

    # The witness's accept is not her placement.
    m = filed(c, "his")
    assert {:ok, _} = accept(c, m, %{batch: b}, c.andrew)
    assert open?(c, m)
    assert refused(c, "batch_unplace", %{tasks: [m]}) =~ "T#{m}"
  end
end
