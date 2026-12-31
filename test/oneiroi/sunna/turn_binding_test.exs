defmodule Oneiroi.Sunna.TurnBindingTest do
  @moduledoc """
  A queue run's turn starts, and keeps going, only while its run is live
  (sunna/work#13): the start on her work stream (holder, lease, start),
  the busy refusal that puts a job off, the step's lease the check
  respects, and a stale run's queue writes refused naming the run. Each
  test is named by its acceptance example in the frozen proposal
  (`lily:design/queue-run-turn-binding.md`, revision 2); the session's
  own side, its renewals and its kills, is `TurnLeaseSessionTest`.

  A run's steps are its real jobs, run as Oban runs them. The wake port
  stands in for the brain's session as `Oneiroi.WorkTurnSession` does:
  the start the session sends, then the turn, then the completion path.
  What the test hands it as `:before_start` lands after the wake is
  handed over and before the start; `:defer` has the caller give up
  before the start, which the test then answers itself.
  """
  use Oneiroi.DataCase, async: true
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.TurnLease
  alias Oneiroi.Sunna.Work.Worker

  defmodule Port do
    @moduledoc false
    alias Oneiroi.Brain.Error

    # The session's side as `Oneiroi.WorkTurnSession` runs it, with two
    # hooks: `:before_start` (a function run after the handover, before
    # the start) and `:defer` (the caller gives up before the start: the
    # whole of the session's side kept for the test as `:deferred`).
    def wake_for(resident_id, key, note, purpose, opts) do
      with f when is_function(f, 0) <- Process.delete(:before_start), do: f.()
      if Process.get(:busy), do: busy(), else: handed(resident_id, key, note, purpose, opts)
    end

    # A session at work refuses a run's wake before any start (brain/turn#4).
    defp busy, do: {:error, Error.new(:brain_session_busy, :brain_work_busy)}

    defp handed(resident_id, key, note, purpose, opts) do
      if Process.delete(:outlast),
        do: outlast(resident_id, key, note, purpose, opts),
        else: kept(resident_id, key, note, purpose, opts)
    end

    # The caller's wait outlasted by a turn that started and runs on: its
    # lease kept (the test releases it, as the turn's end would).
    defp outlast(resident_id, key, note, purpose, opts) do
      ref = "test-outlast-" <> Ecto.UUID.generate()
      {:ok, _} = Oneiroi.Sunna.work_turn_start(resident_id, opts[:wake_refs], ref)
      send(self(), {:woke, key, purpose, note})
      Process.put(:outlast_ref, ref)
      {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
    end

    defp kept(resident_id, key, note, purpose, opts) do
      cleanup? = Process.delete(:cleanup_fails) != true

      session = fn ->
        Oneiroi.WorkTurnSession.run(
          resident_id,
          opts,
          fn -> wake(resident_id, key, note, purpose) end,
          cleanup?
        )
      end

      if Process.delete(:defer) do
        Process.put(:deferred, session)
        {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
      else
        session.()
      end
    end

    # The turn: told to the test; `:during` runs inside it; `:result`
    # (once) is its answer, else its rounds are spent and the run goes on.
    def wake(_resident_id, key, note, purpose) do
      send(self(), {:woke, key, purpose, note})
      with f when is_function(f, 0) <- Process.delete(:during), do: f.()

      case Process.delete(:result) do
        nil -> if purpose == :work, do: {:ok, %{rounds_spent: true}}, else: {:ok, %{}}
        result -> result
      end
    end

    def session_working?(_resident_id, _key), do: Process.get(:busy, false)
  end

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    ctx = %{id: resident.id, h: h, me: me, andrew: andrew}
    n = task!(ctx, "brief")

    configure(%{
      {:sunna, :wake} => Port,
      {:sunna, :work_runs_a_day} => 1000,
      {:sunna, :work_parallel_runs} => 2
    })

    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)
    Map.merge(ctx, %{n: n, act: "#{n}.1"})
  end

  # ---- the queue, the run, its jobs ----

  defp task!(ctx, slug, first \\ "draft") do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "drafted",
          layers: [
            [%{type: first, assignee: "resident:#{ctx.id}"}],
            [%{type: "review", assignee: "witness:#{ctx.h}"}]
          ]
        },
        ctx.me
      )

    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  defp run_of(ctx, act), do: Enum.find(Sunna.work_runs(ctx.id), &(&1.act == act))

  # A run claimed by the check: its run id and its conversation's key.
  defp claim!(ctx, act \\ nil) do
    act = act || ctx.act
    assert {:started, started} = Loop.check(ctx.id)
    assert act in List.wrap(started)
    %{run_id: run_id, key: key} = run_of(ctx, act)
    {run_id, key}
  end

  defp refs(ctx, run_id, turn, act \\ nil, task \\ nil),
    do: %{
      task: task || ctx.n,
      act: act || ctx.act,
      space: "house",
      work_run: run_id,
      work_turn: turn,
      work_household: ctx.h
    }

  defp ref, do: "t-#{System.unique_integer([:positive])}"

  # The session's start of a turn, as the session sends it.
  defp start(ctx, run_id, turn, ref, act \\ nil, task \\ nil),
    do: Sunna.work_turn_start(ctx.id, refs(ctx, run_id, turn, act, task), ref)

  defp jobs(run_id) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and
              fragment("? @> ?", j.args, ^%{"run_id" => run_id}),
          order_by: j.id,
          select: %{id: j.id, state: j.state, args: j.args}
        )
      )
    end)
  end

  defp waiting(run_id), do: Enum.filter(jobs(run_id), &(&1.state in ~w(available scheduled)))

  defp step(run_id) do
    assert [job] = waiting(run_id)
    job
  end

  # Runs a job as Oban runs it; a snooze puts the same job off.
  defp run!(%{id: id, args: args}) do
    set_job(id, state: "executing", attempted_at: Clock.now())
    result = Worker.run(Map.delete(args, "trace_id"))

    case result do
      {:snooze, seconds} ->
        set_job(id, state: "scheduled", scheduled_at: DateTime.add(Clock.now(), seconds, :second))

      {:error, _} ->
        set_job(id, state: "discarded")

      _done ->
        set_job(id, state: "completed")
    end

    result
  end

  defp set_job(id, set),
    do:
      Scope.platform(fn ->
        Repo.update_all(from(j in Oban.Job, where: j.id == ^id), set: set)
      end)

  defp drop_jobs(run_id),
    do:
      Scope.platform(fn ->
        Repo.delete_all(
          from(j in Oban.Job,
            where:
              j.worker == "Oneiroi.Sunna.Work.Worker" and
                fragment("? @> ?", j.args, ^%{"run_id" => run_id})
          )
        )
      end)

  defp events(ctx) do
    case Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp turned(ctx, run_id),
    do: for(%Events.ActivityRunTurned{run_id: ^run_id, turn: t} <- events(ctx), do: t)

  defp turn_ends(ctx, run_id),
    do: for(%Events.ActivityRunTurnEnded{run_id: ^run_id, turn: t} <- events(ctx), do: t)

  defp ended(ctx, run_id),
    do: for(%Events.ActivityRunEnded{run_id: ^run_id} = e <- events(ctx), do: e)

  defp leased?(ctx, run_id), do: MapSet.member?(TurnLease.leased_runs(ctx.id), run_id)

  defp expire!(ref),
    do:
      Scope.platform(fn ->
        Repo.query!(
          "UPDATE sunna_work_turn_leases SET expires_at = clock_timestamp() - interval '1 second' WHERE turn_ref = $1",
          [ref]
        )
      end)

  defp lease_row(ref),
    do: Scope.platform(fn -> Repo.get_by(TurnLease.Row, turn_ref: ref) end)

  defp cut!(ctx, run_id, seen) do
    WorkRouter.dispatch_sited(%Commands.EndActivityRun{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.id,
      run_id: run_id,
      act: ctx.act,
      cut: true,
      seen_turn: seen,
      touched: true,
      failure: "its turn ended without finishing the run (a restart or a crash)"
    })
  end

  # A stop on another of her runs pauses this one (sunna#165).
  defp stop_other!(ctx, other_run, other_act) do
    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: other_run,
        act: other_act,
        stopped: true,
        stopped_by: :witness
      })

    :ok
  end

  defp two_runs!(ctx) do
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two at once", ctx.andrew)
    m = task!(ctx, "second")
    b = "#{m}.1"
    a = ctx.act
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    {run_of(ctx, a).run_id, run_of(ctx, b).run_id, b}
  end

  defp step_of(ctx, n \\ nil, act \\ nil) do
    page = Sunna.queue_task(ctx.h, n || ctx.n)
    Enum.find(List.flatten(page.layers), &(&1.act_id == (act || ctx.act)))
  end

  # A call from a run's turn, through the one dispatch every tool takes.
  defp call(ctx, {key, run_id, turn, ref}, name, args, step \\ {nil, nil}) do
    {act, task} = step
    [family, action] = String.split(name, "_", parts: 2)

    {words, _turn} =
      Tools.execute(family, Jason.encode!(Map.put(args, :action, action)), %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: ref,
        started_at: Clock.now(),
        resident: Actor.new(:resident, ctx.id, "fake/model"),
        wake_refs: refs(ctx, run_id, turn, act, task)
      })

    words
  end

  # ---- the start ----

  test "example 1: a run cut before its start starts nothing; the next run runs turn 1 once",
       ctx do
    {run_id, key} = claim!(ctx)

    # The wake handed over, the run cut before the turn's start is sent.
    Process.put(:before_start, fn -> {:ok, [_ | _]} = cut!(ctx, run_id, nil) end)
    assert :ok = run!(step(run_id))
    refute_received {:woke, ^key, _, _}
    assert turned(ctx, run_id) == []
    refute leased?(ctx, run_id)

    {next, ^key} = claim!(ctx)
    assert next != run_id
    assert :ok = run!(step(next))
    assert_received {:woke, ^key, :work, _}
    refute_received {:woke, ^key, _, _}
    assert turned(ctx, next) == [1]
  end

  test "example 2: a cut that judged no turn started is refused once a turn starts", ctx do
    {run_id, _key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r)

    assert {:ok, []} = cut!(ctx, run_id, nil)
    assert %{run_id: ^run_id} = run_of(ctx, ctx.act)
    assert ended(ctx, run_id) == []

    # The check, its job rows gone and past the grace, leaves it too:
    # the turn holds its step's lease.
    drop_jobs(run_id)
    Clock.Fake.put(DateTime.add(Clock.now(), 10 * 60, :second))
    _ = Loop.check(ctx.id)
    assert ended(ctx, run_id) == []
  end

  test "example 3: two jobs of one turn: one starts, the other waits, then ends; the next turn is queued once",
       ctx do
    {run_id, key} = claim!(ctx)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :work, _}
    %{args: %{"turn" => 2}} = job = step(run_id)

    # The second job of turn 2 lands while the first's turn runs.
    Process.put(:during, fn ->
      send(self(), {:second, Loop.activity_turn(ctx.id, run_id, ctx.h, ctx.n, ctx.act, 2)})
    end)

    assert :ok = run!(job)
    assert_received {:second, {:snooze, 60}}
    assert_received {:woke, ^key, :work, _}

    # Once that turn has ended, the second job finds it carried on and ends.
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, ctx.n, ctx.act, 2)
    refute_received {:woke, ^key, _, _}
    assert Enum.count(turned(ctx, run_id), &(&1 == 2)) == 1
    assert Enum.count(turn_ends(ctx, run_id), &(&1 == 2)) == 1
    assert [%{args: %{"turn" => 3}}] = waiting(run_id)
  end

  test "example 4: paused between the handover and the start: the hold is recorded, the resume carries the turn once",
       ctx do
    {a_run, b_run, b} = two_runs!(ctx)
    Process.put(:before_start, fn -> :ok = stop_other!(ctx, b_run, b) end)

    assert :ok = run!(step(a_run))
    refute_received {:woke, _, _, _}
    assert turned(ctx, a_run) == []
    assert %{held_turn: "1", state: "paused"} = row(ctx, a_run)
    refute leased?(ctx, a_run)

    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert :ok = run!(step(a_run))
    assert_received {:woke, _, :work, _}
    assert turned(ctx, a_run) == [1]
  end

  test "example 5: a step out of her hands before the start ends the run as moved, unwoken",
       ctx do
    {run_id, key} = claim!(ctx)

    Process.put(:before_start, fn ->
      :ok = Sunna.queue_block(ctx.h, ctx.n, ctx.act, "waiting on him", nil, ctx.andrew)
    end)

    assert :ok = run!(step(run_id))
    refute_received {:woke, ^key, _, _}
    assert [%Events.ActivityRunEnded{moved: true}] = ended(ctx, run_id)
    assert turned(ctx, run_id) == []
    refute leased?(ctx, run_id)
  end

  # ---- the caller gone before the start (5a to 5f) ----

  test "example 5a: paused, caller gone: the hold is recorded, the lease is free, the next turn is not queued, and the resume runs turn 1 once",
       ctx do
    {a_run, b_run, b} = two_runs!(ctx)
    Process.put(:defer, true)

    # The caller gives up before the turn has started: put off, not carried on.
    assert {:snooze, 60} = run!(step(a_run))
    :ok = stop_other!(ctx, b_run, b)
    {:error, %{kind: :sunna_work_turn_paused}} = Process.delete(:deferred).()

    assert %{held_turn: "1"} = row(ctx, a_run)
    refute leased?(ctx, a_run)
    refute Enum.any?(jobs(a_run), &(&1.args["turn"] == 2))

    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [%{args: %{"turn" => 1}}] = waiting(a_run)
    assert :ok = run!(step(a_run))
    assert turned(ctx, a_run) == [1]
  end

  test "example 5b: reassigned, caller gone: the run ends as moved, the lease is free, the next check asked for, and the job ends",
       ctx do
    {run_id, _key} = claim!(ctx)
    Process.put(:defer, true)
    assert {:snooze, 60} = run!(step(run_id))

    :ok = Sunna.queue_assign(ctx.h, ctx.n, ctx.act, "witness:#{ctx.h}", "his now", ctx.andrew)
    {:error, %{kind: :sunna_work_turn_moved}} = Process.delete(:deferred).()

    assert [%Events.ActivityRunEnded{moved: true}] = ended(ctx, run_id)
    refute leased?(ctx, run_id)
    assert check_asked?(ctx)
    assert :ok = run!(step(run_id))
    assert turned(ctx, run_id) == []
  end

  test "example 5c: cut, caller gone: the lease is free at once and the next run's first turn needs no wait",
       ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:defer, true)
    assert {:snooze, 60} = run!(step(run_id))
    {:ok, _} = cut!(ctx, run_id, nil)
    before = length(events(ctx))

    {:error, %{kind: :sunna_work_run_ended}} = Process.delete(:deferred).()
    refute leased?(ctx, run_id)
    assert length(events(ctx)) == before

    {next, ^key} = claim!(ctx)
    assert {:ok, _} = start(ctx, next, 1, ref())
  end

  test "example 5d: the start succeeds after the caller has gone: the turn runs once and its job carries the run to turn 2, once",
       ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:defer, true)
    %{id: job_id} = job = step(run_id)
    assert {:snooze, 60} = run!(job)

    assert {:ok, %{rounds_spent: true}} = Process.delete(:deferred).()
    assert_received {:woke, ^key, :work, _}

    assert :ok = run!(%{job | id: job_id})
    refute_received {:woke, ^key, _, _}
    assert turned(ctx, run_id) == [1]
    assert turn_ends(ctx, run_id) == [1]
    assert [%{args: %{"turn" => 2}}] = waiting(run_id)
  end

  test "example 5e: a refused start's hold the session could not record is recorded by its job as it reads the run",
       ctx do
    {a_run, b_run, b} = two_runs!(ctx)
    Process.put(:before_start, fn -> :ok = stop_other!(ctx, b_run, b) end)
    Process.put(:cleanup_fails, true)

    assert :ok = run!(step(a_run))
    refute_received {:woke, _, _, _}
    assert %{held_turn: "1", state: "paused"} = row(ctx, a_run)
    refute leased?(ctx, a_run)

    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert :ok = run!(step(a_run))
    assert turned(ctx, a_run) == [1]
  end

  test "example 5f: a leftover job's hold for a turn already run records nothing; the resume carries the turn held",
       ctx do
    {a_run, b_run, b} = two_runs!(ctx)
    assert :ok = run!(step(a_run))
    assert :ok = run!(step(a_run))
    assert %{args: %{"turn" => 3}} = job = step(a_run)

    :ok = stop_other!(ctx, b_run, b)
    assert :ok = run!(job)
    assert %{held_turn: "3"} = row(ctx, a_run)

    assert {:error, %{kind: :sunna_work_turn_started}} =
             WorkRouter.dispatch_sited(%Commands.HoldActivityRun{
               actor: Actor.platform(),
               at: Clock.now(),
               id: ctx.id,
               run_id: a_run,
               turn: 2
             })

    assert :ok = Loop.activity_turn(ctx.id, a_run, ctx.h, ctx.n, ctx.act, 2)
    assert %{held_turn: "3"} = row(ctx, a_run)

    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [%{args: %{"turn" => 3}}] = waiting(a_run)
  end

  # ---- a busy session ----

  test "example 7: a session busy for an hour cuts nothing while the job waits; the turn starts once when it is free",
       ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:busy, true)
    assert {:snooze, 60} = run!(step(run_id))

    Clock.Fake.put(DateTime.add(Clock.now(), 60 * 60, :second))
    _ = Loop.check(ctx.id)
    assert ended(ctx, run_id) == []

    Process.put(:busy, false)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :work, _}
    assert turned(ctx, run_id) == [1]
  end

  test "example 8: blocked while its job waits, the run ends as moved without waking her", ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:busy, true)
    assert {:snooze, 60} = run!(step(run_id))

    :ok = Sunna.queue_block(ctx.h, ctx.n, ctx.act, "waiting on him", nil, ctx.andrew)
    Process.put(:busy, false)
    assert :ok = run!(step(run_id))
    refute_received {:woke, ^key, _, _}
    assert [%Events.ActivityRunEnded{moved: true}] = ended(ctx, run_id)
  end

  test "example 8a: a closing turn refused as busy is put off, never closes the run, then closes it once",
       ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:result, {:ok, %{}})
    assert :ok = run!(step(run_id))
    assert %{args: %{"turn" => "wrap"}} = wrap = step(run_id)
    assert_received {:woke, ^key, :work, _}

    # The session taken between the early look and the wrap's wake.
    Process.put(:before_start, fn -> Process.put(:busy, true) end)
    assert {:snooze, 60} = run!(wrap)
    assert %{run_id: ^run_id} = run_of(ctx, ctx.act)
    assert ended(ctx, run_id) == []
    refute_received {:woke, ^key, _, _}

    Process.put(:busy, false)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :planning, _}
    assert [%Events.ActivityRunEnded{failure: nil, cut: false}] = ended(ctx, run_id)
  end

  # ---- a node cut off, or gone ----

  test "example 10: an outlasted turn holds its step: the next turn's job waits on its lease, then starts once",
       ctx do
    {run_id, key} = claim!(ctx)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :work, _}

    # Turn 2's wait given up while the turn runs on (on this node or another).
    Process.put(:outlast, true)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :work, _}
    r = Process.delete(:outlast_ref)
    assert %{args: %{"turn" => 3}} = job = step(run_id)

    assert {:snooze, 60} = run!(job)
    refute_received {:woke, ^key, _, _}
    assert turned(ctx, run_id) == [1, 2]

    # Turn 2 ends (or its node dies and the lease runs out): turn 3 starts once.
    expire!(r)
    assert :ok = run!(step(run_id))
    assert_received {:woke, ^key, :work, _}
    assert turned(ctx, run_id) == [1, 2, 3]
  end

  test "example 11: a node that dies mid-turn: the lease runs out, the run is cut as before, and the next run is told",
       ctx do
    {run_id, key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r)
    drop_jobs(run_id)
    Clock.Fake.put(DateTime.add(Clock.now(), 5 * 60, :second))

    _ = Loop.check(ctx.id)
    assert ended(ctx, run_id) == []

    expire!(r)
    _ = Loop.check(ctx.id)
    assert [%Events.ActivityRunEnded{cut: true}] = ended(ctx, run_id)

    {next, ^key} = claim!(ctx)
    assert :ok = run!(step(next))
    assert_received {:woke, ^key, :work, note}
    assert note =~ "cut off"
  end

  test "example 12: a slow turn on a healthy node: its job row looks orphaned, its lease is live, nothing is cut",
       ctx do
    {run_id, _key} = claim!(ctx)
    assert {:ok, _} = start(ctx, run_id, 1, ref())
    [%{id: id}] = jobs(run_id)
    set_job(id, state: "executing", attempted_at: Clock.now())
    Clock.Fake.put(DateTime.add(Clock.now(), 40 * 60, :second))

    _ = Loop.check(ctx.id)
    assert ended(ctx, run_id) == []
  end

  test "example 13, from the tick: with one place, an overlong run whose turn holds its lease is asked for and marked, never cut; released, the next check cuts it",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    {run_id, _key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r)
    [%{id: id}] = jobs(run_id)
    set_job(id, state: "executing", attempted_at: Clock.now())

    # Her one place taken and nothing mechanical waiting: no check is owed.
    refute Loop.due?(ctx.id)

    # Past the stale bound, the lease still live on the database's clock.
    stale = Oneiroi.Config.fetch!(:sunna, :work_run_stale_minutes)
    Clock.Fake.put(DateTime.add(Clock.now(), (stale + 1) * 60, :second))
    assert leased?(ctx, run_id)
    assert Loop.due?(ctx.id)

    _ = Loop.check(ctx.id)
    assert ended(ctx, run_id) == []
    assert %{stop_asked: true} = lease_row(r)

    # Marked, the tick asks no more for it until the lease is gone.
    refute Loop.due?(ctx.id)
    assert {:ok, :stop_asked} = TurnLease.renew(ctx.id, r)

    :ok = Sunna.work_turn_release(ctx.id, r)
    assert Loop.due?(ctx.id)
    _ = Loop.check(ctx.id)
    assert [%{cut: true}] = ended(ctx, run_id)
  end

  test "example 14c: a renewal after the lease ran out is refused and changes nothing, with the step free or taken",
       ctx do
    {run_id, _key} = claim!(ctx)
    r1 = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r1)
    expire!(r1)
    before = lease_row(r1)

    assert {:error, %{kind: :sunna_work_turn_lease_lost}} = TurnLease.renew(ctx.id, r1)
    assert lease_row(r1) == before

    # Another turn takes the step over; the old ref still renews nothing.
    r2 = ref()

    assert :ok =
             TurnLease.take(ctx.id, %{
               household: ctx.h,
               act: ctx.act,
               run_id: run_id,
               turn: 2,
               turn_ref: r2
             })

    taken = lease_row(r2)
    assert {:error, %{kind: :sunna_work_turn_lease_lost}} = TurnLease.renew(ctx.id, r1)
    assert lease_row(r2) == taken
    assert lease_row(r1) == nil
  end

  # ---- a stale run's moves ----

  test "example 15: on her runner, a queue write from a turn whose lease was let go is refused and records nothing",
       ctx do
    {run_id, key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r)

    # Her node killed the turn and let its lease go; the runner, past the
    # kill, still sends a call carrying the turn.
    :ok = Sunna.work_turn_release(ctx.id, r)

    words =
      call(ctx, {key, run_id, 1, r}, "queue_move", %{
        task: ctx.n,
        act: ctx.act,
        move: "finish",
        note: "drafted"
      })

    assert words =~ "Not done"
    assert %{view: "active"} = step_of(ctx)
  end

  test "example 16: a cut run's turn calling finish is refused, naming the run, when it was cut and the run that has the step",
       ctx do
    {old, key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, old, 1, r)
    {:ok, _} = cut!(ctx, old, 1)
    {new, ^key} = claim!(ctx)

    assert {:error, %{kind: :sunna_work_turn_stale}} =
             Sunna.work_turn_check(ctx.id, refs(ctx, old, 1), r)

    words =
      call(ctx, {key, old, 1, r}, "queue_move", %{
        task: ctx.n,
        act: ctx.act,
        move: "finish",
        note: "drafted"
      })

    assert words =~ "Not done: this turn belongs to run #{String.slice(old, 0, 4)}… of #{ctx.act}"
    assert words =~ "which the platform cut at"
    assert words =~ "Run #{String.slice(new, 0, 4)}… has the step now."
    assert words =~ "Nothing was recorded."
    assert %{view: "active"} = step_of(ctx)
  end

  test "example 17: the stale turn's question, decision, filing and promotion are refused alike; its reads go through",
       ctx do
    {old, key} = claim!(ctx)
    r = ref()
    assert {:ok, _} = start(ctx, old, 1, r)
    {:ok, _} = cut!(ctx, old, 1)
    {_new, ^key} = claim!(ctx)
    tasks = length(Sunna.queue_tasks(ctx.h, %{}))

    for {name, args} <- [
          {"queue_question",
           %{
             task: ctx.n,
             asks: ctx.act,
             answerer: "witness:#{ctx.h}",
             decision: "which one",
             lean: "the first"
           }},
          {"queue_decide", %{task: ctx.n, act: ctx.act, outcome: "approved", note: "fine"}},
          {"queue_task_open",
           %{
             project: "p",
             slug: "found",
             title: "Found",
             outcome: "filed",
             source_task: ctx.n,
             source_act: ctx.act,
             layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]]
           }},
          {"household_promote",
           %{path: "lily/design/x.md", task: ctx.n, act: ctx.act, note: "promote"}}
        ] do
      words = call(ctx, {key, old, 1, r}, name, args)
      assert words =~ "this turn belongs to run", name <> ": " <> words
      assert words =~ "Nothing was recorded.", name
    end

    assert length(Sunna.queue_tasks(ctx.h, %{})) == tasks

    read = call(ctx, {key, old, 1, r}, "queue_task", %{task: ctx.n})
    refute read =~ "this turn belongs to run"
    refute read =~ "Not done"
  end

  test "example 18: her own decision ends the run, and her note after it in the same turn is still recorded",
       ctx do
    n = task!(ctx, "review", "review")
    act = "#{n}.1"
    :ok = Sunna.queue_skip(ctx.h, ctx.n, ctx.act, "not now", ctx.andrew)
    {run_id, key} = claim!(ctx, act)
    r = ref()
    assert {:ok, _} = start(ctx, run_id, 1, r, act, n)

    decided =
      call(
        ctx,
        {key, run_id, 1, r},
        "queue_decide",
        %{task: n, act: act, outcome: "approved", note: "reads well"},
        {act, n}
      )

    refute decided =~ "Not done"
    assert run_of(ctx, act) == nil

    noted =
      call(
        ctx,
        {key, run_id, 1, r},
        "queue_task_note",
        %{task: n, note: "one more thing"},
        {act, n}
      )

    refute noted =~ "Not done"
  end

  test "example 19: an outlasted wrap's run closes; the step's next run starts no turn until the wrap's turn ends",
       ctx do
    {run_id, key} = claim!(ctx)
    Process.put(:result, {:ok, %{}})
    assert :ok = run!(step(run_id))
    assert %{args: %{"turn" => "wrap"}} = wrap = step(run_id)

    assert_received {:woke, ^key, :work, _}

    # The wrap's turn runs on, its wait given up: the run closes.
    Process.put(:outlast, true)
    assert :ok = run!(wrap)
    assert_received {:woke, ^key, :planning, _}
    r = Process.delete(:outlast_ref)
    assert [%Events.ActivityRunEnded{}] = ended(ctx, run_id)

    Clock.Fake.put(
      DateTime.add(Clock.now(), Oneiroi.Config.fetch!(:sunna, :work_retry_seconds) + 1, :second)
    )

    {:ok, _} = Sunna.queue_reopen(ctx.h, ctx.n, ctx.act, "again", ctx.andrew) |> ok_or_already()
    {next, ^key} = claim!(ctx)
    assert {:snooze, 60} = run!(step(next))

    :ok = TurnLease.release(ctx.id, r)
    assert :ok = run!(step(next))
    assert turned(ctx, next) == [1]
  end

  defp ok_or_already(:ok), do: {:ok, :ok}
  defp ok_or_already({:ok, _} = ok), do: ok
  defp ok_or_already({:error, _}), do: {:ok, :already}

  test "example 20: a mention's turn in the task session, with no run, moves as today", ctx do
    {_run_id, key} = claim!(ctx)

    words =
      Tools.run(
        "queue_task_note",
        Jason.encode!(%{task: ctx.n, note: "from a mention"}),
        %{
          resident_id: ctx.id,
          session_key: key,
          turn_ref: ref(),
          resident: Actor.new(:resident, ctx.id),
          wake_refs: %{task: ctx.n, space: ctx.h, kind: "mention"}
        }
      )

    refute words =~ "Not done"
  end

  test "example 22: one node, a free session, no cut: the same turns as before, and no lease left behind",
       ctx do
    {run_id, key} = claim!(ctx)
    assert :ok = run!(step(run_id))
    assert :ok = run!(step(run_id))
    Process.put(:result, {:ok, %{}})
    assert :ok = run!(step(run_id))
    assert :ok = run!(step(run_id))

    for _ <- 1..3, do: assert_received({:woke, ^key, :work, _})
    assert_received {:woke, ^key, :planning, _}
    assert turned(ctx, run_id) == [1, 2, 3, "wrap"]
    # The wrap's end is the run's close, not a turn end of its own.
    assert turn_ends(ctx, run_id) == [1, 2, 3]
    assert [%Events.ActivityRunEnded{cut: false, failure: nil}] = ended(ctx, run_id)
    refute leased?(ctx, run_id)
  end

  # ---- the rule over many states ----

  # Whatever order jobs, holds, pauses and resumes land in, each turn of a
  # run starts at most once, in order; its end is recorded at most once
  # and only after it started; and a paused run's hold is never recorded
  # for a turn already begun (sunna/work#13), on the aggregate alone.
  property "the stream starts each turn once, in order, ends it once after its start, and holds only an unstarted turn" do
    check all(steps <- list_of(op(), max_length: 40)) do
      started = %Events.ActivityRunStarted{
        actor: Actor.platform(),
        at: ~U[2026-12-30 10:00:00Z],
        run_id: "r",
        household: "h",
        task: 1,
        act: "1.1",
        session_key: "k",
        day: "d"
      }

      s = Line.apply(%Line{}, started)

      Enum.reduce(steps, {s, []}, fn op, {s, log} ->
        command = command(op)
        events = List.wrap(decide(s, command))
        s = Enum.reduce(events, s, &Line.apply(&2, &1))
        {s, log ++ Enum.map(events, &{op, &1})}
      end)
      |> then(fn {_s, log} ->
        starts = for {_op, %Events.ActivityRunTurned{turn: t}} <- log, do: t
        ends = for {_op, %Events.ActivityRunTurnEnded{turn: t}} <- log, do: t
        assert starts == Enum.uniq(starts)
        assert starts == Enum.sort_by(starts, &rank/1)
        assert ends == Enum.uniq(ends)

        assert ends == Enum.sort_by(ends, &rank/1)

        # A turn's end comes after the start of that turn or a later one.
        for t <- ends do
          before =
            Enum.take_while(log, &(not match?({_, %Events.ActivityRunTurnEnded{turn: ^t}}, &1)))

          assert Enum.any?(before, fn
                   {_, %Events.ActivityRunTurned{turn: s}} -> rank(s) >= rank(t)
                   _other -> false
                 end),
                 inspect(t)
        end

        Enum.reduce(log, nil, fn
          {_op, %Events.ActivityRunTurned{turn: t}}, _last -> t
          {_op, %Events.ActivityRunHeld{turn: t}}, last -> assert(rank(t) > rank(last)) && last
          _other, last -> last
        end)
      end)
    end
  end

  defp op,
    do:
      one_of([
        tuple({constant(:start), turn()}),
        tuple({constant(:end_turn), turn()}),
        tuple({constant(:hold), turn()}),
        constant(:pause),
        constant(:resume)
      ])

  defp turn, do: one_of([integer(1..4), constant("wrap")])

  defp command({:start, t}),
    do: %Commands.TurnActivityRun{
      actor: Actor.platform(),
      at: ~U[2026-12-30 10:00:00Z],
      id: "x",
      run_id: "r",
      turn: t,
      turn_ref: "ref-#{t}"
    }

  defp command({:end_turn, t}),
    do: %Commands.EndActivityRunTurn{
      actor: Actor.platform(),
      at: ~U[2026-12-30 10:00:00Z],
      id: "x",
      run_id: "r",
      turn: t,
      cause: "other"
    }

  defp command({:hold, t}),
    do: %Commands.HoldActivityRun{
      actor: Actor.platform(),
      at: ~U[2026-12-30 10:00:00Z],
      id: "x",
      run_id: "r",
      turn: t
    }

  defp command(:pause), do: :pause
  defp command(:resume), do: :resume

  defp decide(_s, :pause),
    do: %Events.ActivityRunPaused{
      actor: Actor.platform(),
      at: ~U[2026-12-30 10:00:00Z],
      id: "x",
      run_id: "r"
    }

  defp decide(_s, :resume),
    do: %Events.ActivityRunResumed{
      actor: Actor.platform(),
      at: ~U[2026-12-30 10:00:00Z],
      id: "x",
      run_id: "r",
      held_turn: nil
    }

  defp decide(s, command) do
    case Line.execute(s, command) do
      {:error, _} -> []
      events -> events
    end
  end

  defp rank(nil), do: 0
  defp rank("wrap"), do: 1_000
  defp rank(n), do: n

  defp row(ctx, run_id),
    do: Scope.resident(ctx.id, fn -> Repo.get_by(Oneiroi.Sunna.Store.WorkRun, run_id: run_id) end)

  defp check_asked?(ctx) do
    Scope.platform(fn ->
      Repo.exists?(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and j.state in ["available", "scheduled"] and
              fragment("? @> ?", j.args, ^%{"resident_id" => ctx.id, "turn" => "check"})
        )
      )
    end)
  end
end
