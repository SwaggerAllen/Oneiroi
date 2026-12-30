defmodule Oneiroi.Sunna.TriagePriorityTest do
  @moduledoc """
  Priority in triage (sunna/queue#46, sunna/backlog#12): the triage read
  carries a task's priority and whether the reader may set it, the task
  page's offer agrees with what task_priority itself accepts, and an
  accept carries a priority as one decision, a refused one refusing the
  accept before anything is written.
  """
  # Sync: as the triage desk's tests, the household lock and the queue's
  # process manager are the node's.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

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
  @main %{conversation: "k-main", surface: "main"}

  defp layers(ctx),
    do: [
      [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
      [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: "lily:design/x"}]
    ]

  defp file(ctx, slug) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: layers(ctx),
          filing: @work
        },
        ctx.lily
      )

    n
  end

  defp row(ctx, n), do: Reads.task(ctx.h, n).task

  defp set(ctx, n, p, actor, opts \\ []),
    do: Sunna.queue_action(ctx.h, "task_priority", %{"task" => n, "priority" => p}, actor, opts)

  defp accept(ctx, n, attrs, actor \\ nil),
    do:
      Sunna.queue_triage_accept(
        ctx.h,
        n,
        Map.merge(%{batch: ctx.batch, labels: ["bug"]}, attrs),
        actor || ctx.andrew,
        %{}
      )

  test "the triage read carries each task's priority, and whether its reader may set it", ctx do
    f = file(ctx, "f")
    assert {:ok, %{changed: true}} = set(ctx, f, 2, ctx.andrew)

    assert %{open: [entry]} = Sunna.queue_triage_list(ctx.h, actor: ctx.andrew)
    assert %{number: ^f, priority: 2, actions: %{priority: nil}} = entry

    # A list read for no one names no offer, and still the priority.
    assert %{open: [%{priority: 2, actions: actions}]} = Sunna.queue_triage_list(ctx.h)
    refute Map.has_key?(actions, :priority)

    platform = Actor.platform()

    assert %{open: [%{actions: %{priority: why}}]} =
             Sunna.queue_triage_list(ctx.h, actor: platform)

    assert why =~ "Only a witness or a resident"
  end

  test "an accept with a priority leaves the task in the backlog at that priority", ctx do
    f = file(ctx, "f")
    assert {:ok, ^f} = accept(ctx, f, %{priority: 2})
    assert %{triage: "accepted", priority: 2, batch: batch} = row(ctx, f)
    assert batch == ctx.batch

    # The set is a line on the task's history, as any set is (sunna/queue#16).
    assert Enum.any?(Reads.task(ctx.h, f).history, &(inspect(&1) =~ "priority none → 2"))
  end

  test "an accept's priority as text, or none to clear it", ctx do
    a = file(ctx, "a")
    b = file(ctx, "b")
    assert {:ok, _} = set(ctx, b, 4, ctx.andrew)
    assert {:ok, ^a} = accept(ctx, a, %{priority: "3"})
    assert {:ok, ^b} = accept(ctx, b, %{priority: "none"})
    assert %{priority: 3} = row(ctx, a)
    assert %{priority: nil} = row(ctx, b)
  end

  test "a refused priority refuses the accept, and the task stays in triage untouched", ctx do
    :ok =
      Service.define_template(
        ctx.h,
        "spot-fix",
        %{
          title: "Spot fix",
          layers: [
            [%{name: "Fix it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
            [%{name: "Check", type: "review", assignee: ctx.a_andrew, artifact: "lily:design/x"}]
          ]
        },
        ctx.andrew
      )

    f = file(ctx, "f")
    assert {:ok, _} = set(ctx, f, 4, ctx.andrew)
    before = row(ctx, f)

    # Checked before the template's reset, the first write: nothing lands.
    assert {:error, e} = accept(ctx, f, %{priority: 7, template: "spot-fix"})
    assert e.details[:named] =~ "Priority is 1 (Now)"

    assert %{triage: "open", priority: 4, labels: [], batch: nil, template: template} =
             row(ctx, f)

    assert template == before.template
    assert Sunna.queue_triage_count(ctx.h).count == 1
  end

  test "several accepted together keep each one's priority, or each take the one given", ctx do
    [a, b, c, d] = Enum.map(~w(a b c d), &file(ctx, &1))
    assert {:ok, _} = set(ctx, a, 1, ctx.andrew)
    assert {:ok, _} = set(ctx, b, 5, ctx.andrew)

    assert [{^a, {:ok, ^a}}, {^b, {:ok, ^b}}] =
             Sunna.queue_triage_accept_many(
               ctx.h,
               [a, b],
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )

    assert %{priority: 1} = row(ctx, a)
    assert %{priority: 5} = row(ctx, b)
    assert {:ok, _} = set(ctx, d, 4, ctx.andrew)

    assert [{^c, {:ok, ^c}}, {^d, {:ok, ^d}}] =
             Sunna.queue_triage_accept_many(
               ctx.h,
               [c, d],
               %{batch: ctx.batch, labels: ["bug"], priority: 2},
               ctx.andrew,
               %{}
             )

    assert %{priority: 2} = row(ctx, c)
    assert %{priority: 2} = row(ctx, d)
  end

  test "a rule batch over priority claims a task by the priority its accept gives", ctx do
    {:ok, p} =
      Sunna.queue_action(ctx.h, "batch_preview", %{"rule" => "priority = 1"}, ctx.andrew)

    {:ok, %{batch: _rule}} =
      Sunna.queue_action(
        ctx.h,
        "batch_make",
        %{"rule" => "priority = 1", "preview" => p.preview},
        ctx.andrew
      )

    f = file(ctx, "f")

    assert {:error, %{site: :sunna_desk_no_batch}} =
             Sunna.queue_triage_accept(ctx.h, f, %{labels: ["bug"]}, ctx.andrew, %{})

    assert {:ok, ^f} =
             Sunna.queue_triage_accept(ctx.h, f, %{labels: ["bug"], priority: 1}, ctx.andrew, %{})

    assert %{triage: "accepted", priority: 1} = row(ctx, f)
  end

  test "a resident accepting from her main conversation sets the priority with it", ctx do
    f = file(ctx, "f")

    assert {:ok, ^f} =
             Sunna.queue_triage_accept(
               ctx.h,
               f,
               %{batch: ctx.batch, labels: ["bug"], priority: 3},
               ctx.lily,
               Map.put(@main, :conversation, "k-other")
             )

    assert %{triage: "accepted", priority: 3} = row(ctx, f)
  end

  # The offer is the act's own check: over every actor the page may be
  # read by and every kind of task, it is offered exactly where setting
  # the priority it has is accepted.
  test "the page's offer agrees with task_priority, over actors and tasks", ctx do
    in_triage = file(ctx, "triage")
    live = file(ctx, "live")
    {:ok, ^live} = accept(ctx, live, %{})
    dropped = file(ctx, "dropped")
    {:ok, _} = Sunna.queue_triage_drop(ctx.h, dropped, "not wanted", ctx.andrew, %{})

    actors = [
      {ctx.andrew, []},
      {ctx.lily, []},
      {ctx.lily, [coder: true]},
      {Actor.platform(), []}
    ]

    for n <- [in_triage, live, dropped], {actor, opts} <- actors do
      offer = Sunna.queue_priority_offer(ctx.h, n, actor, opts)
      current = row(ctx, n).priority || "none"
      accepted = match?({:ok, _}, set(ctx, n, current, actor, opts))

      assert offer.offered == accepted,
             "task #{n}, #{actor.kind} #{inspect(opts)}: offered #{offer.offered}, set #{accepted}"

      assert offer.offered or is_binary(offer.reason)
    end
  end
end
