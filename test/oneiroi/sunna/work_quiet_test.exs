defmodule Oneiroi.Sunna.WorkQuietTest do
  @moduledoc """
  Work in quiet hours, held (sunna#173 to #177), on the suite's clock: 12:00
  in her zone, quiet hours 11:00 to 13:30, the setting held (a resident
  made now starts held) unless a test says otherwise. Each acceptance
  example is named by its number in the decision transfer's contract.

  A run's steps are its real jobs, run here as Oban runs them: the row
  marked executing, the worker's answer recorded on the same row, a snooze
  putting the same job off to its new instant on the fake clock. So a
  held step is asserted to be the same job, with the same conversation,
  from the hold's start to its end.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Work.Projector

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.Session
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Clock.Ticks
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Projectors
  alias Oneiroi.Sunna.Store.WorkLine
  alias Oneiroi.Sunna.Store.WorkRun
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  defmodule Port do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    # The wake port as a run meets it, in the test's own process: each
    # wake told to the test; a work turn carries on (its rounds spent)
    # unless the test says `:carry` is off; a turn may run until an
    # instant the test names (`:runs_until`), as a turn in flight does.
    def wake(resident_id, key, note, purpose) do
      send(self(), {:woke, key, purpose, note})

      # A wake that lands is a turn of hers begun in the conversation, as
      # a real one records it: the run reached her (sunna#172).
      Scope.resident(resident_id, fn ->
        Repo.update_all(
          from(s in Session, where: s.key == ^key),
          set: [last_turn_at: Clock.now()]
        )
      end)

      case Process.delete(:runs_until) do
        %DateTime{} = until -> Clock.Fake.put(until)
        nil -> :ok
      end

      if purpose == :work and Process.get(:carry, true),
        do: {:ok, %{rounds_spent: true}},
        else: {:ok, %{}}
    end
  end

  @stale 180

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

    wake = Oneiroi.Config.fetch!(:sunna, :wake)

    configure(%{
      {:sunna, :wake} => Port,
      {:sunna, :work_run_stale_minutes} => @stale,
      {:sunna, :work_runs_a_day} => 1000
    })

    %{id: resident.id, h: h, n: n, act: "#{n}.1", me: me, andrew: andrew, wake: wake}
  end

  # ---- the clock, the setting and the run ----

  defp at!(hhmm, day \\ "2026-10-26"),
    do: Clock.Fake.put(DateTime.from_iso8601("#{day}T#{hhmm}:00Z") |> elem(1))

  defp utc(hhmm, day \\ "2026-10-26"), do: DateTime.from_iso8601("#{day}T#{hhmm}:00Z") |> elem(1)

  defp quiet!(ctx, from \\ "11:00", to \\ "13:30"),
    do: :ok = Sunna.set_quiet_hours(ctx.id, from, to, ctx.andrew)

  defp set!(ctx, setting), do: :ok = Sunna.set_work_in_quiet_hours(ctx.id, setting, ctx.andrew)

  defp started(ctx) do
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)

    [%{key: key} | _] =
      Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work"))

    key
  end

  defp line(ctx), do: Scope.resident(ctx.id, fn -> Repo.one(from(q in WorkLine, limit: 1)) end)

  # Every job of the run's conversation, oldest first.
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

  # The run's one job not yet done: the step that carries it.
  defp step(key) do
    assert [job] = Enum.filter(jobs(key), &(&1.state in ~w(available scheduled)))
    job
  end

  # The jobs for one turn of the conversation: one, whatever happened.
  defp for_turn(key, turn), do: Enum.filter(jobs(key), &(&1.args["turn"] == turn))

  # Runs a job as Oban runs it: executing, the worker's answer, recorded
  # on the same row; a snooze puts the same job off to its new instant.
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

  defp delete_job(id),
    do: Scope.platform(fn -> Repo.delete_all(from(j in Oban.Job, where: j.id == ^id)) end)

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

  defp rests(ctx), do: for(%Events.WorkRested{reason: r} <- events(ctx), do: r)

  # A free-time pass begun now: live for fifteen minutes (sunna#96), its
  # conversation one no turn ever ran in.
  defp pass!(ctx) do
    now = Clock.now()

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Commands.RecordFreeTime{
        actor: Actor.new(:job, "sunna_free_time"),
        at: now,
        id: ctx.id,
        day: Date.to_iso8601(DateTime.to_date(now)),
        slot: Ticks.now_hhmm(now),
        session_key: "pass-#{System.unique_integer([:positive])}"
      })

    :ok
  end

  # A run started at 10:50, outside quiet hours, its first turn done and
  # its second carried on: the step due next is turn 2.
  defp live_run(ctx) do
    at!("10:50")
    quiet!(ctx)
    key = started(ctx)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert %{args: %{"turn" => 2}} = step(key)
    key
  end

  # ---- the check (sunna#174) ----

  test "A1: nothing running, an activity ready: the check rests once, naming quiet hours, and opens nothing",
       ctx do
    quiet!(ctx)
    assert :quiet = Loop.check(ctx.id)

    assert Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work")) == []
    act = ctx.act

    assert %{view: "ready"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, ctx.n).layers), &(&1.act_id == act))

    assert %{rested: "waiting: quiet hours, until 13:30", running_act: nil} =
             Sunna.work_line(ctx.id)

    at!("12:01")
    assert :quiet = Loop.check(ctx.id)
    assert rests(ctx) == ["waiting: quiet hours, until 13:30"]
    assert holds(ctx) == []

    # At their end the line starts.
    at!("13:30")
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  test "A2: on, a live run goes through quiet hours and nothing of a hold is written", ctx do
    set!(ctx, "on")
    key = live_run(ctx)

    at!("11:05")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert %{held: nil, work_in_quiet_hours: "on"} = Sunna.work_line(ctx.id)
    assert holds(ctx) == []
    assert %{held_since: nil, held_until: nil, held_seconds: 0} = line(ctx)
  end

  test "A3: held, with quiet hours whose start is their end, the line runs as with the setting on",
       ctx do
    quiet!(ctx, "12:00", "12:00")
    key = started(ctx)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert holds(ctx) == []
  end

  test "A21 (words): a check inside quiet hours while her free time is live names both holds",
       ctx do
    quiet!(ctx)
    pass!(ctx)
    assert :quiet = Loop.check(ctx.id)

    assert %{rested: "waiting: quiet hours, until 13:30; and her free time"} =
             Sunna.work_line(ctx.id)

    # Her free time ends inside them: the rest names quiet hours alone.
    at!("12:20")
    assert :quiet = Loop.check(ctx.id)
    assert %{rested: "waiting: quiet hours, until 13:30"} = Sunna.work_line(ctx.id)
  end

  test "the witness's skip of the care wait lifts her free time alone, never a quiet hold", ctx do
    quiet!(ctx)
    pass!(ctx)
    assert :quiet = Loop.check(ctx.id)
    Clock.Fake.advance(1)
    assert :ok = Sunna.work_skip_care(ctx.id, "the doc is due", ctx.andrew)
    assert :quiet = Loop.check(ctx.id)
    assert %{rested: "waiting: quiet hours, until 13:30"} = Sunna.work_line(ctx.id)
  end

  test "A22: the house queue paused during quiet hours still rests the line at their end", ctx do
    quiet!(ctx)
    assert :quiet = Loop.check(ctx.id)
    :ok = Sunna.queue_pause(ctx.h, "a pause", ctx.andrew)

    at!("13:30")
    assert {:rested, "paused: the house queue is paused"} = Loop.check(ctx.id)
    assert Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work")) == []
  end

  test "A25: her Claude Code's activity is not handed off until quiet hours end; a live handoff run is held",
       ctx do
    {:ok, _code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.h], ctx.me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok =
      Sunna.queue_edit_layers(
        ctx.h,
        ctx.n,
        [
          [%{id: ctx.act}],
          [%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}],
          # The review stays: a task's reviews change only by the gate
          # act (sunna/queue#31), so the edit keeps it, after the build.
          [%{id: "#{ctx.n}.2"}]
        ],
        "her Claude Code builds it",
        ctx.andrew
      )

    :ok = Sunna.queue_skip(ctx.h, ctx.n, ctx.act, "not this one", ctx.andrew)
    build = "#{ctx.n}.3"

    quiet!(ctx)
    assert :quiet = Loop.check(ctx.id)
    assert Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work")) == []

    # Live before quiet hours, the handoff run's next step is held.
    at!("10:50")
    assert {:started, ^build} = Loop.check(ctx.id)
    [%{key: key}] = Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work"))
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert %{id: ^job, at: at} = step(key)
    assert DateTime.compare(at, utc("13:30")) == :eq
  end

  test "A27: her free time runs inside quiet hours as it does today", ctx do
    configure(%{{:sunna, :wake} => ctx.wake})
    :ok = Oneiroi.Gaia.store_key(ctx.h, "sk-or-test", ctx.andrew)
    Fake.script(fn _request -> {:ok, "A quiet hour of my own."} end, for: ctx.id)
    on_exit(fn -> Fake.clear(for: ctx.id) end)

    quiet!(ctx)
    :ok = Sunna.set_free_time(ctx.id, "12:00", ctx.andrew)
    :ok = Sunna.tick(ctx.id)
    assert %{free_time_last: {"2026-10-26", "ran"}} = Sunna.today(ctx.id)
  end

  # ---- the held step (sunna#175) ----

  test "A6, A13: a carry-on due inside quiet hours fires at their end, the same job in the same conversation",
       ctx do
    key = live_run(ctx)
    # Turn 2 at 10:58 carries on; turn 3 is due 11:05.
    at!("10:58")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    at!("11:05")
    %{id: job, args: %{"turn" => 3}} = step(key)
    assert {:snooze, 8700} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert %{id: ^job, state: "scheduled", at: at} = step(key)
    assert DateTime.compare(at, utc("13:30")) == :eq

    act = ctx.act
    assert %{running_act: ^act, running_key: ^key} = Sunna.work_line(ctx.id)

    assert %{
             held: %{
               words: "waiting: quiet hours, until 13:30",
               quiet_until: "13:30",
               free_time: false
             }
           } =
             Sunna.work_line(ctx.id)

    # A13: one job carries the session through the hold, and the check
    # leaves the run alone.
    for t <- ["12:00", "13:00", "13:29"] do
      at!(t)
      assert :running = Loop.check(ctx.id)
      assert %{id: ^job} = step(key)
    end

    at!("13:30")
    assert :ok = run!(%{id: job, args: step(key).args})
    assert_received {:woke, ^key, :work, note}
    assert note =~ "3"
    assert [%{id: ^job, state: "completed"}] = for_turn(key, 3)

    assert [
             %Events.QuietHoldOpened{act: ^act, at: opened, until: until},
             %Events.QuietHoldClosed{act: ^act, since: since, held_seconds: 8700}
           ] = holds(ctx)

    assert DateTime.compare(opened, utc("11:05")) == :eq
    assert DateTime.compare(until, utc("13:30")) == :eq
    assert DateTime.compare(since, utc("11:05")) == :eq
    assert %{held_since: nil, held_until: nil, held_seconds: 8700} = line(ctx)
    assert %{held: nil} = Sunna.work_line(ctx.id)
  end

  test "A7: a closing turn due inside quiet hours fires at their end", ctx do
    at!("10:50")
    quiet!(ctx)
    key = started(ctx)
    Process.put(:carry, false)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    %{id: wrap, args: %{"turn" => "wrap"}} = step(key)

    at!("11:05")
    assert {:snooze, 8700} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert %{id: ^wrap, at: at} = step(key)
    assert DateTime.compare(at, utc("13:30")) == :eq

    at!("13:30")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :planning, _}
    assert [%{id: ^wrap, state: "completed"}] = for_turn(key, "wrap")
    assert %{running_act: nil} = Sunna.work_line(ctx.id)
  end

  test "A8: a turn in flight when quiet hours begin finishes its rounds; its carry-on fires at their end",
       ctx do
    at!("10:50")
    quiet!(ctx)
    key = started(ctx)

    at!("10:59")
    Process.put(:runs_until, utc("11:10"))
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}

    # On finishing, at 11:10, its carry-on is due, and held.
    %{id: job, args: %{"turn" => 2}} = step(key)
    assert {:snooze, _} = run!(step(key))
    assert %{id: ^job, at: at} = step(key)
    assert DateTime.compare(at, utc("13:30")) == :eq
  end

  test "A9: a step due after quiet hours end fires when due", ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    # Her free time begins at 13:30; the step meets it at 13:35 and waits.
    at!("13:30")
    pass!(ctx)
    at!("13:35")
    assert {:snooze, 600} = run!(step(key))
    assert %{id: ^job, at: at} = step(key)
    assert DateTime.compare(at, utc("13:45")) == :eq

    at!("13:45")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
  end

  test "A10: midnight-crossing quiet hours hold a step to their end the next local day", ctx do
    at!("22:30")
    quiet!(ctx, "23:00", "07:00")
    key = started(ctx)
    assert :ok = run!(step(key))

    at!("23:10")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))
    assert %{id: ^job, at: at} = step(key)
    assert DateTime.compare(at, utc("07:00", "2026-10-27")) == :eq
  end

  test "A20: a free-time pass that outlasts quiet hours holds the step ten minutes at a time, and the line names it",
       ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    at!("13:20")
    pass!(ctx)

    at!("13:30")
    assert {:snooze, 600} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert %{id: ^job} = step(key)

    assert %{held: %{free_time: true, quiet_until: nil, words: "waiting: a free-time pass" <> _}} =
             Sunna.work_line(ctx.id)

    # The pass gone quiet, the first wake after it goes on.
    at!("13:40")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
  end

  test "A21: a free-time pass inside quiet hours lifts nothing; the line names both while it is live",
       ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, 8700} = run!(step(key))

    at!("11:50")
    pass!(ctx)

    assert %{
             held: %{
               words: "waiting: quiet hours, until 13:30; and her free time",
               free_time: true
             }
           } =
             Sunna.work_line(ctx.id)

    at!("12:10")

    assert %{held: %{words: "waiting: quiet hours, until 13:30", free_time: false}} =
             Sunna.work_line(ctx.id)

    assert %{id: ^job, at: at} = step(key)
    assert DateTime.compare(at, utc("13:30")) == :eq
    at!("13:30")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
  end

  test "A23: the line's money spent during a hold sends the held turn to its close at their end",
       ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    :ok = Nisaba.set_budget(ctx.id, :work, 0, :day, ctx.andrew)

    at!("13:30")
    run!(%{id: job, args: step(key).args})
    refute_received {:woke, _, :work, _}
    assert [%{state: "completed"}] = for_turn(key, 2)
    assert %{args: %{"turn" => "wrap"}} = step(key)
  end

  test "A24: a run stopped during a hold ends at the stop; the held job then does nothing", ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    at!("12:00")
    act = ctx.act

    assert {:ok,
            [%Events.QuietHoldClosed{held_seconds: 3300}, %Events.ActivityRunEnded{stopped: true}]} =
             WorkRouter.dispatch_sited(%Commands.EndActivityRun{
               actor: Actor.new(:job, "sunna_work"),
               at: Clock.now(),
               id: ctx.id,
               act: act,
               stopped: true,
               stopped_by: :witness
             })

    assert %{running_act: nil, held: nil} = Sunna.work_line(ctx.id)

    at!("13:30")
    assert :ok = run!(%{id: job, args: step(key).args})
    refute_received {:woke, _, _, _}
    assert %{held_since: nil} = line(ctx)
  end

  # ---- the stale and dead bounds (sunna#176) ----

  test "A11, A10: a run held through a night of quiet hours is not stalled; only its unheld time counts",
       ctx do
    at!("22:30")
    quiet!(ctx, "23:00", "07:00")
    key = started(ctx)
    assert :ok = run!(step(key))

    at!("23:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    for t <- ["02:00", "04:00", "06:59"] do
      at!(t, "2026-10-27")
      assert :running = Loop.check(ctx.id)
    end

    at!("07:00", "2026-10-27")
    assert :ok = run!(%{id: job, args: step(key).args})
    assert %{held_seconds: 28_500, held_since: nil} = line(ctx)

    # 35 minutes unheld so far; the bound is 180.
    at!("09:25", "2026-10-27")
    assert :running = Loop.check(ctx.id)
    at!("09:26", "2026-10-27")
    assert :stalled = Loop.check(ctx.id)
  end

  test "A12: a held job lost is the run's death, ended by the check; its activity runs again after quiet hours, told of the cut",
       ctx do
    at!("22:30")
    quiet!(ctx, "23:00", "07:00")
    key = started(ctx)
    assert :ok = run!(step(key))
    # Its first turn's wake, taken now: the next run wakes the same task
    # session (sunna#188).
    assert_received {:woke, ^key, :work, _first}
    at!("23:05")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))

    at!("02:00", "2026-10-27")
    delete_job(job)
    assert :stalled = Loop.check(ctx.id)
    assert [%Events.QuietHoldOpened{}, %Events.QuietHoldClosed{}] = holds(ctx)
    assert :quiet = Loop.check(ctx.id)

    at!("07:00", "2026-10-27")
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)

    # A new run in her task session (sunna#188).
    new_key = key
    assert :ok = run!(step(new_key))
    assert_received {:woke, ^new_key, :work, note}
    assert note =~ "Your last run of this activity was cut off."
  end

  # sunna#176's A30, rewritten for sunna#186 on purpose (its A5): the
  # execution that finds care holding where quiet hours ended no longer
  # closes the hold, and care-alone time after it no longer ages toward
  # the bound. The hold goes on, care-only, from its quiet start, and
  # closes at the first execution that finds neither.
  test "A30 (sunna#186's A5): a hold moved later stays open, care-only, at the execution that finds care holding, and closes at the one that finds neither",
       ctx do
    key = live_run(ctx)
    at!("11:05")
    %{id: job} = step(key)
    assert {:snooze, 8700} = run!(step(key))

    at!("12:00")
    quiet!(ctx, "11:00", "15:00")
    assert %{id: ^job, at: moved} = step(key)
    assert DateTime.compare(moved, utc("12:00")) == :eq
    assert {:snooze, 10_800} = run!(step(key))
    assert %{held_seconds: 0} = row = line(ctx)
    assert DateTime.compare(row.held_since, utc("11:05")) == :eq
    assert DateTime.compare(row.held_until, utc("15:00")) == :eq

    at!("14:58")
    pass!(ctx)
    at!("15:00")
    assert {:snooze, 600} = run!(step(key))
    assert %{held_seconds: 0, held_until: nil} = row = line(ctx)
    assert DateTime.compare(row.held_since, utc("11:05")) == :eq
    assert %{id: ^job} = step(key)

    # The pass is live until 15:13; the 15:10 execution records nothing.
    at!("15:10")
    assert {:snooze, 600} = run!(step(key))

    at!("15:20")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert %{held_seconds: 15_300, held_since: nil} = line(ctx)

    assert [
             _opened,
             %Events.QuietHoldMoved{until: until, holds: ["quiet"]},
             %Events.QuietHoldMoved{until: nil, holds: ["care"]},
             %Events.QuietHoldClosed{held_seconds: 15_300}
           ] =
             holds(ctx)

    assert DateTime.compare(until, utc("15:00")) == :eq

    # Only 10:50 to 11:05 and 15:20 on are unheld: 15 minutes at 15:20.
    # With a bound of 30, the run is stalled once 15:35 has passed.
    configure(%{{:sunna, :work_run_stale_minutes} => 30})
    at!("15:35")
    assert :running = Loop.check(ctx.id)
    at!("15:36")
    assert :stalled = Loop.check(ctx.id)
  end

  test "the new events fold the same on a replay of her work stream", ctx do
    key = live_run(ctx)
    at!("11:05")
    assert {:snooze, _} = run!(step(key))
    at!("12:00")
    quiet!(ctx, "11:00", "15:00")
    assert {:snooze, _} = run!(step(key))
    at!("15:00")
    assert :ok = run!(step(key))

    folded = line(ctx)
    assert folded.held_seconds == 14_100

    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000)

    # The line's row and its runs' (sunna#169), as a replay starts.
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

    replayed = line(ctx)
    fields = [:running_act, :running_key, :held_since, :held_until, :held_seconds, :runs_on_day]
    assert Map.take(replayed, fields) == Map.take(folded, fields)

    # And midway, the hold open: replayed to its opening, the row says so.
    opened = Enum.find_index(recorded, &match?(%{data: %Events.QuietHoldOpened{}}, &1))

    # The line's row and its runs' (sunna#169), as a replay starts.
    Scope.platform(fn ->
      Repo.delete_all(from(q in WorkLine, where: q.resident_id == ^ctx.id))
      Repo.delete_all(from(r in WorkRun, where: r.resident_id == ^ctx.id))
    end)

    name = name <> "_open"

    recorded
    |> Enum.take(opened + 1)
    |> Enum.with_index(1)
    |> Enum.each(fn {r, i} ->
      :ok =
        Projector.handle(r.data, %{
          handler_name: name,
          event_number: i,
          stream_id: "work-" <> ctx.id
        })
    end)

    assert %{held_seconds: 0, held_since: since} = line(ctx)
    assert DateTime.compare(since, utc("11:05")) == :eq
  end

  # ---- changes during a hold (sunna#177) ----

  defp held_run(ctx) do
    key = live_run(ctx)
    at!("11:05")
    %{id: job, args: %{"turn" => turn}} = step(key)
    assert {:snooze, 8700} = run!(step(key))
    at!("12:00")
    {key, job, turn}
  end

  test "A14: the witness turns the setting on during a hold: the same job runs now, once", ctx do
    {key, job, turn} = held_run(ctx)
    set!(ctx, "on")

    assert [%{id: ^job, state: "scheduled", at: at}] = for_turn(key, turn)
    assert DateTime.compare(at, utc("12:00")) == :eq
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert [%{id: ^job, state: "completed"}] = for_turn(key, turn)
    assert [%Events.QuietHoldOpened{}, %Events.QuietHoldClosed{held_seconds: 3300}] = holds(ctx)
  end

  test "A15: on, held and on again within a minute: the held step executes once", ctx do
    {key, job, turn} = held_run(ctx)
    set!(ctx, "on")
    Clock.Fake.advance(20)
    set!(ctx, "held")
    Clock.Fake.advance(20)
    set!(ctx, "on")

    assert [%{id: ^job}] = for_turn(key, turn)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    refute_received {:woke, _, _, _}
    assert [%{id: ^job, state: "completed"}] = for_turn(key, turn)
  end

  test "A15: held in force when the moved job executes, it waits again and never runs twice",
       ctx do
    {key, job, turn} = held_run(ctx)
    set!(ctx, "on")
    Clock.Fake.advance(20)
    set!(ctx, "held")

    assert {:snooze, _} = run!(step(key))
    refute_received {:woke, _, _, _}
    assert [%{id: ^job, state: "scheduled", at: at}] = for_turn(key, turn)
    assert DateTime.compare(at, utc("13:30")) == :eq
    assert [%Events.QuietHoldOpened{}] = holds(ctx)
  end

  test "A16: quiet hours cleared during a hold: the held step goes now", ctx do
    {key, job, turn} = held_run(ctx)
    :ok = Sunna.set_quiet_hours(ctx.id, nil, nil, ctx.andrew)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert [%{id: ^job, state: "completed"}] = for_turn(key, turn)
  end

  # Under sunna#186 the hold no longer closes here: care still holds the
  # step, so the one hold goes on, care-only, from its quiet start.
  test "A16: quiet hours cleared during a hold while her free time is live: the step waits for care, its hold care-only",
       ctx do
    {key, job, _turn} = held_run(ctx)
    pass!(ctx)
    :ok = Sunna.set_quiet_hours(ctx.id, nil, nil, ctx.andrew)
    assert {:snooze, 600} = run!(step(key))
    assert %{id: ^job} = step(key)
    assert [_opened, %Events.QuietHoldMoved{holds: ["care"], until: nil}] = holds(ctx)
    assert DateTime.compare(line(ctx).held_since, utc("11:05")) == :eq
  end

  test "A17: quiet hours edited to end earlier: the held step fires at the new end", ctx do
    {key, job, turn} = held_run(ctx)
    quiet!(ctx, "11:00", "12:30")
    assert {:snooze, 1800} = run!(step(key))
    assert [%{id: ^job, at: at}] = for_turn(key, turn)
    assert DateTime.compare(at, utc("12:30")) == :eq

    at!("12:30")
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
  end

  test "A18: quiet hours edited to end later: the held step fires at the new end, the hold's start kept",
       ctx do
    {key, job, turn} = held_run(ctx)
    quiet!(ctx, "11:00", "15:00")
    assert {:snooze, 10_800} = run!(step(key))
    assert [%{id: ^job, at: at}] = for_turn(key, turn)
    assert DateTime.compare(at, utc("15:00")) == :eq
    assert DateTime.compare(line(ctx).held_since, utc("11:05")) == :eq
  end

  test "A19: quiet hours moved so now is outside them: the step goes now, and the next boundary inside holds again",
       ctx do
    {key, job, turn} = held_run(ctx)
    quiet!(ctx, "14:00", "16:00")

    # The turn runs now, until 14:00.
    Process.put(:runs_until, utc("14:00"))
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _}
    assert [%{id: ^job, state: "completed"}] = for_turn(key, turn)

    %{id: next} = step(key)
    assert {:snooze, 7200} = run!(step(key))
    assert %{id: ^next, at: at} = step(key)
    assert DateTime.compare(at, utc("16:00")) == :eq

    assert [
             _opened,
             %Events.QuietHoldClosed{held_seconds: 3300},
             %Events.QuietHoldOpened{at: again}
           ] =
             holds(ctx)

    assert DateTime.compare(again, utc("14:00")) == :eq
  end

  test "a change while nothing is held moves no job and asks the check", ctx do
    key = live_run(ctx)
    %{id: job, at: before} = step(key)
    set!(ctx, "on")
    assert %{id: ^job, at: ^before} = step(key)
  end

  # ---- counts (sunna#175) ----

  test "A28, A29: a run held across midnight counts on its first day, spends nothing while held, and takes none of the new day's runs",
       ctx do
    configure(%{{:sunna, :work_runs_a_day} => 3})
    at!("20:00", "2026-12-05")
    quiet!(ctx, "00:30", "07:00")

    # Two runs on Dec 5, each a turn and its close.
    Process.put(:carry, false)

    for t <- ["20:00", "21:00"] do
      at!(t, "2026-12-05")
      key = started(ctx)
      assert :ok = run!(step(key))
      assert :ok = run!(step(key))
    end

    # The third at 23:50, carried on into the night.
    Process.put(:carry, true)
    at!("23:50", "2026-12-05")
    key = started(ctx)
    assert :ok = run!(step(key))
    assert %{runs_today: 3} = Sunna.work_line(ctx.id)
    flush()

    spent = fn ->
      Enum.find(Nisaba.budgets(ctx.id, :witness), &(&1.purpose == :work)).spent_nanos
    end

    before = spent.()

    at!("00:31", "2026-12-06")
    %{id: job} = step(key)
    assert {:snooze, _} = run!(step(key))
    assert %{runs_today: 0} = Sunna.work_line(ctx.id)
    assert %{run_day: "2026-12-05", runs_on_day: 3} = line(ctx)

    at!("06:59", "2026-12-06")
    assert :running = Loop.check(ctx.id)
    refute_received {:woke, _, _, _}
    assert spent.() == before

    at!("07:00", "2026-12-06")
    Process.put(:carry, false)
    assert :ok = run!(%{id: job, args: step(key).args})
    assert_received {:woke, ^key, :work, _}
    assert :ok = run!(step(key))
    assert %{running_act: nil, runs_today: 0} = Sunna.work_line(ctx.id)

    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    assert %{runs_today: 1} = Sunna.work_line(ctx.id)
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  # ---- the reads ----

  test "her work_list and the line read carry the setting and a held run's holds in the same words",
       ctx do
    turn = %{resident_id: ctx.id, session_key: "k", turn_ref: "t", resident: ctx.me}
    assert Tools.run("work_list", "{}", turn) =~ "Work in quiet hours: held (set by your witness)"

    key = live_run(ctx)
    at!("11:05")
    assert {:snooze, _} = run!(step(key))

    text = Tools.run("work_list", "{}", turn)
    assert text =~ "Your line is running activity #{ctx.act} of task ##{ctx.n}."
    assert text =~ "Its next step is held: waiting: quiet hours, until 13:30."

    set!(ctx, "on")
    assert Tools.run("work_list", "{}", turn) =~ "Work in quiet hours: on (set by your witness)"
  end
end
