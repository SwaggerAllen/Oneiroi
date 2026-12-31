defmodule Oneiroi.Sunna.FreeTime.Missed do
  @moduledoc """
  A free-time slot that never ran says so (sunna/free_time#3). Each tick,
  before check-ins fire, today and the six local days before it are
  looked at, and every slot owed whose window closed with no row for its
  day and label, due since she became schedulable, and not still under
  way, is sent in one command; nothing is sent when there are none. The
  aggregate keeps the list's history and has the last word: this only
  offers candidates, from the `sunna_free_time_list` projection.

  Still under way, asked in this order: a slot another tick holds under
  sunna#66's lock; the slot's own wake, read under half an hour ago and not
  failed; and, for the bedtime slot, a night job naming the day and slot
  that waits to run, or runs with a sign of progress under an hour old.
  A miss is recorded, never made up (nothing opens in its place), and a
  later run, rest or failure replaces its row.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Clock, as: Local
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Store

  # Bounds chosen, not measured (sunna/free_time#3's choice E), constants
  # and not settings:
  # - today and the six days before it: an outage longer leaves its
  #   earliest slots unrecorded, the missing hour marks still showing it;
  @days 7
  # - a slot's wake read this recently, and not failed, is its first turn
  #   still running (one waits at most five minutes, BRAIN_TURN_TIMEOUT_MS);
  @read_bound 30 * 60
  # - one night pass is silent for at most five minutes, so an executing
  #   night job with no sign of progress this long is on a dead node;
  @silence_bound 60 * 60
  # - a night job that never starts stops hiding the slot this long after
  #   it was due.
  @waiting_bound 24 * 3600

  @waiting ~w(available scheduled retryable)

  @night_worker :"Elixir.Oneiroi.Sunna.FreeTime.Worker"

  @doc """
  Records the slots lost up to `local`, her zone's now, for a resident
  schedulable since `since` (nil: never, and nothing is recorded).
  """
  @spec record(String.t(), DateTime.t(), DateTime.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def record(_resident_id, _local, nil, _actor), do: :ok

  def record(resident_id, %DateTime{} = local, %DateTime{} = since, %Actor{} = actor) do
    case candidates(resident_id, local, since) do
      [] ->
        :ok

      misses ->
        command = %Commands.RecordFreeTimeMissed{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          misses: misses,
          default_times: Config.fetch!(:sunna, :free_time_default)
        }

        with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
    end
  end

  @doc "The slots `record/4` would send now, oldest due first: each %{day, slot, due, reason}."
  @spec candidates(String.t(), DateTime.t(), DateTime.t()) :: [map()]
  def candidates(resident_id, %DateTime{} = local, %DateTime{} = since) do
    today = DateTime.to_date(local)
    days = for n <- (@days - 1)..0//-1, do: today |> Date.add(-n) |> Date.to_iso8601()
    from = hd(days)

    {rows, lists, once} =
      Scope.resident(resident_id, fn ->
        {Store.free_time_runs_between(from, List.last(days)), Store.free_time_lists(),
         Store.free_time_once_from(from)}
      end)

    late = Config.fetch!(:sunna, :late_minutes) * 60
    default = Config.fetch!(:sunna, :free_time_default)
    taken = MapSet.new(rows, &{&1.day, &1.slot})
    before_slots = for %{slot: nil, day: day} <- rows, into: MapSet.new(), do: day

    (standing(local, days, lists, default) ++ one_offs(local, days, once))
    |> Enum.filter(fn {day, slot, due} ->
      DateTime.diff(local, due, :second) > late and DateTime.compare(due, since) != :lt and
        not MapSet.member?(taken, {day, slot}) and not MapSet.member?(before_slots, day)
    end)
    |> Enum.sort_by(fn {_day, slot, due} -> {DateTime.to_unix(due, :microsecond), slot} end)
    |> Enum.flat_map(fn {day, slot, due} ->
      case under_way(resident_id, day, slot, due, local) do
        :under_way -> []
        reason -> [%{day: day, slot: slot, due: due, reason: reason}]
      end
    end)
  end

  # A standing slot is owed on a day when the list in force at its due
  # instant has its time: the latest list set at or before it, or the
  # default before the first. Any time any list or the default ever held
  # is looked at; nothing else counts.
  defp standing(local, days, lists, default) do
    times = (default ++ Enum.flat_map(lists, & &1.times)) |> Enum.uniq()

    for day <- days,
        time <- times,
        due = Local.at_time(local, day, time),
        time in in_force(lists, due, default),
        do: {day, time, due}
  end

  defp in_force(lists, due, default) do
    lists
    |> Enum.filter(&(DateTime.compare(&1.from_at, due) != :gt))
    |> List.last()
    |> case do
      nil -> default
      list -> list.times
    end
  end

  # A one-off is owed once added, on its day, under its own label.
  defp one_offs(local, days, once) do
    for o <- once,
        o.day in days,
        do: {o.day, Local.once_label(o.time), Local.at_time(local, o.day, o.time)}
  end

  # Under way, or the reason the miss is recorded with (sunna/free_time#3).
  defp under_way(resident_id, day, slot, due, now) do
    cond do
      held?(resident_id, day, slot) ->
        :under_way

      wake = own_wake(resident_id, day, slot) ->
        if is_nil(wake.failed_at) and DateTime.diff(now, wake.read_at, :second) < @read_bound,
          do: :under_way,
          else: :cut_off

      true ->
        night(resident_id, day, slot, due, now)
    end
  end

  # sunna#66's lock, held by another tick running the slot.
  defp held?(resident_id, day, slot) do
    lock = {{:sunna_free_time_slot, resident_id, day, slot}, self()}

    if :global.set_lock(lock, [node()], 0) do
      :global.del_lock(lock, [node()])
      false
    else
      true
    end
  end

  # The slot's own wake: channel free_time, a `run` cause of this day and
  # label, delivered and read. A woken or retried run, another slot's or
  # another day's never matches; one never read proves nothing.
  defp own_wake(resident_id, day, slot),
    do:
      Scope.resident(resident_id, fn ->
        Store.wake_read_matching("free_time", %{"kind" => "run", "day" => day, "label" => slot})
      end)

  defp night(resident_id, day, slot, due, now) do
    # Oban's table has no tenant column; any scope reads it.
    jobs =
      Scope.resident(resident_id, fn ->
        Jobs.attempts(@night_worker, %{"resident_id" => resident_id, "day" => day, "slot" => slot})
      end)

    pass = night_pass_read(resident_id, day)

    cond do
      Enum.any?(jobs, &waiting?(&1, due, now)) -> :under_way
      Enum.any?(jobs, &moving?(&1, pass, now)) -> :under_way
      jobs != [] and pass != nil -> :after_passes
      true -> :never_began
    end
  end

  defp waiting?({state, _attempted}, due, now),
    do: state in @waiting and DateTime.diff(now, due, :second) < @waiting_bound

  # The last sign of progress: the later of when the job last started
  # (never when it was enqueued) and when the night's newest pass began.
  defp moving?({"executing", attempted}, pass, now) do
    case [attempted, pass] |> Enum.reject(&is_nil/1) |> Enum.max(DateTime, fn -> nil end) do
      nil -> false
      last -> DateTime.diff(now, last, :second) < @silence_bound
    end
  end

  defp moving?(_job, _pass, _now), do: false

  defp night_pass_read(resident_id, day) do
    case Scope.resident(resident_id, fn ->
           Store.wake_read_matching("night_pass", %{"day" => day})
         end) do
      %{read_at: at} -> at
      nil -> nil
    end
  end
end
