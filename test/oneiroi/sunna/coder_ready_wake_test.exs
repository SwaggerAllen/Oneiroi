defmodule Oneiroi.Sunna.CoderReadyWakeTest do
  @moduledoc """
  A coder step made eligible by someone else's move asks its resident's
  check at once (sunna#117, task #181): the trigger is the move, then
  the check's own fresh read, never a stored row's view; beside the
  task-session wake and never a second run (sunna#163's claim the one
  guard). Each test reads the effective outcome: a handoff run started,
  or the rest naming why not (sunna#94).

  The reproduction first: the 2026-12-14 sequence (163.5, 66.5), a coder
  step readied by a review approved and the gated review after it
  waived while her line rested.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Bells
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Rest
  alias Oneiroi.Sunna.Work.Worker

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

    {:ok, _code} =
      Kumbukumbu.open_adapter(resident.id, "laptop", [h], me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      cc: "coder:#{resident.id}",
      her: "resident:#{resident.id}",
      him: "witness:#{witness.id}"
    }
  end

  # A task of these layers, its backlog entry open unless told: a new
  # task lands at the bottom, closed (sunna#264).
  defp task(ctx, layers, open \\ true) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: layers
        },
        ctx.me
      )

    set_entry(ctx, n, open)
    n
  end

  # An open task of his on top, so an entry below it can be closed.
  defp his_on_top(ctx), do: task(ctx, [[%{type: "draft", assignee: ctx.him}]])

  defp open_entries(ctx, numbers), do: Enum.each(numbers, &set_entry(ctx, &1, true))

  # The backlog as it stands, with this task's entry open or closed;
  # arranging names every entry. The top entry is always open, so a
  # closed one is kept below an open one.
  defp set_entry(ctx, n, open) do
    entries =
      for e <- Reads.backlog(ctx.h).entries, e.kind == "task" do
        %{"task" => e.number, "open" => if(e.number == n, do: open, else: e.open)}
      end

    {top, rest} = Enum.split_with(entries, &(&1["open"] and &1["task"] != n))
    :ok = Sunna.queue_arrange(ctx.h, top ++ rest, ctx.andrew)
  end

  # Two of his reviews, then her coder's decision transfer: 163's and
  # 66's shape from 163.3 on (a peer's review, then the gated one).
  defp reviewed(ctx, open \\ true) do
    task(
      ctx,
      [
        [%{name: "Peer", type: "review", assignee: ctx.him}],
        [%{name: "Gated", type: "review", assignee: ctx.him}],
        [%{name: "Transfer", type: "decision-transfer", assignee: ctx.cc}]
      ],
      open
    )
  end

  defp approve(ctx, n, act),
    do: :ok = Sunna.queue_decide(ctx.h, n, act, %{outcome: "approved", note: "yes"}, ctx.andrew)

  defp waive(ctx, n, act),
    do: :ok = Sunna.queue_decide(ctx.h, n, act, %{outcome: "waived"}, ctx.andrew)

  # Her line's checks asked since the jobs were cleared.
  defp checks(ctx) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and j.state in ["available", "scheduled"],
          select: j.args
        )
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == ctx.id and &1["turn"] == "check"))
  end

  defp clear_jobs do
    Scope.platform(fn ->
      Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  # The check the move asked for, run as its job runs it; the moves'
  # reactions are eventual, so the ask is waited for.
  defp asked_check(ctx) do
    assert [args | _] = eventually(fn -> checks(ctx) end)
    clear_jobs()
    perform_job(Worker, args)
  end

  defp runs(ctx), do: Enum.map(Sunna.work_runs(ctx.id), & &1.act)

  describe "the reproduction (2026-12-14: 163.5, 66.5)" do
    test "a review approved, then the gated review waived, readies her coder's step while her line rests: a check is asked and starts its handoff",
         ctx do
      n = reviewed(ctx)
      # Her line rests: nothing of hers is ready.
      assert {:rested, "running, holding: nothing of yours is ready in what is open"} =
               Loop.check(ctx.id)

      clear_jobs()

      approve(ctx, n, "#{n}.1")
      waive(ctx, n, "#{n}.2")

      act = "#{n}.3"
      asked_check(ctx)
      assert act in runs(ctx)
    end

    test "the minute tick, asked after the same moves, offers the step too: the tick alone does not explain an hour-long stall",
         ctx do
      n = reviewed(ctx)
      assert {:rested, _} = Loop.check(ctx.id)
      approve(ctx, n, "#{n}.1")
      waive(ctx, n, "#{n}.2")

      act = "#{n}.3"
      assert Loop.due?(ctx.id)
      assert {:started, ^act} = Loop.check(ctx.id)
    end
  end

  # The check a move asked for has started her handoff run of `act`: the
  # effective outcome, never a row's view.
  defp handed_off_after_ask(ctx, act) do
    asked_check(ctx)
    assert act in runs(ctx)
  end

  # A setup's own moves ask too, eventually: their ask landed before the
  # test's move, so the check that move asks is its own. The handler
  # takes the house's events in order, so the last one's ask is enough.
  defp setup_asked(ctx), do: assert([_ | _] = eventually(fn -> checks(ctx) end))

  # Her line rests first, so only an asked check can start anything.
  defp resting(ctx) do
    assert {:rested, _} = Loop.check(ctx.id)
    clear_jobs()
  end

  defp coder_after(ctx, first, open \\ true),
    do: task(ctx, [[first], [%{name: "Build", type: "implement", assignee: ctx.cc}]], open)

  defp handed(ctx) do
    n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "letter", ctx.me)
    {n, "#{n}.1"}
  end

  # sunna/queue#61 example 8 (sunna/queue#56): her coder's step ready for
  # her handoff when the wait lands is handed off by no check, and a step
  # already handed off keeps its binding, no new run started for it.
  test "61 example 8: a wait landing on her coder's ready step stops its handoff; a bound step keeps its conversation",
       ctx do
    first = task(ctx, [[%{type: "draft", assignee: ctx.him}]])
    n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
    :ok = Sunna.queue_task_wait(ctx.h, n, first, "needs it", ctx.andrew)
    assert {:rested, _} = Loop.check(ctx.id)
    refute "#{n}.1" in runs(ctx)

    assert %{handed_off: false} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == "#{n}.1"))

    {m, act} = handed(ctx)
    bound = Enum.find(List.flatten(Sunna.queue_task(ctx.h, m).layers), &(&1.act_id == act))
    :ok = Sunna.queue_task_wait(ctx.h, m, first, "needs it", ctx.andrew)
    after_wait = Enum.find(List.flatten(Sunna.queue_task(ctx.h, m).layers), &(&1.act_id == act))

    assert Map.take(after_wait, [:status, :handed_off, :binding_state, :binding_session_key]) ==
             Map.take(bound, [:status, :handed_off, :binding_state, :binding_session_key])

    refute match?({:started, ^act}, Loop.check(ctx.id))
    clear_jobs()
  end

  describe "every move that can make her coder's step eligible asks her check (sunna#117)" do
    test "a review approved", ctx do
      n = coder_after(ctx, %{type: "review", assignee: ctx.him})
      resting(ctx)
      approve(ctx, n, "#{n}.1")
      handed_off_after_ask(ctx, "#{n}.2")
    end

    test "a review's changes returning to her coder's step", ctx do
      n =
        task(ctx, [
          [%{name: "Build", type: "implement", assignee: ctx.cc}],
          [%{name: "Check", type: "review", assignee: ctx.him}]
        ])

      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "letter", ctx.me)
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "built"}, ctx.andrew)
      setup_asked(ctx)
      resting(ctx)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "changes", note: "again", return_to: "#{n}.1"},
          ctx.andrew
        )

      handed_off_after_ask(ctx, "#{n}.1")
    end

    test "a waiver given", ctx do
      n = coder_after(ctx, %{type: "review", assignee: ctx.him})
      resting(ctx)
      waive(ctx, n, "#{n}.1")
      handed_off_after_ask(ctx, "#{n}.2")
    end

    test "a waiver standing: the later review waived as it becomes ready", ctx do
      n = reviewed(ctx)
      resting(ctx)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.1",
          %{outcome: "approved", note: "yes", waive_rest: true},
          ctx.andrew
        )

      handed_off_after_ask(ctx, "#{n}.3")
    end

    test "a skip", ctx do
      n = coder_after(ctx, %{type: "draft", assignee: ctx.him})
      resting(ctx)
      :ok = Sunna.queue_skip(ctx.h, n, "#{n}.1", "not needed", ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.2")
    end

    test "a step done", ctx do
      n = coder_after(ctx, %{type: "draft", assignee: ctx.him})
      resting(ctx)
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.2")
    end

    test "a reopen of her coder's blocked step", ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      :ok = Sunna.queue_block(ctx.h, n, "#{n}.1", "stuck", nil, ctx.andrew)
      setup_asked(ctx)
      resting(ctx)
      :ok = Sunna.queue_reopen(ctx.h, n, "#{n}.1", "unstuck", ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.1")
    end

    test "a task's wait released", ctx do
      first = task(ctx, [[%{type: "draft", assignee: ctx.him}]])
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      :ok = Sunna.queue_task_wait(ctx.h, n, first, "after the first", ctx.andrew)
      resting(ctx)
      :ok = Sunna.queue_task_unwait(ctx.h, n, first, "not needed", ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.1")
    end

    # sunna/queue#59: what the wait offered to no one is offered again, so
    # its clearing asks the line of a resident holding a step herself too.
    test "a task's wait released, her own step", ctx do
      first = task(ctx, [[%{type: "draft", assignee: ctx.him}]])
      n = task(ctx, [[%{name: "Draft", type: "draft", assignee: ctx.her}]])
      :ok = Sunna.queue_task_wait(ctx.h, n, first, "after the first", ctx.andrew)
      resting(ctx)
      :ok = Sunna.queue_task_unwait(ctx.h, n, first, "not needed", ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.1")
    end

    test "steps returned, freeing her coder's slot for a step on another task", ctx do
      # Code full: three handed off, and a fourth active on a task whose
      # draft is reopened, which returns it.
      for _ <- 1..3, do: handed(ctx)
      m = coder_after(ctx, %{type: "draft", assignee: ctx.him})
      :ok = Sunna.queue_finish(ctx.h, m, "#{m}.1", %{note: "drafted"}, ctx.andrew)
      :ok = Sunna.queue_hand_off(ctx.h, m, "#{m}.2", "letter", ctx.me)
      w = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      open_entries(ctx, [w])
      setup_asked(ctx)
      resting(ctx)

      :ok = Sunna.queue_reopen(ctx.h, m, "#{m}.1", "redo the draft", ctx.andrew)
      handed_off_after_ask(ctx, "#{w}.1")
    end

    test "a task's layers edited", ctx do
      n = coder_after(ctx, %{type: "draft", assignee: ctx.him})
      resting(ctx)

      :ok =
        Sunna.queue_edit_layers(
          ctx.h,
          n,
          [[%{id: "#{n}.2"}]],
          "no draft needed",
          ctx.andrew
        )

      handed_off_after_ask(ctx, "#{n}.2")
    end

    test "a step assigned to her coder", ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: "unknown"}]])
      resting(ctx)
      :ok = Sunna.queue_assign(ctx.h, n, "#{n}.1", ctx.cc, "hers to build", ctx.andrew)
      handed_off_after_ask(ctx, "#{n}.1")
    end

    test "a backlog entry opened", ctx do
      his_on_top(ctx)
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]], false)
      resting(ctx)
      open_entries(ctx, [n])
      handed_off_after_ask(ctx, "#{n}.1")
    end

    test "a slot freeing: a step done frees one for a step on another task", ctx do
      [{n1, a1} | _] = for _ <- 1..4, do: handed(ctx)
      w = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      resting(ctx)
      :ok = Sunna.queue_finish(ctx.h, n1, a1, %{note: "built"}, ctx.andrew)
      handed_off_after_ask(ctx, "#{w}.1")
    end
  end

  describe "one claim: never a second run (sunna#163)" do
    test "a direct approval starts exactly one handoff run, the second check refused", ctx do
      n = coder_after(ctx, %{type: "review", assignee: ctx.him})
      resting(ctx)
      approve(ctx, n, "#{n}.1")
      handed_off_after_ask(ctx, "#{n}.2")

      # The task-session wake's claim, or a tick, after it: nothing more.
      refute match?({:started, _}, Loop.check(ctx.id))
      assert Enum.count(runs(ctx), &(&1 == "#{n}.2")) == 1
    end

    test "a waiver starts exactly one handoff run, the second check refused", ctx do
      n = reviewed(ctx)
      resting(ctx)
      approve(ctx, n, "#{n}.1")
      waive(ctx, n, "#{n}.2")
      handed_off_after_ask(ctx, "#{n}.3")

      refute match?({:started, _}, Loop.check(ctx.id))
      assert Enum.count(runs(ctx), &(&1 == "#{n}.3")) == 1
    end
  end

  describe "her coder's handoffs come before her own steps (sunna#143, amended 2026-12-15)" do
    test "a handoff ready below her own ready step is claimed first", ctx do
      _hers = task(ctx, [[%{type: "draft", assignee: ctx.her}]])
      c = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])

      act = "#{c}.1"
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "with the handoff gone, her own step runs next", ctx do
      hers = task(ctx, [[%{type: "draft", assignee: ctx.her}]])
      {_c, _act} = handed(ctx)

      act = "#{hers}.1"
      assert {:started, ^act} = Loop.check(ctx.id)
    end
  end

  describe "only scheduled steps compete for her coder's slots (sunna#215)" do
    test "a step whose backlog entry is closed says so, never a slot wait with the slots free",
         ctx do
      his_on_top(ctx)

      closed =
        for _ <- 1..5,
            do: task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]], false)

      last = "#{List.last(closed)}.1"

      card =
        ctx.h
        |> Reads.activities(%{who: ctx.cc, views: ["ready"]})
        |> Enum.find(&(&1.act == last))

      assert card.slot_wait == nil
      assert card.explanation == "not scheduled — its backlog entry is closed"
    end
  end

  describe "a rest names what holds a ready step back (sunna#94)" do
    test "nothing of hers ready: nothing of yours is ready", ctx do
      assert {:rested, "running, holding: nothing of yours is ready in what is open"} =
               Loop.check(ctx.id)
    end

    test "a slot wait names the class, the count and the step", ctx do
      for _ <- 1..4, do: handed(ctx)
      w = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])

      assert {:rested, "running, holding: waiting for a code slot (4 of 4): #{w}.1"} ==
               Loop.check(ctx.id)
    end

    test "a closed backlog entry", ctx do
      his_on_top(ctx)
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]], false)

      assert {:rested, "running, holding: #{n}.1 is ready but its backlog entry is closed"} ==
               Loop.check(ctx.id)
    end

    test "a task's wait", ctx do
      first = task(ctx, [[%{type: "draft", assignee: ctx.him}]])
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      :ok = Sunna.queue_task_wait(ctx.h, n, first, "after the first", ctx.andrew)

      assert {:rested, "running, holding: #{n}.1 waits on task ##{first}"} ==
               Loop.check(ctx.id)
    end

    test "the first held back is named and the rest counted", ctx do
      his_on_top(ctx)

      [a, b, c] =
        for _ <- 1..3, do: task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])

      for n <- [a, b, c], do: set_entry(ctx, n, false)

      # The first in the backlog's order is named.
      [first | _] =
        for e <- Reads.backlog(ctx.h).entries, e.number in [a, b, c], do: e.number

      assert {:rested,
              "running, holding: #{first}.1 is ready but its backlog entry is closed, and 2 more"} ==
               Loop.check(ctx.id)
    end

    test "a run of hers going on its task holds it back; with a run live the line says it runs, so those words are the rest module's alone",
         ctx do
      n =
        task(ctx, [
          [
            %{name: "Draft", type: "draft", assignee: ctx.her},
            %{name: "Build", type: "implement", assignee: ctx.cc}
          ]
        ])

      # Her coder's handoff first (sunna#265); her
      # draft on the same task is then held by that run.
      build = "#{n}.2"
      assert {:started, ^build} = Loop.check(ctx.id)
      assert Loop.check(ctx.id) == :running
      assert runs(ctx) == [build]

      assert Rest.text({:held_back, {:live_run, "#{n}.1"}, 0}) ==
               "running, holding: #{n}.1's task has a run going"
    end
  end

  describe "a check resting over a step the house shows as waiting on her (sunna#224)" do
    test "is recorded naming the step and rings her witness once a day", ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      act = "#{n}.1"

      # The fault: a check that rested while the step is ready and offered.
      assert [^act] = Loop.disagreed(ctx.id, :nothing_ready)

      assert [%{kind: "work_check_disagreed", about: %{step: ^act, rest: rest}}] =
               Bells.entries(ctx.id)

      assert rest == "running, holding: nothing of yours is ready in what is open"

      # A second the same day records nothing and rings nothing new.
      assert [^act] = Loop.disagreed(ctx.id, :nothing_ready)
      assert [_one] = Bells.entries(ctx.id)
    end

    test "a resting check records one notice a step a day, never one a tick; the next local day records a new one",
         ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]])
      act = "#{n}.1"

      # The minute tick rechecks a resting line: two checks, one day.
      assert [^act] = Loop.disagreed(ctx.id, :nothing_ready)
      Clock.Fake.advance(60)
      assert [^act] = Loop.disagreed(ctx.id, :nothing_ready)
      assert [_one] = noticed(ctx)

      # Her next local day is a new ref and a new notice.
      Clock.Fake.advance(24 * 60 * 60)
      assert [^act] = Loop.disagreed(ctx.id, :nothing_ready)
      assert [first, second] = noticed(ctx)
      assert first.ref != second.ref
    end

    test "a step held back is never a disagreement", ctx do
      his_on_top(ctx)
      _n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.cc}]], false)
      assert {:rested, _} = Loop.check(ctx.id)
      assert Loop.disagreed(ctx.id, :nothing_ready) == []
      assert Bells.entries(ctx.id) == []
    end

    test "a step handed off is never a disagreement", ctx do
      handed(ctx)
      assert Loop.disagreed(ctx.id, :nothing_ready) == []
    end
  end

  # Her work stream's work_check_disagreed notices, as the log holds them.
  defp noticed(ctx) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("work-#{ctx.id}")

    for %{data: %Sunna.Events.CoderNoticed{kind: "work_check_disagreed"} = e} <- events,
        do: e
  end
end
