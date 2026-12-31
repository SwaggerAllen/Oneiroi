defmodule Oneiroi.Sunna.Tick.Worker do
  @moduledoc """
  The minute tick (spec §6.7): over every active resident, in that
  resident's zone, mark the hour (P20 as amended: before any wake, no
  model call, once an hour), record the free-time slots whose window
  closed with nothing run (sunna/free_time#3, before check-ins, so the
  first one after an outage already reads them), then fire what is due
  within the late window, miss what is later, defer what falls in quiet
  hours, and run free time at its time. A cross-tenant job under the
  platform scope, named here (sunna#11). Replay-safe: every outcome is an
  event the aggregate takes once, so two ticks on one minute fire once.
  """
  use Oneiroi.Worker, queue: :sunna_tick, unique: [period: 30]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Checkins
  alias Oneiroi.Sunna.Clock
  alias Oneiroi.Sunna.FreeTime
  alias Oneiroi.Sunna.Questions
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wakes
  alias Oneiroi.Sunna.Work
  @actor Actor.new(:job, "sunna_tick")

  # The roster is read in a platform-scoped transaction of its own: the
  # worker's process scope alone passes the repo's check and sets nothing
  # on the connection, so the policy would answer no rows and the tick
  # would do nothing, quietly. The test runs this function as the worker
  # does, with the process scope and no transaction, for that reason.
  def run(_args) do
    # Every active resident, not only the scheduled ones: the pulse is
    # the floor's resident's too (P20), and the tick skips a resident
    # that is not active.
    scheduled = Scope.platform(fn -> Store.scheduled_residents() end)
    active = AgathosDaimon.active_residents() |> Enum.map(& &1.id)

    for resident_id <- Enum.uniq(active ++ scheduled), do: tick(resident_id)

    # Each tick, every open listen past its deadline decided (sunna#216).
    Questions.sweep()
  end

  @doc "One resident's tick; public so a test can drive one minute by hand."
  def tick(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      # A resident formed through the creation flow schedules nothing
      # until their first agreement is in force (agathos-daimon#46).
      {:ok, %{state: "active", admission: admission} = row} when admission in ["open", nil] ->
        tick_active(resident_id, Map.get(row, :schedulable_since))

      # A paused resident schedules nothing, but a check-in missed while
      # she is paused is recorded and rings: pauses are not respected
      # (sunna/checkins#22).
      {:ok, %{state: "paused"}} ->
        tick_paused(resident_id)

      # Other suspended residents schedule nothing (spec §6.7).
      _other ->
        :skipped
    end
  end

  defp tick_paused(resident_id) do
    local = Schedules.local_now(resident_id)
    day = Clock.local_day(local)
    checkins = Scope.resident(resident_id, fn -> Store.checkins() end)
    outcomes = outcomes(resident_id, day, checkins)

    for checkin <- checkins do
      Checkins.miss_step(resident_id, checkin, day, local, Map.get(outcomes, checkin.key), @actor)
    end

    :skipped
  end

  defp tick_active(resident_id, schedulable_since) do
    local = Schedules.local_now(resident_id)
    day = Clock.local_day(local)
    _ = Schedules.mark_hour(resident_id, local, @actor)
    _ = FreeTime.record_missed(resident_id, local, schedulable_since, @actor)

    {checkins, settings} =
      Scope.resident(resident_id, fn -> {Store.checkins(), Store.settings()} end)

    quiet = quiet_of(settings)
    outcomes = outcomes(resident_id, day, checkins)
    yesterday = local |> DateTime.to_date() |> Date.add(-1) |> Date.to_iso8601()
    held = outcomes(resident_id, yesterday, checkins)

    ready = Checkins.resident_tick(resident_id)

    for checkin <- checkins, ready == :ok do
      # Yesterday's occurrence still held (sunna#13): quiet hours or the
      # digest's wait that crossed midnight end today, and it is claimed
      # once, for the day it was due. Quiet hours and the digest's wait
      # are each under a day, so no hold reaches further back.
      with {reason, _until} = outcome when reason in [:quiet, :deferred] <-
             Map.get(held, checkin.key) do
        Checkins.checkin_step(resident_id, checkin, yesterday, local, quiet, outcome, @actor)
      end

      Checkins.checkin_step(
        resident_id,
        checkin,
        day,
        local,
        quiet,
        Map.get(outcomes, checkin.key),
        @actor
      )
    end

    free_time(resident_id, settings, local, day)
    rounds(resident_id, settings, quiet, local, day)
    work(resident_id)
    _ = Wakes.wake_for_letters(resident_id, local, quiet, @actor)
    _ = Wakes.wake_free_time(resident_id, local, quiet, @actor)
    :ok
  end

  # Every resident has free time, at the slots set or the default
  # (sunna#21, #22), so a resident nobody configured still gets it. A
  # slot runs once a day; a day recorded before slots (slot nil) had its
  # one free time and runs no other.
  # A slot has run when a run was recorded at or after its instant
  # (sunna#27), not when a run carries its label: a change of zone gives a
  # later slot the label of an earlier run, and the label once swallowed
  # it. A day recorded before slots (slot nil) still had its one.
  defp free_time(resident_id, settings, local, day) do
    ran = Scope.resident(resident_id, fn -> Schedules.free_time_ran(settings, day) end)
    # A one-off or a woken run (sunna#44, #45) is not a standing slot's,
    # and a miss (sunna/free_time#3) is no run: left out in the query, so
    # a run of misses never pushes the real runs out of the eight.
    recent =
      resident_id
      |> Scope.resident(fn -> Store.free_time_ran_history(8) end)
      |> Enum.filter(&Clock.standing?(&1.slot))

    late = Oneiroi.Config.fetch!(:sunna, :late_minutes) * 60

    for time <- Schedules.free_times_of(settings),
        not Map.has_key?(ran, nil),
        slot = Clock.at_time(local, time),
        not Enum.any?(recent, &(DateTime.compare(&1.at, slot) != :lt)),
        since = DateTime.diff(local, slot, :second),
        since >= 0 and since <= late do
      # The bedtime slot (sunna#34): the scene pass first, as a job, and
      # free time follows its end; every other slot runs here.
      if time == Oneiroi.Config.fetch!(:sunna, :scene_slot),
        do: FreeTime.enqueue_scene(resident_id, day, time, nil, 1),
        else: once_held(resident_id, day, time, &standing_ran?(resident_id, slot, &1))
    end

    once(resident_id, ran, local, day, late)
    :ok
  end

  # One-off slots (sunna#45): each runs once, at its time on its day,
  # beside the standing slots, under its own label.
  defp once(resident_id, ran, local, day, late) do
    for o <- Scope.resident(resident_id, fn -> Store.free_time_once_from(day) end),
        o.day == day,
        label = Clock.once_label(o.time),
        not Map.has_key?(ran, label),
        since = DateTime.diff(local, Clock.at_time(local, o.time), :second),
        since >= 0 and since <= late do
      once_held(resident_id, day, label, &once_ran?(resident_id, day, &1))
    end
  end

  defp once_ran?(resident_id, day, label),
    do:
      resident_id
      |> Scope.resident(fn -> Schedules.free_time_ran(nil, day) end)
      |> Map.has_key?(label)

  # One slot fired by one tick at a time (sunna#66). A wake can hold its
  # tick for the turn timeout (five minutes) before the slot is recorded,
  # and the next minute's tick runs beside it (two a queue), so it saw no
  # record and opened a second free time: 2026-11-15 and -17, two
  # "failed" runs that were in fact running. The lock is taken without
  # waiting (another tick holding it is running the slot), and the slot is
  # read again under it, since the holder may have just recorded it.
  defp once_held(resident_id, day, slot, ran?) do
    lock = {{:sunna_free_time_slot, resident_id, day, slot}, self()}

    if :global.set_lock(lock, [node()], 0) do
      try do
        if ran?.(slot), do: :ran, else: FreeTime.run_free_time(resident_id, day, slot, @actor)
      after
        :global.del_lock(lock, [node()])
      end
    else
      :running
    end
  end

  defp standing_ran?(resident_id, instant, _slot) do
    resident_id
    |> Scope.resident(fn -> Store.free_time_ran_history(8) end)
    |> Enum.any?(&(Clock.standing?(&1.slot) and DateTime.compare(&1.at, instant) != :lt))
  end

  # The day's thinking rounds (sunna#29), each run once when its drawn
  # time has come and the late window has not passed; a missed one is
  # simply not had, as a missed chance is.
  defp rounds(resident_id, settings, quiet, local, day) do
    every = settings && settings.rounds_every_hours
    own_waking = settings && settings.rounds_waking

    late = Oneiroi.Config.fetch!(:sunna, :late_minutes) * 60

    for time <- Schedules.round_times(resident_id, day, quiet, every, own_waking),
        since = DateTime.diff(local, Clock.at_time(local, time), :second),
        since >= 0 and since <= late,
        not Clock.quiet?(local, quiet) do
      Checkins.run_round(resident_id, day, time, @actor)
    end

    :ok
  end

  # The work loop (sunna#33): fired by each run's end, and asked here
  # each minute too, so a loop that paused for care, or found its queue
  # empty and then got an item, resumes. A job, never the tick's own
  # turn: free time ran above first, and care outranks work.
  defp work(resident_id) do
    if Work.due?(resident_id), do: Work.enqueue_check(resident_id)
    # Plugin steps' runs a crash left between their parts, and tasks
    # with no backlog place whose steps are started by who holds them
    # (sunna/work#9, #10).
    _ = Work.tick_steps(resident_id)
    :ok
  end

  # Today's outcomes from the firing rows, in the aggregate's vocabulary.
  defp outcomes(resident_id, day, checkins) do
    edits = Map.new(checkins, &{&1.key, &1.set_at})

    resident_id
    |> Scope.resident(fn -> Store.firings(day) end)
    |> Enum.reject(fn f ->
      f.outcome == "deferred" and edits[f.key] != nil and
        DateTime.compare(f.at, edits[f.key]) == :lt
    end)
    |> Map.new(fn f ->
      {f.key,
       case f.outcome do
         "fired" -> :fired
         "missed" -> :missed
         "deferred" when f.defer_reason == "quiet" -> {:quiet, f.until}
         "deferred" -> {:deferred, f.until}
       end}
    end)
  end

  defp quiet_of(%{quiet_from: from, quiet_to: to}) when is_binary(from) and is_binary(to),
    do: %{from: from, to: to}

  defp quiet_of(_), do: nil
end
