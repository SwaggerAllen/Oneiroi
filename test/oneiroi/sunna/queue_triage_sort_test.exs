defmodule Oneiroi.Sunna.QueueTriageSortTest do
  @moduledoc """
  The release's one sort into triage (sunna/queue#14), on tasks opened
  as every task was before triage: a started task, or an unstarted one
  in a batch, stays, recorded as accepted with why; an unstarted task in
  no batch goes to triage, unattached; a check-in's task is left exactly
  as it is; a repeat changes nothing. Each test names the
  sunna/queue#15 examples it runs, by number.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Templates
  alias Oneiroi.Sunna.Queue.TriageSort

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
      batch: batch
    }
  end

  # A task opened as before triage: no filing, so triage never saw it.
  defp before_triage(ctx, slug, extra \\ %{}) do
    layers = [[%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:x"}]]

    {:ok, layers} =
      Templates.layers_for(ctx.h, %{layers: layers}, ctx.a_lily)

    command =
      struct(
        C.OpenTask,
        Map.merge(
          %{
            actor: ctx.lily,
            at: Clock.now(),
            id: ctx.h,
            project: "q",
            slug: slug,
            title: slug,
            outcome: "the #{slug} work",
            owner: ctx.a_lily,
            layers: layers,
            start_layer: 0,
            links: [],
            builders: Reads.builders(ctx.h),
            filing: nil
          },
          extra
        )
      )

    Moves.locked(ctx.h, fn ->
      {:ok, events} = Commands.queue_dispatch(command)
      n = Enum.find_value(events, &(match?(%E.TaskNumbered{}, &1) && &1.number))
      {:ok, _} = Moves.dispatch_move(%{command | task: n})
      n
    end)
  end

  defp row(ctx, n), do: Reads.task(ctx.h, n).task

  test "49, 93, 94: started stays, batched stays with no label, loose goes to triage", ctx do
    started = before_triage(ctx, "started")
    :ok = Service.take(ctx.h, started, "#{started}.1", ctx.lily)
    loose = before_triage(ctx, "loose")
    placed = before_triage(ctx, "placed")

    {:ok, _} =
      Commands.queue_dispatch(%C.PlaceTask{
        id: ctx.h,
        task: placed,
        batch: ctx.batch,
        revision: nil,
        actor: ctx.andrew,
        at: Clock.now()
      })

    his = before_triage(ctx, "his", %{actor: ctx.andrew, owner: "witness:#{ctx.h}"})

    plan = TriageSort.plan(ctx.h)
    into = Map.new(plan, &{&1.task, &1.into})
    assert into[started] == "accepted"
    assert into[loose] == "triage"
    assert into[placed] == "accepted"
    assert into[his] == "triage"

    assert {:ok, _} = TriageSort.sort(ctx.h)

    assert %{triage: "accepted", triage_decision: %{"note" => "started before triage"}} =
             row(ctx, started)

    assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, loose)

    assert %{triage: "accepted", batch: batch, labels: []} = row(ctx, placed)
    assert batch == ctx.batch
    assert %{triage: "open"} = row(ctx, his)
    assert %{count: count} = Sunna.queue_triage_count(ctx.h)
    assert count >= 2
  end

  test "50, 92: a swept task accepted joins its batch; a check-in's task is never sorted; a repeat changes nothing",
       ctx do
    loose = before_triage(ctx, "loose")
    checkin = before_triage(ctx, "checkin", %{checkin: %{"schedule" => "morning"}})
    {:ok, _} = TriageSort.sort(ctx.h)
    refute Enum.any?(TriageSort.plan(ctx.h), &(&1.task == checkin))
    assert is_nil(row(ctx, checkin).triage)

    assert {:ok, ^loose} =
             Sunna.queue_triage_accept(
               ctx.h,
               loose,
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )

    assert %{triage: "accepted", batch: batch} = row(ctx, loose)
    assert batch == ctx.batch

    assert TriageSort.plan(ctx.h) == []
    assert {:ok, []} = TriageSort.sort(ctx.h)
    assert %{triage: "accepted"} = row(ctx, loose)
  end

  test "68: a wait between two swept tasks stands through the accept, and a drop releases it; neither folds",
       ctx do
    waiter = before_triage(ctx, "waiter")
    on = before_triage(ctx, "on")
    :ok = Service.set_task_wait(ctx.h, waiter, on, "after on", ctx.lily)
    {:ok, _} = TriageSort.sort(ctx.h)
    assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, waiter)
    assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, on)

    for n <- [waiter, on] do
      assert {:error, %{kind: :sunna_queue_fold_refused}} =
               Sunna.queue_triage_fold(ctx.h, n, %{read: row(ctx, n).outcome}, ctx.andrew, %{})
    end

    assert {:ok, ^waiter} =
             Sunna.queue_triage_accept(
               ctx.h,
               waiter,
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )

    assert [%{number: ^on}] = Map.get(Reads.task_waits(ctx.h, [waiter]), waiter)
    assert {:ok, ^on} = Sunna.queue_triage_drop(ctx.h, on, "not needed", ctx.andrew, %{})

    assert nil ==
             eventually(fn -> Map.get(Reads.task_waits(ctx.h, [waiter]), waiter) end, &is_nil/1)
  end

  # A wait as one was set before triage: ordinary, whatever it waits on.
  defp old_wait(ctx, task, on) do
    Moves.locked(ctx.h, fn ->
      {:ok, _} =
        Moves.dispatch_move(%C.SetTaskWait{
          id: ctx.h,
          actor: ctx.lily,
          at: Clock.now(),
          task: task,
          on: on,
          reason: "needs it",
          spin_off: false,
          waits: Reads.waits(ctx.h)
        })
    end)
  end

  defp spin?(ctx, n, on),
    do: Enum.find(Map.get(Reads.task_waits(ctx.h, [n]), n), &(&1.number == on)).spin_off

  test "deviation 5 (sunna/queue#14): a source already waiting on its own spin-off has a spin-off wait from the sort on; an ordinary wait stays ordinary",
       ctx do
    src = before_triage(ctx, "src")
    spin = before_triage(ctx, "spin", %{source: %{task: src, act: "#{src}.1"}})
    other = before_triage(ctx, "other")
    old_wait(ctx, src, spin)
    old_wait(ctx, other, spin)
    assert spin?(ctx, src, spin) == false

    {:ok, _} = TriageSort.sort(ctx.h)
    assert spin?(ctx, src, spin) == true
    assert spin?(ctx, other, spin) == false
    # Its history records it.
    lines = fn -> Enum.count(Reads.task(ctx.h, src).history, &(&1.what == "waits on")) end
    assert lines.() == 2

    # A repeat changes nothing.
    {:ok, _} = TriageSort.sort(ctx.h)
    assert lines.() == 2
    assert spin?(ctx, src, spin) == true
  end
end
