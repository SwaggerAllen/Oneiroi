defmodule Oneiroi.Sunna.WorkCareHoldTest do
  @moduledoc """
  Care-held time off the stale bound (sunna#186), on the suite's clock in
  her zone, the bound at 180 minutes and the dead grace 120 seconds, no
  quiet hours unless a test sets them, her setting held (a resident made
  now starts held) unless a test says otherwise. Each test is named by
  its acceptance example, A1 to A13, in sunna#186's tested-by clause.

  A run's steps are its real jobs, run here as Oban runs them, as in
  `WorkQuietTest`: the row marked executing, the worker's answer recorded
  on the same row, a snooze putting the same job off. A free-time pass is
  a real free-time conversation with a turn open, so it holds the line
  until its planning turn closes it or it falls out of care's three-hour
  window (sunna#96).
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Work
  alias Oneiroi.Sunna.Work.Projector

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.Session
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Clock.Ticks
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Projectors
  alias Oneiroi.Sunna.Store.FreeTimeRun
  alias Oneiroi.Sunna.Store.WorkLine
  alias Oneiroi.Sunna.Store.WorkRun
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  defmodule Port do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    # The wake port as a run meets it: each wake told to the test, and a
    # work turn carries on (its rounds spent), so its next step is queued.
    def wake(resident_id, key, note, purpose) do
      send(self(), {:woke, key, purpose, note})

      Scope.resident(resident_id, fn ->
        Repo.update_all(
          from(s in Session, where: s.key == ^key),
          set: [last_turn_at: Clock.now()]
        )
      end)

      if purpose == :work, do: {:ok, %{rounds_spent: true}}, else: {:ok, %{}}
    end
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

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "brief",
          title: "The brief",
          outcome: "drafted for his read",
          layers: [
            [%{type: "draft", assignee: "resident:#{resident.id}"}],
            [%{type: "review", assignee: "witness:#{witness.id}"}]
          ]
        },
        me
      )

    configure(%{
      {:sunna, :wake} => Port,
      {:sunna, :work_run_stale_minutes} => 180,
      {:sunna, :work_runs_a_day} => 1000
    })

    :ok = Sunna.set_quiet_hours(resident.id, nil, nil, andrew)

    %{id: resident.id, h: h, n: n, act: "#{n}.1", me: me, andrew: andrew}
  end

  # ---- the clock, the run and its jobs ----

  defp at!(hhmm, day \\ "2026-10-26"), do: Clock.Fake.put(utc(hhmm, day))

  defp utc(hhmm, day), do: DateTime.from_iso8601("#{day}T#{hhmm}:00Z") |> elem(1)

  defp same?(%DateTime{} = a, hhmm, day \\ "2026-10-26"),
    do: DateTime.compare(a, utc(hhmm, day)) == :eq

  defp quiet!(ctx, from, to), do: :ok = Sunna.set_quiet_hours(ctx.id, from, to, ctx.andrew)

  defp work_keys(ctx),
    do: for(%{kind: "work", key: key} <- Kumbukumbu.sessions({:resident, ctx.id}), do: key)

  # A run claimed now, its first turn done and carried on: the step due
  # next is turn 2.
  defp claimed(ctx) do
    act = ctx.act
    before = work_keys(ctx)
    assert {:started, ^act} = Loop.check(ctx.id)
    [key] = work_keys(ctx) -- before
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert %{args: %{"turn" => 2}} = step(key)
    key
  end

  defp jobs(key) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and
              fragment("? @> ?", j.args, ^%{"session_key" => key}),
          order_by: j.id,
          select: %{id: j.id, state: j.state, at: j.scheduled_at, args: j.args}
        )
      )
    end)
  end

  defp step(key) do
    assert [job] = Enum.filter(jobs(key), &(&1.state in ~w(available scheduled)))
    job
  end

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

  # The check jobs asked for her line, available or scheduled.
  defp checks(ctx) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and j.state in ["available", "scheduled"] and
              fragment("? @> ?", j.args, ^%{"resident_id" => ctx.id, "turn" => "check"}),
          select: j.id
        )
      )
    end)
  end

  defp clear_checks(ctx),
    do:
      Scope.platform(fn ->
        Repo.delete_all(from(j in Oban.Job, where: j.id in ^checks(ctx)))
      end)

  defp events(ctx) do
    case Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp holds(ctx),
    do:
      Enum.filter(
        events(ctx),
        &match?(
          %m{} when m in [Events.QuietHoldOpened, Events.QuietHoldMoved, Events.QuietHoldClosed],
          &1
        )
      )

  # A run's row by its conversation's key: its run id is its own since
  # task sessions (sunna#188), one live run to a session.
  defp row(ctx, key),
    do:
      Scope.resident(ctx.id, fn ->
        Repo.one(from(r in WorkRun, where: r.run_id == ^key or r.key == ^key))
      end)

  # A free-time pass begun now, in a conversation with a turn open: it
  # holds her line until its planning turn closes it (`close_pass!/2`) or
  # it falls out of care's window, three hours on.
  defp pass!(ctx) do
    {:ok, key} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.h], ctx.andrew)

    Scope.resident(ctx.id, fn ->
      Repo.update_all(
        from(s in Session, where: s.key == ^key),
        set: [open_turn_ref: "pass-turn", open_turn_at: Clock.now()]
      )
    end)

    now = Clock.now()

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Commands.RecordFreeTime{
        actor: Actor.new(:job, "sunna_free_time"),
        at: now,
        id: ctx.id,
        day: Date.to_iso8601(DateTime.to_date(now)),
        slot: Ticks.now_hhmm(now),
        session_key: key
      })

    key
  end

  # Its planning turn closes the pass.
  defp close_pass!(ctx, key),
    do:
      Scope.resident(ctx.id, fn ->
        Repo.update_all(
          from(r in FreeTimeRun, where: r.session_key == ^key),
          set: [planning_nanos: 1]
        )
      end)

  defp end_run!(ctx, fields),
    do:
      WorkRouter.dispatch_sited(
        struct(
          Commands.EndActivityRun,
          [actor: Actor.new(:job, "sunna_work"), at: Clock.now(), id: ctx.id] ++ fields
        )
      )

  # ---- the bound (sunna#186) ----

  test "A1: a run held behind a pass longer than the bound is not ended as stalled; its hold closes with 190 minutes and the next turn runs in the same conversation",
       ctx do
    at!("13:50")
    key = claimed(ctx)

    # The pass begins as the step comes due (the proposal's 14:30 pass
    # would leave care's three-hour window at 17:30, before its 17:35
    # close: sunna#96's window, unchanged).
    at!("14:32")
    pass = pass!(ctx)
    %{id: job} = step(key)
    assert {:snooze, 600} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert [%Events.QuietHoldOpened{holds: ["care"], until: nil, at: opened}] = holds(ctx)
    assert same?(opened, "14:32")

    # 190 minutes since the claim, 148 of them held: 42.
    at!("17:00")
    assert :running = Loop.check(ctx.id)
    assert %{id: ^job} = step(key)

    at!("17:32")
    assert {:snooze, 600} = run!(step(key))
    at!("17:35")
    close_pass!(ctx, pass)

    at!("17:42")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert [_opened, %Events.QuietHoldClosed{held_seconds: 11_400, since: since}] = holds(ctx)
    assert same?(since, "14:32")
    assert %{held_seconds: 11_400, held_since: nil, holds: []} = row(ctx, key)
    assert [^key] = work_keys(ctx)
  end

  test "A2: a run whose snoozed job died while care-held is still ended by sunna#70, its hold closed at the end; the activity runs again, told of the cut, once care lifts",
       ctx do
    at!("13:50")
    key = claimed(ctx)
    at!("14:30")
    pass = pass!(ctx)
    at!("14:32")
    %{id: job} = step(key)
    assert {:snooze, 600} = run!(step(key))

    at!("15:10")
    set_job(job, state: "discarded")

    at!("15:11")
    assert :stalled = Loop.check(ctx.id)

    assert [
             %Events.QuietHoldOpened{holds: ["care"]},
             %Events.QuietHoldClosed{held_seconds: 2340}
           ] = holds(ctx)

    assert [%Events.ActivityRunEnded{cut: true}] =
             for(%Events.ActivityRunEnded{} = e <- events(ctx), do: e)

    # Care still holds new claims.
    assert :care = Loop.check(ctx.id)

    at!("16:00")
    close_pass!(ctx, pass)
    at!("16:01")
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    # The next run is a new run in her one session for the task (sunna#188).
    assert [^key] = work_keys(ctx)
    new_key = key
    assert :ok = run!(step(new_key))
    assert_received {:woke, ^new_key, :work, note}
    assert note =~ "Your last run of this activity was cut off."
  end

  test "A3: a pass that never closes: care lifts at the window's end, the next execution closes the hold, not stalled",
       ctx do
    at!("13:50")
    key = claimed(ctx)
    at!("14:30")
    _pass = pass!(ctx)
    at!("14:32")
    assert {:snooze, 600} = run!(step(key))

    at!("17:22")
    assert {:snooze, 600} = run!(step(key))

    # 17:30 is the window's end; the step's next execution finds neither.
    at!("17:32")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert [_opened, %Events.QuietHoldClosed{held_seconds: 10_800}] = holds(ctx)

    at!("17:33")
    assert :running = Loop.check(ctx.id)
  end

  test "A4: care, then quiet hours: one hold from 22:45, its end moved to 07:00, closed there with 8 h 15 min held once",
       ctx do
    quiet!(ctx, "23:00", "07:00")
    at!("22:20")
    key = claimed(ctx)
    at!("22:30")
    pass = pass!(ctx)

    at!("22:45")
    assert {:snooze, 600} = run!(step(key))
    at!("22:55")
    assert {:snooze, 600} = run!(step(key))

    at!("23:05")
    assert {:snooze, 28_500} = run!(step(key))
    at!("23:40")
    close_pass!(ctx, pass)

    at!("02:00", "2026-10-27")
    assert :running = Loop.check(ctx.id)

    at!("07:00", "2026-10-27")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    assert [
             %Events.QuietHoldOpened{holds: ["care"], until: nil, at: opened},
             %Events.QuietHoldMoved{holds: ["quiet", "care"], until: until},
             %Events.QuietHoldClosed{held_seconds: 29_700, since: since}
           ] = holds(ctx)

    assert same?(opened, "22:45")
    assert same?(since, "22:45")
    assert same?(until, "07:00", "2026-10-27")
  end

  # A step held by quiet hours from 02:00, turned care-only at 07:00 by a
  # one-off pass from 06:50.
  defp quiet_then_care(ctx) do
    quiet!(ctx, "01:55", "07:00")
    at!("01:50")
    key = claimed(ctx)

    at!("02:00")
    assert {:snooze, 18_000} = run!(step(key))
    at!("06:50")
    pass = pass!(ctx)

    at!("07:00")
    assert {:snooze, 600} = run!(step(key))

    assert [
             %Events.QuietHoldOpened{holds: ["quiet"]},
             %Events.QuietHoldMoved{holds: ["care"], until: nil}
           ] = holds(ctx)

    assert %{holds: ["care"], held_until: nil, held_since: since} = row(ctx, key)
    assert same?(since, "02:00")
    {key, pass}
  end

  test "A5: quiet hours, then care: the hold stays open from 02:00 as care-only and closes when neither holds",
       ctx do
    {key, pass} = quiet_then_care(ctx)

    # Care-only executions record nothing new.
    at!("07:10")
    assert {:snooze, 600} = run!(step(key))
    assert length(holds(ctx)) == 2

    at!("08:10")
    close_pass!(ctx, pass)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    assert [_opened, _moved, %Events.QuietHoldClosed{held_seconds: 22_200, since: since}] =
             holds(ctx)

    assert same?(since, "02:00")
  end

  test "A5 (assertion): a change to her quiet hours while the hold is care-only moves no job and asks the check; the next execution reads both holds and keeps the 02:00 start",
       ctx do
    {key, _pass} = quiet_then_care(ctx)

    for t <- ["07:10", "07:20", "07:30"] do
      at!(t)
      assert {:snooze, 600} = run!(step(key))
    end

    %{id: job, at: due} = step(key)
    assert same?(due, "07:40")
    clear_checks(ctx)
    quiet!(ctx, "07:00", "09:00")
    assert %{id: ^job, at: ^due} = step(key)
    assert [_check] = checks(ctx)

    at!("07:40")
    assert {:snooze, 4800} = run!(step(key))

    assert [_opened, _care, %Events.QuietHoldMoved{holds: ["quiet", "care"], until: until}] =
             holds(ctx)

    assert same?(until, "09:00")
    assert %{held_since: since, held_seconds: 0} = row(ctx, key)
    assert same?(since, "02:00")
  end

  test "A6: a run with no hold is stalled past the bound, as today", ctx do
    at!("09:00")
    key = claimed(ctx)

    at!("12:00")
    assert :running = Loop.check(ctx.id)
    at!("12:01")
    assert :stalled = Loop.check(ctx.id)
    assert holds(ctx) == []
    assert row(ctx, key) == nil
  end

  test "A7: unheld time, a closed care hold of 90 minutes, then unheld again: not stalled at 13:10, stalled at 14:31",
       ctx do
    at!("10:00")
    key = claimed(ctx)
    at!("11:35")
    pass = pass!(ctx)

    at!("11:40")
    assert {:snooze, 600} = run!(step(key))
    at!("13:05")
    close_pass!(ctx, pass)

    at!("13:10")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert %{held_seconds: 5400, held_since: nil} = row(ctx, key)
    assert :running = Loop.check(ctx.id)

    at!("14:30")
    assert :running = Loop.check(ctx.id)
    at!("14:31")
    assert :stalled = Loop.check(ctx.id)
  end

  test "A8: with the setting on, a care hold inside quiet hours is recorded with no quiet fact",
       ctx do
    :ok = Sunna.set_work_in_quiet_hours(ctx.id, "on", ctx.andrew)
    quiet!(ctx, "11:00", "13:30")
    at!("10:50")
    key = claimed(ctx)
    at!("11:00")
    pass = pass!(ctx)

    at!("11:05")
    assert {:snooze, 600} = run!(step(key))
    at!("11:30")
    close_pass!(ctx, pass)
    at!("11:35")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    assert [
             %Events.QuietHoldOpened{holds: ["care"], until: nil},
             %Events.QuietHoldClosed{held_seconds: 1800}
           ] = holds(ctx)
  end

  test "A9: a care-only hold whose quiet hours change to a window not holding now: no job moved, the check asked, the next execution reads both",
       ctx do
    at!("11:50")
    key = claimed(ctx)
    at!("12:00")
    _pass = pass!(ctx)
    assert {:snooze, 600} = run!(step(key))
    %{id: job, at: due} = step(key)

    at!("12:05")
    clear_checks(ctx)
    quiet!(ctx, "14:00", "16:00")
    assert %{id: ^job, at: ^due} = step(key)
    assert [_check] = checks(ctx)

    at!("12:10")
    assert {:snooze, 600} = run!(step(key))
    assert [%Events.QuietHoldOpened{holds: ["care"]}] = holds(ctx)
  end

  test "A10: the witness skips the care wait at 15:03, off the step's grid: the 15:10 execution closes the hold with 30 minutes held",
       ctx do
    at!("14:30")
    key = claimed(ctx)
    at!("14:35")
    _pass = pass!(ctx)

    for t <- ["14:40", "14:50", "15:00"] do
      at!(t)
      assert {:snooze, 600} = run!(step(key))
    end

    %{id: job, at: due} = step(key)
    at!("15:03")
    assert :ok = Sunna.work_skip_care(ctx.id, "the doc is due", ctx.andrew)
    assert %{id: ^job, at: ^due} = step(key)

    at!("15:10")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    assert [_opened, %Events.QuietHoldClosed{held_seconds: 1800, since: since}] = holds(ctx)
    assert same?(since, "14:40")
  end

  test "A11: a run moved by hand while care-held: the hold closes at the end with its time, and the held step then does nothing",
       ctx do
    at!("14:30")
    key = claimed(ctx)
    at!("14:35")
    _pass = pass!(ctx)
    at!("14:40")
    %{id: job} = step(key)
    assert {:snooze, 600} = run!(step(key))

    at!("15:20")

    assert {:ok, [%Events.QuietHoldClosed{held_seconds: 2400}, %Events.ActivityRunEnded{}]} =
             end_run!(ctx, act: ctx.act, moved: true)

    assert :ok = run!(%{id: job, args: step(key).args})
    refute_received {:woke, _, _, _}
    assert length(holds(ctx)) == 2
  end

  # A task of hers in the house, open in the backlog, so her line may run
  # it beside the first (sunna#264).
  defp task!(ctx, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "drafted",
          layers: [
            [%{type: "draft", assignee: "resident:#{ctx.id}"}],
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

  defp parallel!(ctx, n) do
    configure(%{{:sunna, :work_parallel_runs} => n})
    assert {:ok, %{n: ^n}} = Sunna.work_set_parallel(ctx.id, n, "more at once", ctx.andrew)
  end

  test "A12: two runs care-held from 14:31 and 14:34 each close their own hold at their own execution; a run claimed after starts with none",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"

    at!("14:20")
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka, run_id: ra} = Enum.find(Sunna.work_runs(ctx.id), &(&1.act == a))
    %{key: kb} = Enum.find(Sunna.work_runs(ctx.id), &(&1.act == b))
    assert :ok = run!(step(ka))
    assert :ok = run!(step(kb))

    at!("14:30")
    pass = pass!(ctx)
    at!("14:31")
    assert {:snooze, 600} = run!(step(ka))
    at!("14:34")
    assert {:snooze, 600} = run!(step(kb))
    assert same?(row(ctx, ka).held_since, "14:31")
    assert same?(row(ctx, kb).held_since, "14:34")

    at!("16:00")
    close_pass!(ctx, pass)

    at!("16:02")
    assert :ok = run!(step(ka))
    assert %{held_seconds: 5460, held_since: nil} = row(ctx, ka)
    assert %{held_seconds: 0} = row_b = row(ctx, kb)
    assert same?(row_b.held_since, "14:34")

    at!("16:05")
    assert :ok = run!(step(kb))
    assert %{held_seconds: 5460, held_since: nil} = row(ctx, kb)

    assert [
             %Events.QuietHoldOpened{act: ^a},
             %Events.QuietHoldOpened{act: ^b},
             %Events.QuietHoldClosed{act: ^a, held_seconds: 5460},
             %Events.QuietHoldClosed{act: ^b, held_seconds: 5460}
           ] = holds(ctx)

    # A's run ends; the run the check claims in its place, in A's task
    # session (sunna#188), starts with none.
    assert {:ok, _} = end_run!(ctx, run_id: ra)
    before = work_keys(ctx)
    assert {:started, ^a} = Loop.check(ctx.id)
    assert work_keys(ctx) == before
    assert %{held_seconds: 0, held_since: nil, holds: []} = row = row(ctx, ka)
    assert row.run_id != ra
  end

  test "A13: a care-held run paused at 10:30 and resumed at 15:00 under a later pass: clock and hold both from 15:00, 40 minutes held, stalled only at 18:41",
       ctx do
    parallel!(ctx, 2)
    at!("09:50")
    key = claimed(ctx)

    at!("10:00")
    first = pass!(ctx)
    assert {:snooze, 600} = run!(step(key))

    # A stop on another run of hers pauses this one (sunna#165).
    at!("10:30")

    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.StartActivityRun{
        actor: Actor.new(:job, "sunna_work"),
        at: Clock.now(),
        id: ctx.id,
        run_id: "other-run",
        household: ctx.h,
        task: ctx.n + 1000,
        act: "#{ctx.n + 1000}.1",
        session_key: "other-run",
        day: "2026-10-26",
        ceiling: 2
      })

    assert {:ok, [%Events.ActivityRunEnded{stopped: true}, %Events.ActivityRunPaused{}]} =
             end_run!(ctx, run_id: "other-run", stopped: true, stopped_by: :witness)

    # Its held step's job executes while paused, as Oban runs it: its
    # hold is recorded, so the resume will carry the turn, and it touches
    # nothing of the care hold (sunna#165). The job completes.
    at!("10:40")
    assert %{args: %{"turn" => 2}} = held = step(key)
    assert :ok = run!(held)
    assert %{state: "paused", held_turn: "2"} = row(ctx, key)
    assert [%Events.QuietHoldOpened{}] = holds(ctx)
    assert [] = Enum.filter(jobs(key), &(&1.state in ~w(available scheduled)))

    at!("11:00")
    close_pass!(ctx, first)
    at!("14:00")
    assert :stopped = Loop.check(ctx.id)

    at!("14:30")
    second = pass!(ctx)

    at!("15:00")
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert %{state: "running", held_seconds: 0} = resumed = row(ctx, key)
    assert same?(resumed.held_since, "15:00")
    assert same?(resumed.clock_at, "15:00")

    # The resume carries turn 2 as a new job, beside the completed one.
    assert [%{state: "completed"}, %{state: "available", args: %{"turn" => 2}}] =
             Enum.filter(jobs(key), &(&1.args["turn"] == 2))

    assert {:snooze, 600} = run!(step(key))

    for t <- ["15:10", "15:20", "15:30"] do
      at!(t)
      assert {:snooze, 600} = run!(step(key))
    end

    at!("15:35")
    close_pass!(ctx, second)

    at!("15:40")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    assert [_opened, %Events.QuietHoldClosed{held_seconds: 2400, since: since}] = holds(ctx)
    assert same?(since, "15:00")

    at!("18:39")
    assert :running = Loop.check(ctx.id)
    at!("18:41")
    assert :stalled = Loop.check(ctx.id)
  end

  # ---- replay (sunna#186's events) ----

  test "a rebuild of the projection reads a run paused under an open hold as held from its resume, and the aggregate folds the same",
       ctx do
    parallel!(ctx, 2)
    at!("09:50")
    key = claimed(ctx)
    at!("10:00")
    _pass = pass!(ctx)
    assert {:snooze, 600} = run!(step(key))

    at!("10:30")

    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.StartActivityRun{
        actor: Actor.new(:job, "sunna_work"),
        at: Clock.now(),
        id: ctx.id,
        run_id: "other-run",
        household: ctx.h,
        task: ctx.n + 1000,
        act: "#{ctx.n + 1000}.1",
        session_key: "other-run",
        day: "2026-10-26",
        ceiling: 2
      })

    {:ok, _} = end_run!(ctx, run_id: "other-run", stopped: true, stopped_by: :witness)

    at!("15:00")
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)

    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000)

    Scope.platform(fn ->
      Repo.delete_all(from(q in WorkLine, where: q.resident_id == ^ctx.id))
      Repo.delete_all(from(r in WorkRun, where: r.resident_id == ^ctx.id))
    end)

    name = "sunna_work_replay_#{System.unique_integer([:positive])}"

    recorded
    |> Enum.with_index(1)
    |> Enum.each(fn {r, i} ->
      assert :ok =
               Projector.handle(r.data, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "work-" <> ctx.id
               })
    end)

    assert %{state: "running", held_seconds: 0, holds: ["care"]} = rebuilt = row(ctx, key)
    assert same?(rebuilt.held_since, "15:00")
    assert same?(rebuilt.clock_at, "15:00")

    state = Enum.reduce(recorded, %Line{}, &Line.apply(&2, &1.data))
    # Runs are kept by run id (sunna#163); this one is in the session `key`.
    assert [%{state: :running, holds: ["care"], held_since: since}] =
             for({_id, %{key: ^key} = run} <- state.runs, do: run)

    assert same?(since, "15:00")
  end
end
