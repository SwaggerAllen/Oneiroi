defmodule Oneiroi.Sunna.WorkGapTest do
  @moduledoc """
  The work line's continuing note says why the turn runs and the time it
  waited before it (sunna#210), on the suite's clock in her zone, no
  quiet hours unless a test sets them. Each test is named by its
  acceptance example in sunna#210 (1 to 16 the frozen proposal's, 17 the
  transfer review's cap turn); example 9 is the prompt-hash test in
  `WaitingAnswersTest`.

  A run's steps are its real jobs, run here as Oban runs them, as in
  `WorkQuietTest`. A stop on another of her runs is a real stop on a run
  claimed beside it, and can land while a turn is in flight: the wake
  port runs what the test hands it (`:during`) before the turn's result.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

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
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Store.FreeTimeRun
  alias Oneiroi.Sunna.Work.Gap
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  defmodule Port do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    alias Oneiroi.Brain.Error

    # The wake port as a run meets it: each wake told to the test; what
    # the test hands it as `:during` runs while the turn is in flight;
    # `:runs_until` moves the clock to the turn's result; `:outlast` has
    # the wake give up waiting (brain#97); else a work turn spends its
    # rounds unless `:carry` is off.
    def wake(resident_id, key, note, purpose) do
      send(self(), {:woke, key, purpose, note})

      Scope.resident(resident_id, fn ->
        Repo.update_all(
          from(s in Session, where: s.key == ^key),
          set: [last_turn_at: Clock.now()]
        )
      end)

      case Process.delete(:during) do
        during when is_function(during, 0) -> during.()
        nil -> :ok
      end

      case Process.delete(:runs_until) do
        %DateTime{} = until -> Clock.Fake.put(until)
        nil -> :ok
      end

      cond do
        Process.delete(:outlast) ->
          {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}

        purpose == :work and Process.get(:carry, true) ->
          {:ok, %{rounds_spent: true}}

        true ->
          {:ok, %{}}
      end
    end
  end

  @rounds "Your last turn stopped because its tool rounds ran out, not because you were done; carry on from where you were."
  @outlasted "Your last turn ran longer than the platform waited for it, and has since ended; it may have finished or stopped mid-work. Read where it got to before doing anything, and if the work is done, record it."
  @check "Things may have moved while it waited: check the live record before acting on what you knew."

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
      {:sunna, :work_run_stale_minutes} => 100_000,
      {:sunna, :work_runs_a_day} => 1000,
      {:sunna, :work_parallel_runs} => 2
    })

    :ok = Sunna.set_quiet_hours(resident.id, nil, nil, andrew)
    {:ok, _} = Sunna.work_set_parallel(resident.id, 2, "a stop beside it", andrew)

    %{id: resident.id, h: h, n: n, act: "#{n}.1", me: me, andrew: andrew}
  end

  # ---- the clock, the run and its jobs ----

  defp at!(hhmm, day \\ "2026-10-26"), do: Clock.Fake.put(utc(hhmm, day))
  defp utc(hhmm, day \\ "2026-10-26"), do: DateTime.from_iso8601("#{day}T#{hhmm}:00Z") |> elem(1)

  defp work_keys(ctx),
    do: for(%{kind: "work", key: key} <- Kumbukumbu.sessions({:resident, ctx.id}), do: key)

  # A run claimed now, its first turn's job waiting.
  defp claim(ctx) do
    act = ctx.act
    before = work_keys(ctx)
    assert {:started, ^act} = Loop.check(ctx.id)
    [key] = work_keys(ctx) -- before
    key
  end

  # A run claimed now, its first turn run (its note `queue_work`), the
  # step due next turn 2.
  defp claimed(ctx) do
    key = claim(ctx)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _first}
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

  # The step due next run now, and the note it woke her with.
  defp note!(key, purpose \\ :work) do
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, ^purpose, note}
    note
  end

  defp events(ctx) do
    case Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  # The run's turn and pause events in order, by name and turn.
  defp order(ctx, key) do
    id = run_id(ctx, key)

    for e <- events(ctx), Map.get(e, :run_id) == id, name = name(e), name != nil do
      case e do
        %{turn: turn} -> "#{name} #{turn}"
        _ -> name
      end
    end
  end

  defp name(%Events.ActivityRunTurned{}), do: "Turned"
  defp name(%Events.ActivityRunTurnEnded{}), do: "TurnEnded"
  defp name(%Events.ActivityRunPaused{}), do: "Paused"
  defp name(%Events.ActivityRunHeld{}), do: "Held"
  defp name(%Events.ActivityRunResumed{}), do: "Resumed"
  defp name(_other), do: nil

  defp ended(ctx, key) do
    id = run_id(ctx, key)
    for %Events.ActivityRunTurnEnded{run_id: ^id} = e <- events(ctx), do: {e.turn, e.cause}
  end

  # The run's id by its conversation's key: a house task's runs share her
  # task session (sunna#188), so the latest run claimed in it.
  defp run_id(ctx, key) do
    ids = for %Events.ActivityRunStarted{session_key: ^key} = e <- events(ctx), do: e.run_id
    List.last(ids)
  end

  # A stop on another run of hers, claimed beside this one: it pauses
  # every other running run (sunna#165). `by` is never told.
  defp stop_beside!(ctx, by \\ :witness) do
    other = "other-#{System.unique_integer([:positive])}"

    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.StartActivityRun{
        actor: Actor.new(:job, "sunna_work"),
        at: Clock.now(),
        id: ctx.id,
        run_id: other,
        household: ctx.h,
        task: ctx.n + 1000,
        act: "#{ctx.n + 1000}.1",
        session_key: other,
        day: Date.to_iso8601(DateTime.to_date(Clock.now())),
        ceiling: 2
      })

    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.EndActivityRun{
        actor: Actor.new(:job, "sunna_work"),
        at: Clock.now(),
        id: ctx.id,
        run_id: other,
        act: "#{ctx.n + 1000}.1",
        stopped: true,
        stopped_by: by
      })

    :ok
  end

  defp resume!(ctx), do: :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)

  # A free-time pass begun now, a turn open in it: it holds her line until
  # `close_pass!/2` (sunna#96).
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

  defp close_pass!(ctx, key),
    do:
      Scope.resident(ctx.id, fn ->
        Repo.update_all(
          from(r in FreeTimeRun, where: r.session_key == ^key),
          set: [planning_nanos: 1]
        )
      end)

  # ---- the cause ----

  test "example 1: turn 2 follows turn 1 at once: the rounds-spent cause and no gap", ctx do
    at!("10:00")
    key = claimed(ctx)
    note = note!(key)

    assert note =~ "turn 2 of at most"
    assert note =~ @rounds <> " When it is done or can go no further"
    refute note =~ "You stopped because the turn's tool rounds ran out"
    refute note =~ @check
    refute note =~ "paused at"
    refute note =~ "held from"
    assert [{1, "rounds_spent"}, {2, "rounds_spent"}] = ended(ctx, key)
    assert ["Turned 1", "TurnEnded 1", "Turned 2", "TurnEnded 2"] = order(ctx, key)
  end

  test "example 2: an outlasted turn is its own cause, carried on as before, and never told it was not done",
       ctx do
    at!("10:00")
    key = claim(ctx)
    Process.put(:outlast, true)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _first}

    # Scheduled as spent rounds are: the next step is turn 2.
    assert %{args: %{"turn" => 2}} = step(key)
    assert [{1, "outlasted"}] = ended(ctx, key)

    at!("10:40")
    note = note!(key)
    assert note =~ @outlasted <> " When it is done"
    refute note =~ "not because you were done"
    refute note =~ @check
  end

  test "example 17: the cap turn records its own result, never other, and the wrap has no cause",
       ctx do
    configure(%{{:sunna, :work_turns} => 2})
    at!("10:00")
    key = claimed(ctx)
    _ = note!(key)
    assert [{1, "rounds_spent"}, {2, "rounds_spent"}] = ended(ctx, key)
    assert %{args: %{"turn" => "wrap"}} = step(key)

    wrap = note!(key, :planning)
    refute wrap =~ "Your last turn"
    refute wrap =~ @check
  end

  test "example 17: an outlasted cap turn records outlasted and goes to the wrap", ctx do
    configure(%{{:sunna, :work_turns} => 1})
    at!("10:00")
    key = claim(ctx)
    Process.put(:outlast, true)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _first}
    assert [{1, "outlasted"}] = ended(ctx, key)
    assert %{args: %{"turn" => "wrap"}} = step(key)
  end

  # ---- holds ----

  test "example 3: a step held by quiet hours from 07:00 to 15:00 UTC is told with both instants and the check line",
       ctx do
    day = "2026-12-10"
    at!("06:50", day)
    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "15:00", ctx.andrew)
    key = claimed(ctx)
    at!("06:52", day)
    _ = note!(key)
    at!("06:55", day)
    _ = note!(key)

    # Turn 4 comes due inside quiet hours.
    at!("07:00", day)
    assert %{args: %{"turn" => 4}} = step(key)
    assert {:snooze, _} = run!(step(key))
    refute_received {:woke, _, _, _}

    at!("15:00", day)
    note = note!(key)

    assert note =~
             @rounds <>
               " This turn was held from 2026-12-10 07:00 UTC to 2026-12-10 15:00 UTC by quiet hours. " <>
               @check <> " When it is done"
  end

  test "example 4: a hold opened under quiet hours that became care-only is told as quiet hours, then your free time",
       ctx do
    at!("06:50")
    :ok = Sunna.set_quiet_hours(ctx.id, "07:00", "08:00", ctx.andrew)
    key = claimed(ctx)

    at!("07:00")
    assert {:snooze, _} = run!(step(key))
    at!("07:30")
    pass = pass!(ctx)
    at!("08:00")
    assert {:snooze, 600} = run!(step(key))
    at!("08:05")
    close_pass!(ctx, pass)

    at!("08:10")
    note = note!(key)

    assert note =~
             "This turn was held from 2026-10-26 07:00 UTC to 2026-10-26 08:10 UTC by quiet hours, then your free time. " <>
               @check
  end

  test "example 7: a wrap held by quiet hours is told the hold and the check line, with no cause",
       ctx do
    at!("10:50")
    :ok = Sunna.set_quiet_hours(ctx.id, "11:00", "13:30", ctx.andrew)
    key = claim(ctx)
    Process.put(:carry, false)
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, :work, _first}
    assert [{1, "other"}] = ended(ctx, key)

    at!("11:05")
    assert %{args: %{"turn" => "wrap"}} = step(key)
    assert {:snooze, _} = run!(step(key))

    at!("13:30")
    wrap = note!(key, :planning)

    assert wrap =~
             "has ended. This turn was held from 2026-10-26 11:05 UTC to 2026-10-26 13:30 UTC by quiet hours. " <>
               @check <> " Record where it stands now"

    refute wrap =~ "Your last turn"
  end

  test "example 8: a first note held by care before it began is queue_work unchanged", ctx do
    at!("10:00")
    key = claim(ctx)
    at!("10:01")
    pass = pass!(ctx)
    assert {:snooze, 600} = run!(step(key))
    at!("10:05")
    close_pass!(ctx, pass)

    at!("10:11")
    first = note!(key)
    refute first =~ "held from"
    refute first =~ @check
    refute first =~ "Your last turn"
    refute first =~ "goes on: turn"
  end

  # ---- pauses ----

  test "example 5: a pause in flight then held is told with both instants, and no actor is named",
       ctx do
    at!("10:00")
    key = claimed(ctx)

    Process.put(:during, fn ->
      at!("10:05")
      stop_beside!(ctx, :witness)
    end)

    Process.put(:runs_until, utc("10:12"))
    _ = note!(key)
    assert "Held 3" in order(ctx, key)

    at!("12:05")
    resume!(ctx)
    note = note!(key)

    assert note =~
             "This run was paused at 2026-10-26 10:05 UTC by a stop on another of your runs, and taken up at 2026-10-26 12:05 UTC. " <>
               @check

    for word <- ["Andrew", "witness", "safe word", "Stop button"], do: refute(note =~ word)
  end

  test "example 13: paused before the turn ended: Turned 2, Paused, TurnEnded 2, Held 3, Resumed; told with both instants",
       ctx do
    at!("09:50")
    key = claimed(ctx)

    at!("10:00")

    Process.put(:during, fn ->
      at!("10:05")
      stop_beside!(ctx, :resident)
    end)

    Process.put(:runs_until, utc("10:12"))
    _ = note!(key)

    at!("12:00")
    resume!(ctx)

    assert ["Turned 1", "TurnEnded 1", "Turned 2", "Paused", "TurnEnded 2", "Held 3", "Resumed"] =
             order(ctx, key)

    note = note!(key)

    assert note =~
             @rounds <>
               " This run was paused at 2026-10-26 10:05 UTC by a stop on another of your runs, and taken up at 2026-10-26 12:00 UTC. " <>
               @check

    # Example 15: no older gap. Turn 3 spends its rounds and turn 4
    # follows at once; its window opens at Turned 3, after that pause.
    at!("12:10")
    next = note!(key)
    assert next =~ "turn 4 of at most"
    refute next =~ "paused at"
    refute next =~ @check
  end

  test "example 14: resumed before the turn's result: no Held, turn 3 at once, and no pause told",
       ctx do
    at!("09:50")
    key = claimed(ctx)

    at!("10:00")

    Process.put(:during, fn ->
      at!("10:05")
      stop_beside!(ctx)
      at!("10:08")
      resume!(ctx)
    end)

    Process.put(:runs_until, utc("10:12"))
    _ = note!(key)

    assert ["Turned 1", "TurnEnded 1", "Turned 2", "Paused", "Resumed", "TurnEnded 2"] =
             order(ctx, key)

    assert %{args: %{"turn" => 3}} = step(key)
    note = note!(key)
    assert note =~ @rounds <> " When it is done"
    refute note =~ "paused at"
    refute note =~ @check
  end

  test "example 6: paused, then held by care after the resume: two gap sentences, paused first",
       ctx do
    at!("09:50")
    key = claimed(ctx)

    at!("10:00")

    Process.put(:during, fn ->
      at!("10:05")
      stop_beside!(ctx)
    end)

    Process.put(:runs_until, utc("10:12"))
    _ = note!(key)

    at!("11:30")
    pass = pass!(ctx)
    at!("12:00")
    resume!(ctx)
    assert {:snooze, 600} = run!(step(key))
    at!("12:20")
    close_pass!(ctx, pass)

    at!("12:30")
    note = note!(key)

    assert note =~
             @rounds <>
               " This run was paused at 2026-10-26 10:05 UTC by a stop on another of your runs, and taken up at 2026-10-26 12:00 UTC." <>
               " This turn was held from 2026-10-26 12:00 UTC to 2026-10-26 12:30 UTC by your free time. " <>
               @check
  end

  test "example 10: a run paused before its turn 1 began: its first note is queue_work unchanged",
       ctx do
    at!("10:00")
    key = claim(ctx)
    at!("10:01")
    stop_beside!(ctx)

    # Its first step, run while paused, holds turn 1 for the resume.
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)
    refute_received {:woke, _, _, _}

    at!("10:30")
    resume!(ctx)
    first = note!(key)
    refute first =~ "paused at"
    refute first =~ "Your last turn"
    refute first =~ @check
    assert ended(ctx, key) == [{1, "rounds_spent"}]
  end

  test "example 16: the wrap is anchored on the last TurnEnded and framed from that turn",
       ctx do
    at!("09:00")
    key = claimed(ctx)

    for t <- ["09:10", "09:20", "09:30"] do
      at!(t)
      _ = note!(key)
    end

    # Turn 5 begins, a stop pauses the run in flight, and turn 5 ends on
    # other: its next step is the wrap, held.
    at!("10:00")
    assert %{args: %{"turn" => 5}} = step(key)
    Process.put(:carry, false)

    Process.put(:during, fn ->
      at!("10:05")
      stop_beside!(ctx)
    end)

    Process.put(:runs_until, utc("10:12"))
    _ = note!(key)
    assert {5, "other"} = List.last(ended(ctx, key))
    assert "Held wrap" in order(ctx, key)

    at!("11:00")
    resume!(ctx)
    wrap = note!(key, :planning)

    assert wrap =~
             "has ended. This run was paused at 2026-10-26 10:05 UTC by a stop on another of your runs, and taken up at 2026-10-26 11:00 UTC. " <>
               @check <> " Record where it stands now"

    refute wrap =~ "Your last turn"
  end

  # ---- the fold alone (sunna#210's fact contract) ----

  defp ev(mod, hhmm, fields), do: struct(mod, [actor: nil, at: utc(hhmm), id: "r"] ++ fields)

  test "example 11: a hold's start is QuietHoldOpened.at, never the resume's rebase; sentences by first instant" do
    events = [
      ev(Events.ActivityRunTurned, "05:00", run_id: "k", turn: 2),
      ev(Events.ActivityRunTurnEnded, "05:30", run_id: "k", turn: 2, cause: "rounds_spent"),
      ev(Events.QuietHoldOpened, "06:00", act: "1.1", holds: ["quiet"], until: nil),
      ev(Events.ActivityRunPaused, "07:00", run_id: "k"),
      ev(Events.ActivityRunResumed, "09:00", run_id: "k"),
      ev(Events.QuietHoldClosed, "15:00", act: "1.1", since: utc("09:00"), held_seconds: 21_600)
    ]

    facts = Gap.continuing_facts(events, "k", "1.1", 3)
    assert facts.cause == "rounds_spent"

    assert Gap.gap_words(facts.gaps) ==
             " This turn was held from 2026-10-26 06:00 UTC to 2026-10-26 15:00 UTC by quiet hours." <>
               " This run was paused at 2026-10-26 07:00 UTC by a stop on another of your runs, and taken up at 2026-10-26 09:00 UTC. " <>
               @check
  end

  test "example 12: a turn that ended before the event existed: the rounds-spent cause and no gap, even with a hold" do
    events = [
      ev(Events.ActivityRunTurned, "05:00", run_id: "k", turn: 2),
      ev(Events.QuietHoldOpened, "06:00", act: "1.1", holds: ["quiet"], until: nil),
      ev(Events.QuietHoldClosed, "07:00", act: "1.1", since: utc("06:00"), held_seconds: 3600)
    ]

    assert %{cause: "rounds_spent", gaps: []} = Gap.continuing_facts(events, "k", "1.1", 3)
    assert %{gaps: []} = Gap.wrap_facts(events, "k", "1.1")
  end

  test "complete pairs only: a pause with no resume, or a hold with no close, is told nothing" do
    events = [
      ev(Events.ActivityRunTurned, "05:00", run_id: "k", turn: 2),
      ev(Events.ActivityRunTurnEnded, "05:30", run_id: "k", turn: 2, cause: "outlasted"),
      ev(Events.ActivityRunPaused, "06:00", run_id: "k"),
      ev(Events.QuietHoldOpened, "06:30", act: "1.1", holds: ["care"], until: nil)
    ]

    assert %{cause: "outlasted", gaps: []} = Gap.continuing_facts(events, "k", "1.1", 3)
    assert Gap.gap_words([]) == ""
  end

  test "the cause anchor is turn n−1's alone; another run's or another activity's events tell nothing" do
    events = [
      ev(Events.ActivityRunTurned, "05:00", run_id: "k", turn: 2),
      ev(Events.ActivityRunTurnEnded, "05:10", run_id: "other", turn: 2, cause: "outlasted"),
      ev(Events.ActivityRunTurnEnded, "05:30", run_id: "k", turn: 2, cause: "rounds_spent"),
      ev(Events.ActivityRunPaused, "06:00", run_id: "other"),
      ev(Events.ActivityRunResumed, "07:00", run_id: "other"),
      ev(Events.QuietHoldOpened, "08:00", act: "9.9", holds: ["quiet"], until: nil),
      ev(Events.QuietHoldClosed, "09:00", act: "9.9", since: utc("08:00"), held_seconds: 3600)
    ]

    assert %{cause: "rounds_spent", gaps: []} = Gap.continuing_facts(events, "k", "1.1", 3)
  end

  test "kinds: both at once, and a change of sets told in order, an unchanged move once" do
    events = [
      ev(Events.ActivityRunTurned, "05:00", run_id: "k", turn: "1"),
      ev(Events.ActivityRunTurnEnded, "05:30", run_id: "k", turn: "1", cause: "rounds_spent"),
      ev(Events.QuietHoldOpened, "06:00", act: "1.1", holds: ["quiet", "care"], until: nil),
      ev(Events.QuietHoldMoved, "06:30", act: "1.1", holds: ["quiet", "care"], until: nil),
      ev(Events.QuietHoldMoved, "07:00", act: "1.1", holds: ["care"], until: nil),
      ev(Events.QuietHoldClosed, "07:30", act: "1.1", since: utc("06:00"), held_seconds: 5400)
    ]

    facts = Gap.continuing_facts(events, "k", "1.1", 2)

    assert Gap.gap_words(facts.gaps) =~
             "by quiet hours and your free time, then your free time."
  end
end
