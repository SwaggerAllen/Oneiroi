defmodule Oneiroi.Sunna.QueueOrderTest do
  @moduledoc """
  The one order (sunna#143): backlog position, place in the batch, layer,
  position, oldest ready (none last), activity id, and nothing else; read
  by Waiting on me, the activity lists, her line, the platform's promote
  steps and the bell's backlog (brain#161); a task waiting on another
  offered to nobody, never frozen (sunna#144); ready work in a closed
  entry shown, not scheduled; active work in one drained after the open
  entries.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.WorkLoop

  # ---- the keys, pure ----

  defp card(act, attrs) do
    [t, _k] = String.split(act, ".")

    Map.merge(
      %{
        act: act,
        task: String.to_integer(t),
        view: "ready",
        layer: 0,
        position: 0,
        ready_at: ~U[2026-12-01 00:00:00Z],
        task_waits: [],
        order: %{entry: 0, batch_place: nil, open: true}
      },
      attrs
    )
  end

  defp acts(cards), do: Enum.map(cards, & &1.act)

  describe "the keys" do
    test "backlog position, then batch place, then layer, then position" do
      cards = [
        card("4.1", %{order: %{entry: 1, batch_place: nil, open: true}}),
        card("3.2", %{order: %{entry: 0, batch_place: 1, open: true}}),
        card("2.5", %{order: %{entry: 0, batch_place: 0, open: true}, layer: 1}),
        card("2.4", %{order: %{entry: 0, batch_place: 0, open: true}, position: 1}),
        card("2.3", %{order: %{entry: 0, batch_place: 0, open: true}})
      ]

      assert acts(QueueReads.queue_order(cards).scheduled) == ~w(2.3 2.4 2.5 3.2 4.1)
    end

    test "position before age; age breaks a true tie, none last; the act id last of all" do
      older = ~U[2026-11-01 00:00:00Z]

      cards = [
        card("2.2", %{position: 1, ready_at: older}),
        card("2.1", %{position: 0}),
        # The same place: only a handoff beside her own, or drained work, ties.
        card("5.1", %{position: 2, ready_at: nil}),
        card("6.1", %{position: 2}),
        card("6.10", %{position: 3}),
        card("6.9", %{position: 3})
      ]

      assert acts(QueueReads.queue_order(cards).scheduled) ==
               ~w(2.1 2.2 6.1 5.1 6.9 6.10)
    end

    test "active work in a closed entry drains after every open entry, by the same keys" do
      cards = [
        card("7.1", %{view: "active", order: %{entry: 3, batch_place: nil, open: false}}),
        card("8.1", %{view: "active", order: %{entry: 2, batch_place: nil, open: false}}),
        card("9.1", %{order: %{entry: 5, batch_place: nil, open: true}}),
        card("1.1", %{order: %{entry: 1, batch_place: nil, open: false}})
      ]

      order = QueueReads.queue_order(cards)
      assert acts(order.scheduled) == ~w(9.1 8.1 7.1)
      assert acts(order.not_scheduled) == ~w(1.1)
    end

    test "a ready step of a waiting task is offered to nobody; an active one keeps its place" do
      waits = [%{number: 1, title: "One"}]

      order =
        QueueReads.queue_order([
          card("2.1", %{task_waits: waits}),
          card("2.2", %{task_waits: waits, view: "active", position: 1})
        ])

      assert acts(order.waiting) == ~w(2.1)
      assert acts(order.scheduled) == ~w(2.2)
    end
  end

  # ---- through the queue and the line ----

  describe "the line, the lists and the bell" do
    setup do
      witness = Fixtures.account!()
      resident = Fixtures.resident!(witness)
      Fixtures.agreed!(resident.id, witness.id)
      andrew = Actor.new(:witness, witness.id)
      :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
      on_exit(fn -> File.rm_rf!(dir) end)
      on_exit(fn -> Fake.clear(for: resident.id) end)
      Fake.script(fn _request -> {:ok, "On it."} end, for: resident.id)
      me = Actor.new(:resident, resident.id, "fake/model")
      h = witness.id
      :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

      %{
        id: resident.id,
        h: h,
        me: me,
        andrew: andrew,
        her: "resident:#{resident.id}",
        his: "witness:#{witness.id}"
      }
    end

    defp open(ctx, slug, layers) do
      {:ok, n} =
        Sunna.queue_open_task(
          ctx.h,
          %{project: "p", slug: slug, title: slug, outcome: "done", layers: layers},
          ctx.me
        )

      n
    end

    defp step(who, type \\ "draft"), do: %{type: type, assignee: who}

    defp clear_jobs do
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.delete_all(
          from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.WorkWorker")
        )
      end)
    end

    defp ready(ctx), do: acts(QueueReads.waiting_on(ctx.h, ctx.her).ready)

    test "batch place wins where the old weight would have reordered the batch", ctx do
      # The later-placed task holds the bigger next layer: the weight put
      # it first; its place in the batch keeps it second.
      small = open(ctx, "small", [[step(ctx.her)], [step(ctx.his)]])

      big =
        open(ctx, "big", [
          [step(ctx.her), step(ctx.her)],
          [step(ctx.his), step(ctx.his), step(ctx.his)]
        ])

      {:ok, b} = Sunna.queue_make_batch(ctx.h, "One", ctx.andrew)

      :ok =
        Sunna.queue_arrange(
          ctx.h,
          [%{"batch" => b, "tasks" => [small, big], "open" => true}],
          ctx.andrew
        )

      # Parallel steps keep their positions, whatever follows them.
      assert ready(ctx) == ["#{small}.1", "#{big}.1", "#{big}.2"]

      assert [%{explanation: "backlog #1 · batch place 1 · layer 1"} | _] =
               QueueReads.waiting_on(ctx.h, ctx.her).ready

      # The line takes the first, and the tool's list says the same.
      first = "#{small}.1"
      assert {:started, ^first} = WorkLoop.check(ctx.id)
      clear_jobs()
    end

    test "a waiting task's steps are offered by no line, read waits on, and come back", ctx do
      a = open(ctx, "a", [[step(ctx.his)]])
      b = open(ctx, "b", [[step(ctx.her)], [step(ctx.her)]])
      :ok = Sunna.queue_arrange(ctx.h, [%{"task" => b, "open" => true}], ctx.andrew)
      :ok = Sunna.queue_task_wait(ctx.h, b, a, "after a", ctx.andrew)

      w = QueueReads.waiting_on(ctx.h, ctx.her)
      assert w.ready == []
      assert [%{act: act, explanation: words}] = Enum.filter(w.later, &(&1.view == "ready"))
      assert act == "#{b}.1"
      assert words == "waits on task ##{a}"
      assert {:rested, _} = WorkLoop.check(ctx.id)

      # The wait governs what is offered, never a move (sunna#144).
      :ok = Sunna.queue_take(ctx.h, b, "#{b}.1", ctx.me)
      assert [%{act: ^act, view: "active"}] = QueueReads.waiting_on(ctx.h, ctx.her).ready

      # A later layer opening while it waits is held back too.
      :ok = Sunna.queue_finish(ctx.h, b, "#{b}.1", %{}, ctx.me)
      assert QueueReads.waiting_on(ctx.h, ctx.her).ready == []

      :ok = Sunna.queue_finish(ctx.h, a, "#{a}.1", %{}, ctx.andrew)
      second = "#{b}.2"
      assert [^second] = ready(ctx)
      assert {:started, ^second} = WorkLoop.check(ctx.id)
      clear_jobs()
    end

    test "an active step in a task then set waiting stays active, offered, and is never relabelled",
         ctx do
      a = open(ctx, "a", [[step(ctx.his)]])
      b = open(ctx, "b", [[step(ctx.her), step(ctx.her)]])
      :ok = Sunna.queue_arrange(ctx.h, [%{"task" => b, "open" => true}], ctx.andrew)
      :ok = Sunna.queue_take(ctx.h, b, "#{b}.1", ctx.me)
      :ok = Sunna.queue_block(ctx.h, b, "#{b}.2", "stuck", nil, ctx.me)
      :ok = Sunna.queue_task_wait(ctx.h, b, a, "after a", ctx.andrew)

      w = QueueReads.waiting_on(ctx.h, ctx.her)
      assert [%{view: "active", explanation: "backlog #1 · layer 1"}] = w.ready
      assert [%{view: "blocked"}] = w.later
      first = "#{b}.1"
      assert {:started, ^first} = WorkLoop.check(ctx.id)
      clear_jobs()
    end

    test "ready work in a closed entry is shown, not scheduled, never started, still movable",
         ctx do
      open_one = open(ctx, "open", [[step(ctx.his)]])
      closed = open(ctx, "closed", [[step(ctx.her)]])

      :ok =
        Sunna.queue_arrange(
          ctx.h,
          [%{"task" => open_one, "open" => true}, %{"task" => closed, "open" => false}],
          ctx.andrew
        )

      w = QueueReads.waiting_on(ctx.h, ctx.her)
      assert w.ready == []

      assert [%{act: act, explanation: "not scheduled — its backlog entry is closed"}] =
               w.not_scheduled

      assert {:rested, _} = WorkLoop.check(ctx.id)

      # A person still takes it (sunna#80's moves), and taken it drains
      # after the open entries.
      :ok = Sunna.queue_take(ctx.h, closed, act, ctx.me)

      assert [%{act: ^act, explanation: "backlog #2 (closed, finishing what is taken) · layer 1"}] =
               QueueReads.waiting_on(ctx.h, ctx.her).ready

      assert {:started, ^act} = WorkLoop.check(ctx.id)
      clear_jobs()
    end

    test "every ordered surface is the one order, and the bell's count follows readiness", ctx do
      a = open(ctx, "a", [[step(ctx.her)], [step(ctx.his, "review")]])
      b = open(ctx, "b", [[step(ctx.his, "review")]])
      c = open(ctx, "c", [[step(ctx.his, "review")]])
      {:ok, batch} = Sunna.queue_make_batch(ctx.h, "One", ctx.andrew)

      :ok =
        Sunna.queue_arrange(
          ctx.h,
          [%{"batch" => batch, "tasks" => [c, b, a], "open" => true}],
          ctx.andrew
        )

      cards = QueueReads.activities(ctx.h, %{who: ctx.his, views: ["ready", "active"]})
      order = acts(QueueReads.queue_order(cards).scheduled)
      assert order == ["#{c}.1", "#{b}.1"]
      assert acts(QueueReads.waiting_on(ctx.h, ctx.his).ready) == order

      # The grouped list keeps its grouping, and carries the words.
      grouped = QueueReads.activities(ctx.h, %{who: ctx.his, views: ["ready"]})
      assert Enum.map(grouped, & &1.task) == Enum.sort(Enum.map(grouped, & &1.task))
      assert Enum.all?(grouped, &is_binary(&1.explanation))

      bell = fn ->
        for e <- Oneiroi.Brain.needs_you(ctx.id), e.kind == "activity", do: e.ref
      end

      assert bell.() == order

      # Her other bell entries stay oldest first, ahead of the backlog.
      assert Enum.all?(
               Oneiroi.Brain.needs_you(ctx.id),
               &(&1.kind == "activity" or is_nil(&1.section))
             )

      # A wait takes one step off the bell; its clearing puts it back.
      :ok = Sunna.queue_task_wait(ctx.h, b, a, "after a", ctx.andrew)
      assert bell.() == ["#{c}.1"]
      :ok = Sunna.queue_task_unwait(ctx.h, b, a, "not after all", ctx.andrew)
      assert bell.() == order
    end

    test "the weight is gone from the source" do
      source = File.read!("lib/oneiroi/sunna/queue_reads.ex")
      refute source =~ ~r/\bweights?\(/

      for path <- Path.wildcard("lib/oneiroi/{sunna,brain}/**/*.ex") do
        refute File.read!(path) =~ ~r/defp? weights\b/, "#{path} grows a weight"
      end
    end
  end
end
