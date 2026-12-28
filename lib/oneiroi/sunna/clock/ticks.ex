defmodule Oneiroi.Sunna.Clock.Ticks do
  @moduledoc """
  The schedule's local-time arithmetic (spec §6.7), pure: the tick, the
  calendar and the screen share it. Every function takes the local
  instant, the settings and the bounds it needs as arguments; reading the
  clock, the resident's zone and the settings is `Oneiroi.Sunna.Schedules.Service`'.
  """

  @doc "The ISO date of a local instant."
  def local_day(%DateTime{} = local), do: local |> DateTime.to_date() |> Date.to_iso8601()

  @doc "The instant a `HH:MM` falls on `day` in the local zone."
  def at_time(%DateTime{} = local, "" <> time),
    do: on_day(DateTime.to_date(local), local.time_zone, time)

  @doc "The instant a `HH:MM` falls on the ISO `day` in the local zone, as `at_time/2` reads it."
  def at_time(%DateTime{} = local, "" <> day, "" <> time),
    do: on_day(Date.from_iso8601!(day), local.time_zone, time)

  defp on_day(%Date{} = date, zone, time) do
    [h, m] = time |> String.split(":") |> Enum.map(&String.to_integer/1)
    {:ok, naive} = NaiveDateTime.new(date, Time.new!(h, m, 0))

    case DateTime.from_naive(naive, zone) do
      {:ok, at} -> at
      {:ambiguous, first, _second} -> first
      {:gap, _before, after_gap} -> after_gap
    end
  end

  @doc "A local instant's `HH:MM`."
  def now_hhmm(local), do: local |> DateTime.to_time() |> Time.to_string() |> String.slice(0, 5)

  @doc "The run label a one-off slot records under (sunna#45), apart from the standing slots'."
  def once_label(time), do: "once " <> time

  @doc "Whether a run's label is a standing slot's (or a day's from before slots)."
  def standing?(slot), do: is_nil(slot) or Regex.match?(~r/\A\d\d:\d\d\z/, slot)

  @doc "The local hour's key, `YYYY-MM-DDTHH`."
  def hour_key(%DateTime{} = local),
    do: local |> DateTime.to_iso8601() |> String.slice(0, 13)

  @doc "Whether a local instant falls inside quiet hours, which may cross midnight."
  def quiet?(_local, nil), do: false

  def quiet?(%DateTime{} = local, %{from: from, to: to}) do
    t = Time.to_string(DateTime.to_time(local)) |> String.slice(0, 5)
    if from <= to, do: t >= from and t < to, else: t >= from or t < to
  end

  @doc "When quiet hours end, from a local instant inside them: on the next local day, by the calendar, when they cross midnight."
  def quiet_end(%DateTime{} = local, %{from: from, to: to}) do
    today_end = at_time(local, to)

    # The next calendar day, never 24 hours on: across a clock change the
    # two differ, and 23:20 plus a day of seconds lands two days on.
    if from <= to or DateTime.compare(local, today_end) == :lt,
      do: today_end,
      else: on_day(Date.add(DateTime.to_date(local), 1), local.time_zone, to)
  end

  @doc "Quiet hours off a settings row, `%{from, to}`, or nil when unset."
  def quiet_of(%{quiet_from: from, quiet_to: to}) when is_binary(from) and is_binary(to),
    do: %{from: from, to: to}

  def quiet_of(_), do: nil

  @doc """
  What the tick does with a check-in now: :fire, :miss, {:defer, until},
  or :wait. `late` is the late window in seconds (sunna#16).
  """
  def due(checkin, %DateTime{} = local, quiet, outcome, late) do
    case outcome do
      nil ->
        due_now(checkin, local, quiet, late)

      {reason, until} when reason in [:deferred, :quiet] ->
        cond do
          DateTime.compare(local, until) == :lt -> :wait
          quiet?(local, quiet) -> {:defer, quiet_end(local, quiet)}
          true -> :fire
        end

      _final ->
        :wait
    end
  end

  defp due_now(checkin, local, quiet, late) do
    day = local_day(local)
    scheduled = at_time(local, checkin.time)

    cond do
      checkin.changed_day == day and DateTime.compare(checkin.set_at, scheduled) == :gt ->
        :wait

      DateTime.compare(local, scheduled) == :lt ->
        :wait

      DateTime.diff(local, scheduled, :second) > late ->
        :miss

      quiet?(local, quiet) ->
        {:defer, quiet_end(local, quiet)}

      true ->
        :fire
    end
  end

  @doc "The next check-in after a local instant: today's, or tomorrow's first; nil when none is set."
  def next_checkin(checkins, now) do
    t = now |> DateTime.to_time() |> Time.to_string() |> String.slice(0, 5)

    case Enum.find(checkins, &(&1.time > t)) do
      nil ->
        List.first(checkins) &&
          %{label: hd(checkins).label, time: hd(checkins).time, tomorrow: true}

      c ->
        %{label: c.label, time: c.time, tomorrow: false}
    end
  end

  @doc """
  The day's thinking rounds (sunna#29), HH:MM: the waking hours (the day
  outside `quiet`, or the `waking` window `HH:MM-HH:MM` when there are no
  quiet hours) cut into windows `every_hours` long, the last one shorter
  if the hours do not divide, and one round at a minute drawn inside
  each. The draw is a hash of the resident, the day and the window, so a
  day draws the same times across restarts with nothing stored.
  """
  @spec round_times(String.t(), String.t(), map() | nil, non_neg_integer(), String.t() | nil) ::
          [String.t()]
  def round_times(resident_id, day, quiet, every_hours, waking) do
    every = every_hours * 60
    {from, length} = waking(quiet, waking)

    if every <= 0 or length <= 0 do
      []
    else
      for {start, n} <- 0..(length - 1)//every |> Enum.with_index() do
        span = min(every, length - start)
        hhmm(rem(from + start + :erlang.phash2({resident_id, day, n}, span), 1440))
      end
      |> Enum.sort()
    end
  end

  # Waking hours as a start minute and a length: the quiet hours' end to
  # their start, crossing midnight as they do.
  defp waking(%{from: quiet_from, to: quiet_to}, _own) do
    start = minutes(quiet_to)
    {start, Integer.mod(minutes(quiet_from) - start, 1440)}
  end

  defp waking(nil, own) do
    [from, to] = String.split(own, "-")
    start = minutes(from)
    {start, Integer.mod(minutes(to) - start, 1440)}
  end

  defp minutes(hhmm) do
    [h, m] = hhmm |> String.trim() |> String.split(":")
    String.to_integer(h) * 60 + String.to_integer(m)
  end

  defp hhmm(minute),
    do:
      String.pad_leading("#{div(minute, 60)}", 2, "0") <>
        ":" <> String.pad_leading("#{rem(minute, 60)}", 2, "0")
end
