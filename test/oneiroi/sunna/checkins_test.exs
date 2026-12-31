defmodule Oneiroi.Sunna.CheckinsTest do
  @moduledoc "The 36 examples of sunna/checkins#3 (A79), run against the schedule that names a template, and the check-in rules beside them."
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.Firings
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Worker

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat.Sheet.TurnWorker
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker

  setup do
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    Fake.reply("Good morning.", for: r.id)
    {:ok, _} = Sunna.set_checkin(r.id, "morning", "Morning", "07:00", a)
    {:ok, id: r.id, h: w.id, a: a}
  end

  defp tick(c, seconds \\ 3600) do
    Clock.Fake.advance(seconds)
    :ok = Sunna.tick(c.id)
  end

  defp tasks(c), do: Sunna.queue_tasks(c.h, project: "check-ins")

  defp run(c),
    do: Steps.work(c.id).checkin_runs |> Map.values() |> Enum.max_by(& &1.number)

  defp perform(c), do: Steps.perform(%{"checkin_step" => c.id, "run_id" => run(c).run_id})

  test "A79: checkins#3 example 1: morning opens and completes once, off the backlog", c do
    tick(c)
    assert [t] = tasks(c)
    assert t.checkin["time"] == "07:00"
    assert t.owner == "witness:" <> c.h
    assert is_nil(t.rank)
    assert Sunna.queue_backlog(c.h).entries == []
    assert :ok = perform(c)
    assert [%{status: "complete"}] = tasks(c)
    tick(c, 60)
    assert [_] = tasks(c)
    assert run(c).state == "completed"
  end

  defp set(c, time, key \\ "morning"), do: Sunna.set_checkin(c.id, key, "New", time, c.a)
  defp delete(c), do: Sunna.delete_checkin(c.id, "morning", c.a)
  defp occurrences(c), do: Sunna.checkin_occurrences(:resident, c.id)
  defp start(r, turn \\ "turn"), do: Sunna.checkin_start(r.id, r.run_id, turn)
  defp finish(r, result \\ {:ok, %{}}), do: Sunna.checkin_end(r.id, r.run_id, "turn", result)
  defp retry(c, r), do: Sunna.queue_reopen(c.h, r.task, r.act, "Try again", c.a)

  defp fail(c) do
    r = run(c)
    :ok = start(r)
    :ok = finish(r, {:error, :provider})
    r
  end

  test "A79: checkins#3 example 2: competing ticks claim one task and one wake", c do
    Clock.Fake.advance(3600)

    for t <-
          Enum.map(1..2, fn _ ->
            Task.async(fn ->
              Clock.Fake.put(~U[2026-12-10 07:00:00.000000Z])
              Sunna.tick(c.id)
            end)
          end),
        do: Task.await(t, 15_000)

    assert [_] = tasks(c)
    assert [_] = all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: c.id})
    assert [_] = occurrences(c)
  end

  test "A79: checkins#3 example 3: quiet hours hold the claim beyond its late window", c do
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    tick(c)
    tick(c, 960)
    assert tasks(c) == []
    tick(c, 840)
    assert [_] = tasks(c)
  end

  test "quiet hours end before the digest wait starts", c do
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a, parts: ["digest"])
    tick(c)
    assert [%{status: "deferred", reason: "quiet"}] = occurrences(c)
    tick(c, 1800)
    assert tasks(c) == []
    assert [%{status: "deferred", reason: "digest"}] = occurrences(c)
    tick(c, 1800)
    assert [_] = tasks(c)
  end

  test "editing a deferred schedule replaces its wait before claim", c do
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    tick(c)
    Clock.Fake.advance(60)
    set(c, "08:00")
    tick(c, 1740)
    assert tasks(c) == []
    tick(c, 1800)
    assert [%{checkin: %{"time" => "08:00"}}] = tasks(c)
  end

  # sunna#13 past midnight: a hold that ends on the next local day still
  # ends in one claim, for the day the occurrence was due.
  defp late_night(c, from \\ "23:00", to \\ "07:00") do
    :ok = delete(c)
    {:ok, _} = Sunna.set_checkin(c.id, "night", "Night", "23:20", c.a)
    Sunna.set_quiet_hours(c.id, from, to, c.a)
  end

  defp at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Sunna.tick(c.id)
  end

  test "a check-in held past midnight is claimed once, for its own day, when the hold ends", c do
    late_night(c)
    at(c, ~U[2026-12-10 23:20:00.000000Z])
    assert [%{status: "deferred", reason: "quiet"}] = occurrences(c)
    at(c, ~U[2026-12-11 06:59:00.000000Z])
    assert tasks(c) == []
    at(c, ~U[2026-12-11 07:00:00.000000Z])
    assert [t] = tasks(c)
    assert t.checkin["day"] == "2026-12-10"
    assert t.checkin["instant"] == "2026-12-10T23:20:00Z"
    at(c, ~U[2026-12-11 07:01:00.000000Z])
    at(c, ~U[2026-12-11 12:00:00.000000Z])
    assert [_] = tasks(c)
    assert [_] = all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: c.id})
    # The next day's occurrence is its own: held again, then claimed for it.
    at(c, ~U[2026-12-11 23:20:00.000000Z])
    assert [_] = tasks(c)
    at(c, ~U[2026-12-12 07:00:00.000000Z])
    assert ["2026-12-10", "2026-12-11"] = tasks(c) |> Enum.map(& &1.checkin["day"]) |> Enum.sort()
  end

  test "a hold past midnight that ends unseen is settled as a same-day hold is", c do
    # The same-day rule first: 07:00 held to 07:30, the platform down until 09:00.
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    at(c, ~U[2026-12-10 09:00:00.000000Z])
    same_day = occurrences(c) |> Enum.map(& &1.status)
    # Past midnight: 23:20 held to 07:30, the platform down until 09:00.
    late_night(c, "23:00", "07:30")
    at(c, ~U[2026-12-10 23:20:00.000000Z])
    at(c, ~U[2026-12-11 09:00:00.000000Z])
    night = occurrences(c) |> Enum.filter(&(&1.key == "night")) |> Enum.map(& &1.status)
    assert night == same_day
    assert night != ["deferred"]
  end

  test "a hold past midnight across a clock change ends on the next local day", c do
    Oneiroi.AgathosDaimon.set_timezone(c.id, "America/New_York", c.a)
    late_night(c)
    # 23:20 EST on 2027-03-13; the clocks go forward at 02:00 on the 14th.
    at(c, ~U[2027-03-14 04:20:00.000000Z])
    assert [%{status: "deferred"}] = occurrences(c)
    at(c, ~U[2027-03-14 10:59:00.000000Z])
    assert tasks(c) == []
    # 07:00 EDT on the 8th.
    at(c, ~U[2027-03-14 11:00:00.000000Z])
    assert [%{checkin: %{"day" => "2027-03-13"}}] = tasks(c)
  end

  test "A79: checkins#3 example 4: digest waits for compilation or the bound", c do
    Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a, parts: ["digest"])
    tick(c)
    assert tasks(c) == []
    found = %{summary: "Quiet", items: [%{source: "a", title: "One", notes: "n"}]}
    {:ok, _} = Oneiroi.Seshat.answer_digest(c.id, 1, found, c.a)
    tick(c, 240)
    assert [_] = tasks(c)
    tick(c, 86_400 - 240)
    assert [_] = tasks(c)
    tick(c, 1800)
    assert [_, _] = tasks(c)
  end

  test "A79: checkins#3 example 5: 07:40 is a miss with no catch-up", c do
    tick(c, 6000)
    tick(c)
    assert [%{status: "missed"}] = occurrences(c)
    assert tasks(c) == []
  end

  test "A79: checkins#3 example 6: created after its time waits until tomorrow", c do
    delete(c)
    Clock.Fake.advance(10_800)
    set(c, "08:00")
    tick(c, 0)
    assert occurrences(c) == []
    tick(c, 23 * 3600)
    assert [_] = tasks(c)
  end

  test "A79: checkins#3 example 7: move before claim freezes the new hour", c do
    tick(c, 1800)
    set(c, "08:00")
    tick(c, 1800)
    assert tasks(c) == []
    tick(c)
    assert [%{checkin: %{"time" => "08:00"}}] = tasks(c)
  end

  test "A79: checkins#3 example 8: move after claim only changes tomorrow", c do
    tick(c)
    set(c, "09:00")
    tick(c, 7200)
    assert [%{checkin: %{"time" => "07:00"}}] = tasks(c)
    tick(c, 86_400)
    assert [%{checkin: %{"time" => "09:00"}}, _] = tasks(c)
  end

  test "A79: checkins#3 example 9: moving into the past makes no miss", c do
    set(c, "11:00")
    tick(c, 14_400)
    set(c, "09:00")
    tick(c, 0)
    assert occurrences(c) == []
  end

  test "A79: checkins#3 example 10: recreation keeps the guard, a new key may fire", c do
    tick(c)
    tick(c)
    delete(c)
    set(c, "09:00")
    set(c, "09:00", "another")
    tick(c)
    assert [%{checkin: %{"key" => "another"}}, _] = tasks(c)
  end

  test "A79: checkins#3 example 11: westward repeated day does not reopen", c do
    Oneiroi.AgathosDaimon.set_timezone(c.id, "America/New_York", c.a)
    tick(c, 21_600)
    Oneiroi.AgathosDaimon.set_timezone(c.id, "America/Los_Angeles", c.a)
    tick(c, 10_800)
    assert [_] = tasks(c)
  end

  test "A79: checkins#3 example 12: eastward jump records a miss in the new zone", c do
    Oneiroi.AgathosDaimon.set_timezone(c.id, "America/Los_Angeles", c.a)
    tick(c, 31_800)
    Oneiroi.AgathosDaimon.set_timezone(c.id, "America/New_York", c.a)
    tick(c, 0)
    assert [%{status: "missed", snapshot: %{"zone" => "America/New_York"}}] = occurrences(c)
  end

  test "A79: checkins#3 example 13: gap ends at three, the first repeated hour wins", c do
    for {now, time, expected} <- [
          {~U[2026-03-08 07:00:00Z], "02:30", "2026-03-08T07:00:00Z"},
          {~U[2026-11-01 06:30:00Z], "01:30", "2026-11-01T05:30:00Z"}
        ] do
      local = DateTime.shift_zone!(now, "America/New_York")

      assert Claims.snapshot(
               "resident",
               c.id,
               c.h,
               %{key: "k", label: "K", time: time},
               local
             ).instant == expected
    end
  end

  defp cut(r) do
    WorkRouter.dispatch_sited(%Sunna.Commands.ChangeCheckinRun{
      id: r.id,
      actor: Actor.new(:job, "checkins"),
      at: Clock.now(),
      act: r.act,
      task: r.task,
      household: r.household,
      run_id: r.run_id,
      action: "cut",
      reason: "no main session"
    })
  end

  test "A79: checkins#3 example 14: three platform retries then witness reopen a no-turn failure",
       c do
    tick(c)

    for n <- 1..4 do
      assert run(c).number == n
      :ok = Steps.cut(run(c), "no main session")
    end

    assert run(c).state == "blocked"

    for r <- Map.values(Steps.work(c.id).checkin_runs) do
      assert is_nil(r.turn)
    end

    assert :ok = retry(c, run(c))
    assert run(c).number == 5
    perform(c)
    assert [%{status: "happened"}] = occurrences(c)
  end

  test "A79: checkins#3 example 15: lost job before start is cut and retried", c do
    tick(c)
    r = run(c)

    for job <- all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: c.id}),
        do: Oban.cancel_job(job)

    tick(c, 960)
    assert run(c).number == 2
    assert {:error, _} = start(r)
    perform(c)
    assert [%{status: "happened"}] = occurrences(c)
  end

  test "A79: checkins#3 example 16: lost job after start cannot cut the turn", c do
    tick(c)
    r = run(c)
    :ok = start(r)
    assert {:error, _} = cut(r)
    tick(c, 960)
    assert run(c).number == 1
    finish(r)
    assert run(c).state == "completed"
  end

  test "A79: checkins#3 example 17: caller left, late end completes the active task", c do
    tick(c)
    r = run(c)
    :ok = start(r)
    Clock.Fake.advance(3600)
    assert {:error, _} = retry(c, r)
    finish(r)
    assert [%{status: "complete"}] = tasks(c)
  end

  test "A79: checkins#3 example 18: completed step refuses retry naming its run", c do
    tick(c)
    perform(c)
    assert {:error, e} = retry(c, run(c))
    assert inspect(e) =~ run(c).run_id
  end

  test "A79: checkins#3 example 19: relabelled retry uses frozen note and identifies the day",
       c do
    tick(c)
    r = fail(c)
    set(c, "09:00")
    :ok = retry(c, r)
    perform(c)
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(c.id, c.h, c.a)
    {:ok, _, [note | _]} = Oneiroi.Kumbukumbu.transcript({:account, c.h}, key)
    assert note.content =~ "Morning"
    assert note.content =~ "07:00"
    assert note.content =~ "2026-12-10"
  end

  test "A79: checkins#3 example 20: next tick repairs a crash after claim even after deletion",
       c do
    tick(c, 0)
    Clock.Fake.advance(3600)
    [checkin] = Sunna.Schedules.Service.checkins(c.id)
    s = Claims.snapshot("resident", c.id, c.h, checkin, Clock.now())

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.FireCheckin{
        id: c.id,
        key: checkin.key,
        at: Clock.now(),
        actor: Actor.new(:job, "checkins"),
        day: s.day,
        snapshot: Jason.encode!(Map.merge(s, %{parts: checkin.parts, prompt: checkin.prompt}))
      })

    assert tasks(c) == []
    delete(c)
    tick(c, 60)
    tick(c, 60)
    assert [%{checkin: %{"label" => "Morning"}}] = tasks(c)
  end

  defp house(c, mode \\ :normal) do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")

    extra =
      for i <- 1..2 do
        r = Fixtures.resident!(%{id: c.h})
        unless mode == :held and i == 2, do: Fixtures.agreed!(r.id, c.h)
        Fake.reply("Here", for: r.id)
        r.id
      end

    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    Clock.Fake.advance(13 * 3600)
    :ok = Oneiroi.Seshat.tick_house_checkins(c.h)
    :ok = house_step(c.h)
    [c.id | extra]
  end

  defp house_step(id) do
    r = run(%{id: id})
    TurnWorker.run(%{"checkin_step" => id, "run_id" => r.run_id})
  end

  defp page(c), do: Sunna.queue_task(c.h, hd(tasks(c)).number)

  test "A79: checkins#3 example 21: thread first, all three replies together, no answers required",
       c do
    ids = house(c)
    n = page(c).task.number
    {:ok, [opened]} = Oneiroi.EventStore.read_stream_forward("task-#{c.h}-#{n}", 0, 1)
    assert [[%{assignee: "platform"}], _] = opened.data.layers
    assert [[%{status: "done", assignee: "platform"}], [_, _, _]] = page(c).layers
    Enum.each(ids, &house_step/1)
    assert page(c).task.status == "complete"

    assert {:ok, %{content: text}} =
             Oneiroi.Seshat.household_read(c.a, "threads/checkin-2026-12-10-evening")

    assert text =~ "The house checks in"
  end

  test "A79: checkins#3 example 22: held resident skipped with a reason", c do
    ids = house(c, :held)
    Enum.each(ids, &house_step/1)
    assert page(c).task.status == "complete"
    assert Enum.any?(page(c).history, &(&1.what == "skipped" && &1.note =~ "held"))
  end

  test "A79: checkins#3 example 23: inactive when the layer runs is skipped", c do
    ids = house(c)

    {:ok, _} =
      Router.dispatch(%Oneiroi.AgathosDaimon.Commands.PauseResident{
        actor: c.a,
        id: c.id,
        at: Clock.now(),
        reason: "away"
      })

    Enum.each(ids, &house_step/1)
    assert page(c).task.status == "complete"
    assert Enum.any?(page(c).history, &(&1.what == "skipped" && &1.note =~ "inactive"))
  end

  test "A79: checkins#3 example 24: partial retry leaves the thread and other replies alone", c do
    [_ | others] = house(c)
    r = fail(c)
    Enum.each(others, &house_step/1)
    :ok = retry(c, r)
    :ok = house_step(c.id)
    assert page(c).task.status == "complete"
    assert run(c).number == 2
    for id <- [c.h | others], do: assert(run(%{id: id}).number == 1)
  end

  test "A79: checkins#3 example 25: lost house wake cuts only before start, stale job does nothing",
       c do
    [_ | others] = house(c)
    r = run(c)
    {:ok, [_]} = cut(r)
    Oneiroi.Seshat.tick_house_checkins(c.h)
    assert run(c).number == 2
    assert {:error, _} = start(r)
    :ok = start(run(c))
    assert {:error, _} = cut(run(c))
    :ok = finish(run(c))
    :ok = house_step(c.id)
    for id <- others, do: assert(run(%{id: id}).state == "claimed")
  end

  test "A79: checkins#3 example 26: house miss recorded, no thread or wakes", c do
    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    Clock.Fake.advance(48_600)
    Oneiroi.Seshat.tick_house_checkins(c.h)
    assert [%{status: "missed"}] = Sunna.checkin_occurrences(:house, c.h)
    assert tasks(c) == []
    assert [] == all_enqueued(worker: Oneiroi.Seshat.Sheet.TurnWorker)
  end

  defp legacy(c) do
    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.FireCheckin{
        id: c.id,
        key: "morning",
        day: "2026-12-10",
        at: Clock.now(),
        actor: Actor.new(:job, "old")
      })
  end

  test "A79: checkins#3 example 27: legacy fired, missed, deferred and house evidence is cited and never retried",
       c do
    legacy(c)
    job = Actor.new(:job, "old")
    :ok = Firings.miss_checkin(c.id, "morning", "2026-12-09", job)
    :ok = Firings.defer_wake(c.id, "morning", "2026-12-08", Clock.now(), job)
    :ok = Gaia.house_checkin_fired(c.h, "eve", "2026-12-08", "threads/old", job)
    :ok = Gaia.house_checkin_fired(c.h, "eve", "2026-12-09", "threads/new", job)
    rows = occurrences(c)

    assert Enum.sort(Enum.map(rows, & &1.status)) == [
             "legacy: deferred, no outcome recorded",
             "legacy: fired, completion unknown",
             "missed (legacy)"
           ]

    assert [_, _] = house = Sunna.checkin_occurrences(:house, c.h)

    for row <- rows ++ house do
      assert is_binary(row.event)
      assert {:error, _} = Sunna.retry_checkin(c.id, row.key, c.a)
    end

    assert rows == occurrences(c)
  end

  test "A79: checkins#3 example 28: cutover after a legacy fire opens only tomorrow, unrelated slots stay separate",
       c do
    legacy(c)
    :ok = Sunna.set_free_time(c.id, "10:00", c.a)
    tick(c, 14_400)
    assert %{free_time_last: {"2026-12-10", "ran"}} = Sunna.today(c.id)
    Fake.reply("Round complete.", for: c.id)
    job = Actor.new(:job, "sunna_tick")
    assert :ok = Firings.run_round(c.id, "2026-12-10", "10:00", job)
    assert :already = Firings.run_round(c.id, "2026-12-10", "10:00", job)
    assert [%{slot: "10:00", outcome: "ran"}] = Sunna.rounds(c.id, 10)
    assert tasks(c) == []
    tick(c, 21 * 3600)
    assert [%{checkin: %{"day" => "2026-12-11"}}] = tasks(c)
  end

  test "A79: checkins#3 example 29: delete leaves the failed occurrence retryable indefinitely",
       c do
    tick(c)
    r = fail(c)
    delete(c)
    tick(c, 86_400)
    assert :ok = retry(c, r)
    perform(c)
    assert [%{status: "complete"}] = tasks(c)
  end

  test "A79: checkins#3 example 30: a missed or deferred occurrence cannot expire, the next claim drops first",
       c do
    tick(c)
    r = fail(c)
    tick(c, 88_800)
    assert [%{status: "open"}] = tasks(c)
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    tick(c, 84_000)
    assert [%{status: "open"}] = tasks(c)
    tick(c, 1800)
    assert [%{status: "open"}, %{status: "dropped"}] = tasks(c)
    assert {:error, e} = retry(c, r)
    assert inspect(e) =~ "Expired"
    assert [%{status: "expired"}, %{status: "missed"}, %{status: "open"}] = occurrences(c)
  end

  test "A79: checkins#3 example 31: delayed wake of a cut run cannot start beside run two", c do
    tick(c)
    r = run(c)
    {:ok, [_]} = cut(r)
    tick(c, 60)
    :ok = start(run(c))
    assert {:error, _} = start(r)
    :ok = finish(run(c))
    assert page(c).task.status == "complete"
  end

  test "A79: checkins#3 example 32: start racing cut has one winner", c do
    tick(c)
    r = run(c)

    [one, two] =
      [Task.async(fn -> start(r) end), Task.async(fn -> cut(r) end)] |> Task.await_many()

    assert (one == :ok and match?({:error, _}, two)) or
             (match?({:error, _}, one) and match?({:ok, [_]}, two))
  end

  test "A79: checkins#3 example 33: failed turn reopens under run two through the bell", c do
    tick(c)
    Fake.clear(for: c.id)
    Fake.fail(:transport, for: c.id)
    perform(c)
    r = run(c)
    assert r.state == "failed"
    assert %{key: key} = Sunna.checkin_for_turn(c.id, r.turn)
    assert key == r.run_id
    Fake.reply("Back again", for: c.id)
    assert {:ok, _} = Oneiroi.Brain.retry_failure(c.id, r.turn, c.a)
    assert run(c).number == 2
    :ok = perform(c)
    assert page(c).task.status == "complete"
  end

  test "A79: checkins#3 example 34: running and unreadable runs are refused by name", c do
    tick(c)
    r = run(c)
    :ok = start(r)
    assert {:error, e} = retry(c, r)
    assert inspect(e) =~ r.run_id
    state = Steps.work(c.id)

    command = %Sunna.Commands.ChangeCheckinRun{
      id: c.id,
      act: r.act,
      task: r.task,
      household: c.h,
      run_id: r.run_id,
      action: "claim",
      actor: c.a,
      at: Clock.now()
    }

    assert {:error, e} = Line.execute(%{state | checkin_runs: %{}}, command)
    assert inspect(e) =~ "unreadable"
    assert {:error, e} = Sunna.checkin_start(c.id, "missing", "another")
    assert inspect(e) =~ "missing"
    assert run(c).number == 1
  end

  test "A79: checkins#3 example 35: unrecorded end is visible on task and retry until expiry",
       c do
    tick(c)
    Clock.Fake.advance(5)
    r = run(c)
    :ok = start(r)
    assert {:error, _} = cut(r)
    assert {:error, e} = retry(c, r)

    for words <- [inspect(e), Enum.map_join(page(c).history, " ", & &1.note)] do
      assert words =~ r.run_id
      assert words =~ "07:00:05"
      assert words =~ "end unrecorded"
    end

    tick(c, 86_400)
    assert [%{status: "open"}, %{status: "dropped"}] = tasks(c)
    assert Steps.work(c.id).checkin_runs[r.run_id].state == "running"
  end

  test "A79: checkins#3 example 36: two starts in either order, running, failed or completed, one recorded turn",
       c do
    for {first, _second} <- [{"a", "b"}, {"b", "a"}],
        state <- ["running", "failed", "completed"] do
      key = first <> state
      set(c, "07:00", key)
    end

    tick(c)

    for {first, second} <- [{"a", "b"}, {"b", "a"}],
        state <- ["running", "failed", "completed"] do
      t = Enum.find(tasks(c), &(&1.checkin["key"] == first <> state))
      r = Enum.find(Map.values(Steps.work(c.id).checkin_runs), &(&1.task == t.number))
      :ok = start(r, first)

      if state != "running",
        do:
          Sunna.checkin_end(
            c.id,
            r.run_id,
            first,
            if(state == "failed", do: {:error, :failed}, else: {:ok, %{}})
          )

      before = Steps.work(c.id)
      wakes = Sunna.wakes([c.id])
      assert {:error, e} = start(r, second)
      assert wakes == Sunna.wakes([c.id])
      assert inspect(e) =~ "turn #{first}"
      assert inspect(e) =~ state
      assert before == Steps.work(c.id)
    end
  end

  test "a block and a skip cannot cut a started turn", c do
    tick(c)
    r = run(c)
    :ok = start(r)
    assert {:error, e} = Sunna.Queue.Service.block(c.h, r.task, r.act, "Wait", nil, c.a)
    assert inspect(e) =~ "end unrecorded"
    assert {:error, _} = Sunna.Queue.Service.skip(c.h, r.task, r.act, "Skip", c.a)
    :ok = finish(r)
    assert page(c).task.status == "complete"
  end

  test "a late end goes into the expired task history, leaving its steps in place", c do
    tick(c)
    r = run(c)
    :ok = start(r)
    tick(c, 86_400)
    :ok = finish(r)
    old = Sunna.queue_task(c.h, r.task)
    assert old.task.status == "dropped"
    assert [[%{status: "active"}]] = old.layers
    assert Enum.any?(old.history, &(&1.what == "run completed"))
    refute Enum.any?(old.history, &String.contains?(&1.note || "", "end unrecorded"))
  end

  test "house set-after waits through today, then opens tomorrow", c do
    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "early", "Early", "05:55")
    Oneiroi.Seshat.tick_house_checkins(c.h)
    assert Sunna.checkin_occurrences(:house, c.h) == []
    Clock.Fake.advance(86_100)
    Oneiroi.Seshat.tick_house_checkins(c.h)
    assert [%{checkin: %{"day" => "2026-12-11"}}] = tasks(c)
  end

  test "a main turn past the timeout leaves one check-in run to finish once", c do
    tick(c)
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(c.id, c.h, c.a)
    configure(%{{:brain, :turn_timeout_ms} => 200})
    parent = self()

    Fake.script(
      fn _ ->
        send(parent, {:busy, self()})

        receive do
          :release -> {:ok, "Finished chatting."}
        after
          10_000 -> {:ok, "Timed out."}
        end
      end,
      for: c.id
    )

    chat =
      Task.async(fn -> Oneiroi.Brain.wake_for(c.id, key, "Hello", :chat, surface_kind: :chat) end)

    assert_receive {:busy, provider}, 5000
    assert {:error, %{kind: :brain_wake_outlasted}} = Task.await(chat)
    [job] = all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: c.id})

    for _ <- 1..5 do
      assert {:snooze, 60} = Worker.run(job.args)
      assert %{number: 1, state: "claimed", retries: 0} = run(c)
    end

    Fake.script(
      fn _ ->
        send(parent, :checkin_turn)
        {:ok, "Good morning."}
      end,
      for: c.id
    )

    send(provider, :release)
    refute eventually(fn -> Oneiroi.Brain.session_working?(c.id, key) end, &(!&1))
    assert :ok = Worker.run(job.args)
    assert_receive :checkin_turn, 5000

    assert [[%{status: "done"}]] =
             eventually(fn -> page(c).layers end, &match?([[%{status: "done"}]], &1))

    assert [%{state: "completed", number: 1}] = Map.values(Steps.work(c.id).checkin_runs)
    assert :ok = Worker.run(job.args)
    refute_received :checkin_turn
  end

  test "expiry cuts a claimed run even at the retry bound", c do
    tick(c)
    for _ <- 1..3, do: :ok = Steps.cut(run(c), "no session")
    r = run(c)
    tick(c, 86_400)

    assert %{state: "cut", reason: "Expired" <> _} =
             Steps.work(c.id).checkin_runs[r.run_id]

    assert {:error, _} = start(r)
    assert [%{status: "open"}, %{status: "dropped"}] = tasks(c)
  end

  test "the schedule reuses its own project and templates after a queue restart", c do
    tick(c)
    stream = "queue-" <> c.h
    assert {:ok, _} = Commanded.EventStore.read_snapshot(Oneiroi.Commanded, stream)
    :ok = Aggregate.shutdown(Oneiroi.Commanded, Sunna.Queue.Household, stream)
    assert :ok = Claims.resident_tick(c.id)
    # The templates are ordinary household templates (sunna/checkins#9).
    assert ["house-checkin", "resident-checkin"] = Enum.map(Sunna.queue_templates(c.h), & &1.name)
    assert [_] = tasks(c)
  end

  describe "changing the project of an occurrence (sunna/queue#105)" do
    setup c do
      on_exit(fn -> File.rm_rf!(Oneiroi.SimaQian.Household.dir(c.h)) end)
      configure(%{{:sunna, :task_move_wait_ms} => 0})
      :ok = Sunna.queue_open_project(c.h, %{slug: "oneiroi", name: "Oneiroi"}, c.a)
      tick(c)
      [t] = tasks(c)
      {:ok, n: t.number}
    end

    test "an older occurrence recorded only on TaskOpened still identifies the moved number", c do
      move_checkin(c)
      n = c.n
      task = Sunna.queue_task(c.h, n).task
      # Reproduce a pre-v3 row with no corresponding TaskNumbered occurrence.
      old = Map.put(task.checkin, "day", "2026-12-09")
      Oneiroi.Scope.platform(fn -> Repo.update!(Ecto.Changeset.change(task, checkin: old)) end)
      assert %{number: ^n, project: "oneiroi"} = Sunna.Queue.scheduled_task(c.h, old)
      refute Sunna.Queue.scheduled_task(c.h, Map.put(old, "key", "evening"))
      refute Sunna.Queue.scheduled_task(c.h, Map.put(old, "scope", c.h))
    end

    test "8. The calendar keeps the moved task, off the backlog, and the next opens in check-ins",
         c do
      rule = %{"rule" => "project = oneiroi"}
      {:ok, p} = Sunna.queue_action(c.h, "batch_preview", rule, c.a)
      {:ok, _} = Sunna.queue_action(c.h, "batch_make", Map.put(rule, "preview", p.preview), c.a)
      :ok = perform(c)
      move_checkin(c)
      n = c.n
      assert [%{status: "happened", task: ^n}] = occurrences(c)
      assert [%{kind: "batch", tasks: []}] = Sunna.queue_backlog(c.h).entries
      assert %{task: %{project: "oneiroi", rank: nil, batch: nil}} = Sunna.queue_task(c.h, n)
      tick(c, 86_400)
      assert [%{checkin: %{"day" => "2026-12-11"}}] = tasks(c)
    end

    for state <- [:open, :complete, :dropped, :archived] do
      @tag state: state
      test "9. Claim recovery after restart finds the same moved #{state} task", c do
        move_checkin(c)

        case c.state do
          :open -> :ok
          :complete -> :ok = perform(c)
          :dropped -> :ok = Sunna.queue_drop(c.h, c.n, "not today", c.a)
          :archived -> :ok = Sunna.queue_archive(c.h, c.n, "archived", c.a)
        end

        task = Sunna.queue_task(c.h, c.n).task
        assert task.project == "oneiroi"
        :ok = Aggregate.shutdown(Oneiroi.Commanded, Sunna.Queue.Household, "queue-" <> c.h)
        :ok = Aggregate.shutdown(Oneiroi.Commanded, Sunna.Schedules.Schedule, "schedule-" <> c.id)
        assert :ok = Claims.resident_tick(c.id)
        assert tasks(c) == []
        assert Sunna.queue_task(c.h, c.n).task == task
        assert [%{task: n}] = occurrences(c)
        assert n == c.n

        if c.state == :open do
          assert :ok = perform(c)
          assert Sunna.queue_task(c.h, n).task.status == "complete"
        end
      end
    end

    test "10. Retry reopens the moved step and the next claim expires it", c do
      move_checkin(c)
      r = fail(c)
      assert :ok = retry(c, r)
      assert run(c).task == c.n
      assert run(c).act == r.act
      assert run(c).number > r.number
      tick(c, 86_400)
      n = c.n
      assert [%{status: "expired", task: ^n}, %{status: "open", task: next}] = occurrences(c)
      assert [%{number: ^next}] = tasks(c)
      assert Sunna.queue_task(c.h, n).task.status == "dropped"
    end
  end

  test "9. A matching project and slug give a claim no right to another task's number", c do
    tick(c, 0)
    Clock.Fake.advance(3600)
    [checkin] = Sunna.Schedules.Service.checkins(c.id)
    snapshot = Claims.snapshot("resident", c.id, c.h, checkin, Clock.now())
    slug = Claims.slug(Jason.decode!(Jason.encode!(snapshot)))

    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: "check-ins",
          slug: slug,
          title: "Unrelated",
          outcome: "Kept apart",
          layers: [[%{type: "draft", assignee: "resident:#{c.id}"}]]
        },
        c.a
      )

    assert {:error, %{site: :sunna_queue_task_exists}} =
             Claims.resident(c.id, checkin, snapshot.day, Actor.new(:job, "checkins"), :fire)

    assert [%{status: "claimed"}] = occurrences(c)
    assert [%{number: ^n, checkin: nil}] = tasks(c)
  end

  defp move_checkin(c) do
    assert {:ok, %{unfinished_move: %{id: id}}} =
             Sunna.move_task_project(c.h, c.n, "oneiroi", nil, c.a)

    assert :ok = ProjectMoveWorker.run(%{"household_id" => c.h, "move_id" => id})
  end
end
