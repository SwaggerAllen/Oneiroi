defmodule Oneiroi.Sunna.BacklogMoveTest do
  @moduledoc """
  What one backlog move costs (sunna/backlog#14, apsu#98): it answers the
  backlog it wrote, its notice names the backlog alone unless a task's
  batch changed, it re-derives no rule batch's members unless an input of
  them moved, and it asks only the lines whose next step it could move.
  """
  # Sync: the work line's jobs and the house's notices are node-wide.
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]
  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  # A house of two residents, a and b, six tasks: t1 to t5 loose and
  # unlabelled, t6 a bug claimed by the rule batch; two hand batches.
  # Each task's one layer holds a step of a's, of b's, or of both.
  defp house do
    witness = Fixtures.account!()
    a = Fixtures.resident!(witness)
    b = Fixtures.resident!(witness)
    for r <- [a, b], do: Fixtures.agreed!(r.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)

    for r <- [a, b] do
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
      on_exit(fn -> File.rm_rf!(dir) end)
      on_exit(fn -> Fake.clear(for: r.id) end)
    end

    me = Actor.new(:resident, a.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    step = fn r -> %{type: "draft", assignee: "resident:#{r.id}"} end
    holders = [[a], [b], [a, b], [b], [a], [a, b]]

    tasks =
      for {who, i} <- Enum.with_index(holders, 1) do
        {:ok, n} =
          Fixtures.queue_open_task(
            h,
            %{
              project: "p",
              slug: "t#{i}",
              title: "t#{i}",
              outcome: "done",
              layers: [Enum.map(who, step)]
            },
            me
          )

        n
      end

    t6 = List.last(tasks)
    {:ok, _} = act(h, "task_labels", %{"task" => t6, "add" => ["bug"]}, andrew)
    {:ok, p} = act(h, "batch_preview", %{"rule" => "label = bug"}, andrew)

    {:ok, %{batch: rule}} =
      act(h, "batch_make", %{"rule" => "label = bug", "preview" => p.preview}, andrew)

    {:ok, b1} = Sunna.queue_make_batch(h, "one", andrew)
    {:ok, b2} = Sunna.queue_make_batch(h, "two", andrew)

    %{
      h: h,
      witness: witness,
      andrew: andrew,
      a: a.id,
      b: b.id,
      tasks: tasks,
      loose: Enum.take(tasks, 5),
      t6: t6,
      rule: rule,
      b1: b1,
      b2: b2
    }
  end

  defp act(h, name, args, actor), do: Sunna.queue_action(h, name, args, actor)

  defp clear_checks,
    do: Oneiroi.Scope.platform(fn -> Oneiroi.Repo.delete_all(Oban.Job) end)

  defp checked do
    for %{args: %{"resident_id" => id, "turn" => "check"}} <- all_enqueued(worker: Worker),
        uniq: true,
        do: id
  end

  defp next(ctx), do: Map.new([ctx.a, ctx.b], &{&1, card_act(Loop.next_card(&1))})
  defp card_act(nil), do: nil
  defp card_act(card), do: card.act

  # One move as the page makes it, on the backlog as it stands: an entry
  # moved to another place, an entry opened or closed, or a loose task
  # put in a hand batch or a hand batch's task put loose.
  defp move_gen do
    one_of([
      tuple({constant(:move), integer(0..8), integer(0..8)}),
      tuple({constant(:flip), integer(0..8)}),
      tuple({constant(:place), integer(0..8), member_of([:b1, :b2])}),
      tuple({constant(:unplace), integer(0..8)}),
      # Through the queue's actions, as a resident's tools and the
      # page's menus make them: a label that moves a task into or out
      # of the rule batch, and a hand batch opened or closed.
      tuple({constant(:label), integer(0..4)}),
      tuple({constant(:switch), member_of([:b1, :b2])})
    ])
  end

  defp current(ctx) do
    for e <- Sunna.queue_backlog(ctx.h).entries do
      if e.kind == "batch",
        do: %{"batch" => e.number, "tasks" => e.tasks, "open" => e.open},
        else: %{"task" => e.number, "open" => e.open}
    end
  end

  defp apply_move(_ctx, entries, {:move, from, to}) do
    {unit, rest} = List.pop_at(entries, rem(from, length(entries)))
    List.insert_at(rest, rem(to, length(entries)), unit)
  end

  defp apply_move(_ctx, entries, {:flip, at}),
    do:
      List.update_at(entries, rem(at, length(entries)), &Map.update!(&1, "open", fn o -> !o end))

  defp apply_move(ctx, entries, {:place, at, which}) do
    loose = for %{"task" => t} <- entries, do: t

    case loose do
      [] ->
        entries

      _ ->
        t = Enum.at(loose, rem(at, length(loose)))
        n = Map.fetch!(ctx, which)

        entries
        |> Enum.reject(&(&1["task"] == t))
        |> Enum.map(fn
          %{"batch" => ^n} = b -> Map.update!(b, "tasks", &(&1 ++ [t]))
          other -> other
        end)
    end
  end

  defp apply_move(ctx, entries, {:unplace, at}) do
    placed = for %{"batch" => n, "tasks" => ts} <- entries, n != ctx.rule, t <- ts, do: {n, t}

    case placed do
      [] ->
        entries

      _ ->
        {n, t} = Enum.at(placed, rem(at, length(placed)))

        Enum.map(entries, fn
          %{"batch" => ^n} = b -> Map.update!(b, "tasks", &List.delete(&1, t))
          other -> other
        end) ++ [%{"task" => t, "open" => true}]
    end
  end

  defp make(ctx, {:label, at}) do
    t = Enum.at(ctx.loose, at)
    labelled = "bug" in Enum.find(Sunna.queue_tasks(ctx.h), &(&1.number == t)).labels
    change = if labelled, do: "remove", else: "add"
    {:ok, _} = act(ctx.h, "task_labels", %{"task" => t, change => ["bug"]}, ctx.andrew)
    :ok
  end

  defp make(ctx, {:switch, which}) do
    n = Map.fetch!(ctx, which)
    open = Enum.find(current(ctx), &(&1["batch"] == n))["open"]

    {:ok, _} =
      act(ctx.h, if(open, do: "batch_close", else: "batch_open"), %{"batch" => n}, ctx.andrew)

    :ok
  end

  defp make(ctx, move),
    do: Sunna.queue_arrange(ctx.h, apply_move(ctx, current(ctx), move), ctx.andrew)

  property "the lines a move asks to check include every one whose next step it changes" do
    ctx = house()

    check all(moves <- list_of(move_gen(), min_length: 1, max_length: 4), max_runs: 30) do
      for move <- moves do
        before = next(ctx)
        clear_checks()
        assert :ok = make(ctx, move)
        later = next(ctx)
        asked = checked()

        for id <- [ctx.a, ctx.b], before[id] != later[id] do
          assert id in asked,
                 "#{id}'s next step moved #{inspect(before[id])} → #{inspect(later[id])} on #{inspect(move)}, unchecked"
        end
      end
    end
  end

  test "a move asks only the lines whose own tasks' order or open states it changed" do
    ctx = house()
    [t1, t2, t3, t4, t5] = ctx.loose
    task = fn n, open -> %{"task" => n, "open" => open} end
    rule = %{"batch" => ctx.rule, "tasks" => [ctx.t6], "open" => false}

    empties = [
      %{"batch" => ctx.b1, "tasks" => [], "open" => false},
      %{"batch" => ctx.b2, "tasks" => [], "open" => false}
    ]

    arrange = fn units -> :ok = Sunna.queue_arrange(ctx.h, units ++ empties, ctx.andrew) end

    # a holds t1, t3, t5 and t6; b holds t2, t3, t4 and t6.
    arrange.([
      task.(t1, true),
      task.(t2, true),
      rule,
      task.(t3, false),
      task.(t4, true),
      task.(t5, true)
    ])

    clear_checks()

    # t4, b's alone, moved up past t2: b's order changed, a's did not.
    arrange.([
      task.(t1, true),
      task.(t4, true),
      task.(t2, true),
      rule,
      task.(t3, false),
      task.(t5, true)
    ])

    assert checked() == [ctx.b]

    # t1 and t4 swapped: neither one's own tasks changed order.
    clear_checks()

    arrange.([
      task.(t4, true),
      task.(t1, true),
      task.(t2, true),
      rule,
      task.(t3, false),
      task.(t5, true)
    ])

    assert checked() == []

    # Closing t5, a's alone, moves a's line alone.
    clear_checks()

    arrange.([
      task.(t4, true),
      task.(t1, true),
      task.(t2, true),
      rule,
      task.(t3, false),
      task.(t5, false)
    ])

    assert checked() == [ctx.a]
  end

  defp members(ctx) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(t in S.Task,
          where: t.household_id == ^ctx.h and t.status == "open",
          order_by: t.number,
          select: {t.number, t.batch, t.batch_rule, t.rank}
        )
      )
    end)
  end

  # The task rows a call writes, counted off the repo's own telemetry.
  defp task_writes(fun) do
    me = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:oneiroi, :apsu, :repo, :query],
      fn _event, _measures, meta, _ ->
        if meta[:source] == "sunna_queue_task" and
             String.starts_with?(meta[:query] || "", "UPDATE"),
           do: send(me, {id, :write})
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(id)
    end

    count_writes(id, 0)
  end

  defp count_writes(id, n) do
    receive do
      {^id, :write} -> count_writes(id, n + 1)
    after
      0 -> n
    end
  end

  defp joins(ctx) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.aggregate(
        from(x in S.History,
          where:
            x.household_id == ^ctx.h and
              (like(x.what, "joined batch%") or like(x.what, "left batch%"))
        ),
        :count
      )
    end)
  end

  test "a reorder leaves rule members as they are; a label change re-derives them" do
    ctx = house()
    [t1, t2, t3, t4, t5] = ctx.loose

    arrangement = fn rule_at, open ->
      units = [
        %{"batch" => ctx.b1, "tasks" => [t1, t2], "open" => true},
        %{"batch" => ctx.b2, "tasks" => [t3], "open" => false},
        %{"task" => t4, "open" => false},
        %{"task" => t5, "open" => false}
      ]

      List.insert_at(units, rule_at, %{"batch" => ctx.rule, "tasks" => [ctx.t6], "open" => open})
    end

    :ok = Sunna.queue_arrange(ctx.h, arrangement.(0, true), ctx.andrew)
    held = members(ctx)
    lines = joins(ctx)

    # Past hand batches and loose tasks, opened and closed: nothing is
    # re-derived, no member joins or leaves, and no task's row is written,
    # since none changed place (the loose ones keep theirs).
    for {at, open} <- [{2, false}, {1, true}, {0, false}] do
      assert 0 ==
               task_writes(fn ->
                 :ok = Sunna.queue_arrange(ctx.h, arrangement.(at, open), ctx.andrew)
               end)

      assert Enum.map(members(ctx), fn {n, b, r, _rank} -> {n, b, r} end) ==
               Enum.map(held, fn {n, b, r, _rank} -> {n, b, r} end)

      assert joins(ctx) == lines
    end

    # A label is an input: t5 labelled a bug joins the rule batch at once.
    {:ok, _} = act(ctx.h, "task_labels", %{"task" => t5, "add" => ["bug"]}, ctx.andrew)
    assert {_, rule, "label = bug", _} = List.keyfind(members(ctx), t5, 0)
    assert rule == ctx.rule
    assert joins(ctx) == lines + 1
  end

  test "rule batches re-ranked among themselves re-derive who claims a task" do
    ctx = house()
    {:ok, p} = act(ctx.h, "batch_preview", %{"rule" => "project = p"}, ctx.andrew)

    {:ok, %{batch: wide}} =
      act(ctx.h, "batch_make", %{"rule" => "project = p", "preview" => p.preview}, ctx.andrew)

    board = Sunna.queue_backlog(ctx.h)
    rows = Map.new(for %{kind: "batch"} = e <- board.entries, do: {e.number, e.tasks})
    # The bug rule was made first, so it claims t6; the wide one the rest.
    assert ctx.t6 in rows[ctx.rule]
    refute ctx.t6 in rows[wide]

    entries = fn first, second ->
      [
        %{"batch" => first, "tasks" => rows_of(ctx, first), "open" => true},
        %{"batch" => second, "tasks" => rows_of(ctx, second), "open" => false},
        %{"batch" => ctx.b1, "tasks" => [], "open" => false},
        %{"batch" => ctx.b2, "tasks" => [], "open" => false}
      ]
    end

    :ok = Sunna.queue_arrange(ctx.h, entries.(wide, ctx.rule), ctx.andrew)
    assert {_, ^wide, "project = p", _} = List.keyfind(members(ctx), ctx.t6, 0)
  end

  defp rows_of(ctx, n) do
    Enum.find(Sunna.queue_backlog(ctx.h).entries, &(&1.kind == "batch" and &1.number == n)).tasks
  end

  defp notices(h, acc \\ []) do
    receive do
      {:oneiroi, _topic, _payload, _trace} = envelope ->
        case PubSub.receive(envelope) do
          {^h, %{stream: "queue"} = n} -> notices(h, [n | acc])
          _other -> notices(h, acc)
        end
    after
      200 -> Enum.reverse(acc)
    end
  end

  test "a move's notice names the backlog and its revision; one that moves a task's batch names the tasks too" do
    ctx = house()
    [t1, t2, t3, t4, t5] = ctx.loose

    units = [
      %{"batch" => ctx.rule, "tasks" => [ctx.t6], "open" => true},
      %{"batch" => ctx.b1, "tasks" => [t1], "open" => false},
      %{"batch" => ctx.b2, "tasks" => [], "open" => false}
    ]

    loose = Enum.map([t2, t3, t4, t5], &%{"task" => &1, "open" => false})
    :ok = Sunna.queue_arrange(ctx.h, units ++ loose, ctx.andrew)
    :ok = PubSub.subscribe(:apsu, :notices)

    # A reorder: the backlog alone, at the revision written.
    :ok = Sunna.queue_arrange(ctx.h, Enum.reverse(units) ++ loose, ctx.andrew)
    revision = Sunna.queue_backlog(ctx.h).revision

    assert [%{kind: "BacklogArranged", changed: ["backlog"], revision: ^revision}] =
             notices(ctx.h)

    # t2 placed in a hand batch: its batch changed, so the tasks too.
    moved = [
      %{"batch" => ctx.b2, "tasks" => [t2], "open" => false} | Enum.drop(Enum.reverse(units), 1)
    ]

    :ok = Sunna.queue_arrange(ctx.h, moved ++ Enum.drop(loose, 1), ctx.andrew)
    assert [%{changed: ["backlog", "tasks"]}] = notices(ctx.h)

    # Opening a batch, and a sort, reach the backlog alone.
    {:ok, _} = act(ctx.h, "batch_open", %{"batch" => ctx.b1}, ctx.andrew)
    assert [%{kind: "BatchOpened", changed: ["backlog"]}] = notices(ctx.h)

    # A label is no arrangement: its notice names nothing, so every read
    # of the queue reads again.
    {:ok, _} = act(ctx.h, "task_labels", %{"task" => t3, "add" => ["bug"]}, ctx.andrew)
    assert [_ | _] = labelled = notices(ctx.h)
    refute Enum.any?(labelled, &Map.has_key?(&1, :changed))
  end

  test "the move answers the backlog it wrote, and the next move names its revision" do
    ctx = house()
    conn = login(ctx.witness)
    read = get(conn, "/v1/household/queue/backlog") |> json_response(200)
    entries = Enum.reverse(read["entries"]) |> Enum.map(&Map.take(&1, ~w(kind number tasks open)))

    body =
      Enum.map(entries, fn
        %{"kind" => "batch"} = e ->
          Map.take(e, ~w(number tasks open)) |> rename("number", "batch")

        e ->
          e |> Map.take(~w(number open)) |> rename("number", "task")
      end)

    answer =
      put(conn, "/v1/household/queue/backlog", %{entries: body, revision: read["revision"]})
      |> json_response(200)

    assert %{"ok" => true, "backlog" => %{"entries" => written, "revision" => revision}} = answer
    assert_schema(answer, "QueueArranged", OneiroiWeb.ApiSpec.spec())
    fresh = get(conn, "/v1/household/queue/backlog") |> json_response(200)
    assert written == fresh["entries"]
    assert revision == fresh["revision"]
    refute revision == read["revision"]

    # The revision read before is stale now (sunna#228); the answer's is not.
    assert put(conn, "/v1/household/queue/backlog", %{entries: body, revision: read["revision"]})
           |> json_response(422)

    assert %{"ok" => true} =
             put(conn, "/v1/household/queue/backlog", %{entries: body, revision: revision})
             |> json_response(200)
  end

  defp rename(map, from, to), do: map |> Map.delete(from) |> Map.put(to, map[from])
end
