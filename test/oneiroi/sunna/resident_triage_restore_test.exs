defmodule Oneiroi.Sunna.ResidentTriageRestoreTest do
  @moduledoc """
  Restore joined to triage (sunna/queue#19, sunna/queue#6, sunna/queue#8):
  a task dropped from triage goes back to triage, unattached, able to
  take a new decision, with no old hold or held close; one dropped from
  the backlog goes back to the backlog; a wait on a task folded while it
  was dropped moves to the fold's source, or clears where that source
  has closed, one wait where it already waits there, and the loop check
  covers it; and a folded task, never dropped, is refused restore, naming
  what it was folded into.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Triage

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(h, %{slug: "q", name: "Q"}, andrew)
    {:ok, batch} = Service.make_batch(h, "twelve", andrew)

    %{
      h: h,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      a_lily: "resident:#{lily.id}",
      a_andrew: "witness:#{witness.id}",
      batch: batch
    }
  end

  @work %{conversation: "k-work", surface: "work"}

  defp layers(ctx),
    do: [
      [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
      [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: "lily:design/x"}]
    ]

  defp backlog(ctx, slug) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "q", slug: slug, title: slug, outcome: "the #{slug}", layers: layers(ctx)},
        ctx.lily
      )

    n
  end

  # Hers, in the backlog, its draft taken.
  defp source(ctx, slug \\ "src") do
    n = backlog(ctx, slug)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    n
  end

  # A filing from the source's draft, attached and holding it.
  defp found(ctx, s, slug) do
    {:ok, f} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: layers(ctx),
          source: %{task: s, act: "#{s}.1"},
          filing: @work
        },
        ctx.lily
      )

    f
  end

  defp row(ctx, n), do: Reads.task(ctx.h, n).task
  defp history(ctx, n), do: Reads.task(ctx.h, n).history

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Reads.task(ctx.h, n).layers), &(&1.act_id == id))

  defp waits(ctx, n),
    do: ctx.h |> Reads.task_waits([n]) |> Map.get(n, []) |> Enum.map(& &1.number)

  defp reason(ctx, n, on),
    do:
      ctx.h
      |> Reads.task_waits([n])
      |> Map.get(n, [])
      |> Enum.find(&(&1.number == on))
      |> Map.get(:reason)

  defp accept(ctx, n),
    do:
      Sunna.queue_triage_accept(
        ctx.h,
        n,
        %{batch: ctx.batch, labels: ["bug"]},
        ctx.andrew,
        %{}
      )

  defp fold(ctx, f, s),
    do: Sunna.queue_triage_fold(ctx.h, f, %{read: row(ctx, s).outcome}, ctx.andrew, %{})

  defp restore(ctx, n, actor \\ nil),
    do: Sunna.queue_action(ctx.h, "restore", %{"task" => n}, actor || ctx.andrew)

  defp triage_open(ctx), do: Enum.map(Sunna.queue_triage_list(ctx.h).open, & &1.number)

  defp named({:error, %{details: details}}), do: details[:named] || ""
  defp named(other), do: inspect(other)

  # ---- where it comes back (sunna/queue#19, sunna/queue#6) ----

  test "a task dropped from triage comes back to triage, unattached, with no old hold or held close, and takes a new decision",
       ctx do
    for {how, closer} <- [{"dropped", :andrew}, {"withdrawn", :lily}] do
      s = source(ctx, "src-#{how}")
      f = found(ctx, s, "f-#{how}")
      :ok = Service.finish(ctx.h, s, "#{s}.1", %{note: "drafted"}, ctx.lily)
      assert %{held_by: [^f], held_close: %{}} = act(ctx, s, "#{s}.1")

      if closer == :andrew,
        do: assert({:ok, ^f} = Sunna.queue_triage_drop(ctx.h, f, "not now", ctx.andrew, %{})),
        else: :ok = Service.drop(ctx.h, f, "not now", ctx.lily)

      assert %{triage: ^how, status: "dropped"} = row(ctx, f)
      assert %{held_by: [], held_close: nil, status: "done"} = act(ctx, s, "#{s}.1")

      assert {:ok, r} = restore(ctx, f)
      assert r.into == "triage"

      assert %{status: "open", triage: "open", triage_decision: nil, batch: nil, filing: filing} =
               row(ctx, f)

      assert filing["attached"] == nil
      # No old hold or held close comes back.
      assert %{held_by: [], held_close: nil, status: "done"} = act(ctx, s, "#{s}.1")
      assert f in triage_open(ctx)

      # Its old decision stays on its history; the restore says where it went.
      lines = history(ctx, f)
      assert Enum.any?(lines, &(&1.what == "triage #{how}"))
      assert Enum.any?(lines, &(&1.what == "restored" and &1.note =~ "Back in triage"))

      # A task in triage is worked by no one until accepted.
      assert {:error, _} = Service.take(ctx.h, f, "#{f}.1", ctx.lily)

      # And it takes a new decision.
      assert {:ok, ^f} = accept(ctx, f)
      assert %{triage: "accepted", batch: batch} = row(ctx, f)
      assert batch == ctx.batch
    end
  end

  test "a task dropped from the backlog, accepted from triage or never in it, comes back to the backlog",
       ctx do
    plain = backlog(ctx, "plain")
    s = source(ctx)
    f = found(ctx, s, "f")
    assert {:ok, ^f} = accept(ctx, f)

    for n <- [plain, f] do
      before = row(ctx, n).triage
      :ok = Service.drop(ctx.h, n, "later", ctx.andrew)
      assert {:ok, r} = restore(ctx, n)
      assert r.into == "backlog"
      assert %{status: "open", triage: ^before, batch: nil} = row(ctx, n)
      refute n in triage_open(ctx)
    end
  end

  # ---- its own waits (sunna/queue#19, sunna/queue#8) ----

  test "a wait on a task folded while this one was dropped moves to the fold's source, named in the answer and history",
       ctx do
    for into <- ["backlog", "triage"] do
      s = source(ctx, "src-#{into}")
      a = found(ctx, s, "a-#{into}")
      b = found(ctx, s, "b-#{into}")
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)

      if into == "backlog" do
        assert {:ok, ^b} = accept(ctx, b)
        :ok = Service.drop(ctx.h, b, "later", ctx.andrew)
      else
        assert {:ok, ^b} = Sunna.queue_triage_drop(ctx.h, b, "not now", ctx.andrew, %{})
      end

      assert {:ok, ^a} = fold(ctx, a, s)
      assert {:ok, r} = restore(ctx, b)
      assert r.into == into
      assert [%{"on" => ^a, "to" => ^s, "reason" => words}] = r.waits_moved
      assert words =~ "T#{a}, which it waited on, was folded into T#{s}: after a"
      assert r.waits_stand == []
      assert waits(ctx, b) == [s]
      assert reason(ctx, b, s) =~ "folded into T#{s}"

      assert Enum.any?(
               history(ctx, b),
               &(&1.what == "restored" and &1.note =~ "waits on T#{s} in place of T#{a}")
             )
    end
  end

  test "a moved wait whose source has closed clears, named why; one on a source it already waits on stays one wait",
       ctx do
    # The source dropped after the fold: the moved wait clears at once.
    s = source(ctx, "src-closed")
    a = found(ctx, s, "a")
    b = found(ctx, s, "b")
    :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.lily)
    assert {:ok, ^b} = accept(ctx, b)
    :ok = Service.drop(ctx.h, b, "later", ctx.andrew)
    assert {:ok, ^a} = fold(ctx, a, s)
    :ok = Service.drop(ctx.h, s, "not now", ctx.andrew)
    assert {:ok, r} = restore(ctx, b)
    assert r.waits_moved == []
    assert [%{"on" => ^a, "why" => why}] = r.waits_cleared
    assert why =~ "T#{a} was folded into T#{s}"
    assert why =~ "dropped"
    assert waits(ctx, b) == []

    # Already waiting on the source: one wait, its own reason kept and
    # this one gained.
    s2 = source(ctx, "src-again")
    c = found(ctx, s2, "c")
    d = found(ctx, s2, "d")
    :ok = Service.set_task_wait(ctx.h, d, c, "after c", ctx.lily)
    assert {:ok, ^d} = accept(ctx, d)
    :ok = Service.set_task_wait(ctx.h, d, s2, "after the source", ctx.lily)
    :ok = Service.drop(ctx.h, d, "later", ctx.andrew)
    assert {:ok, ^c} = fold(ctx, c, s2)
    assert {:ok, r2} = restore(ctx, d)
    assert [%{"on" => ^s2}] = r2.waits_stand
    assert [%{"on" => ^c, "to" => ^s2}] = r2.waits_moved
    assert waits(ctx, d) == [s2]
    assert reason(ctx, d, s2) =~ "after the source"
    assert reason(ctx, d, s2) =~ "folded into T#{s2}: after c"
  end

  test "the restore's loop check covers a moved wait", ctx do
    x = backlog(ctx, "x")
    y = backlog(ctx, "y")
    z = backlog(ctx, "z")
    :ok = Service.set_task_wait(ctx.h, x, y, "after y", ctx.lily)
    # Restoring y with its wait on z moved to x would close y -> x -> y.
    assert {:error, e} = Triage.restore_loop(ctx.h, y, %{z => {"moved", x, "after z"}})
    assert e.details[:named] =~ "T#{x}"
    assert :ok = Triage.restore_loop(ctx.h, y, %{z => {"cleared", "gone"}})
  end

  # ---- a folded task (sunna/queue#19) ----

  test "a folded task is refused restore, saying it was folded and into what", ctx do
    s = source(ctx)
    a = found(ctx, s, "a")
    assert {:ok, ^a} = fold(ctx, a, s)
    result = restore(ctx, a)
    assert {:error, _} = result
    assert named(result) =~ "was folded into task ##{s}"
    assert %{status: "folded"} = row(ctx, a)
  end
end
