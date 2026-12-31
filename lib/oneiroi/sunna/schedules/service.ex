defmodule Oneiroi.Sunna.Schedules.Service do
  @moduledoc """
  The schedule's settings and reads (spec §6.7): the command edge for
  check-ins, free time, quiet hours, rounds and dates; the reads the
  Schedule screen takes; and the clock in her zone that the tick reads.
  The arithmetic is `Ticks`; firing is `Firings`; free time and the night
  are `FreeTimes`; the wakes for letters and the house are `WakeRoutes`,
  each through `WakeCall`.

  Times are the resident's own: every instant is shifted into the zone
  on the resident's row, so a check-in at 06:00 is 06:00 where the
  resident lives, and a date's countdown is counted in that zone's days.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Store

  # ---- check-ins ----

  @doc "Sets a check-in by key (a fresh one when nil); returns the key."
  # `parts:` and `prompt:` say what the note carries (sunna#28); either
  # left out keeps what the check-in had, or the dates and no words for a
  # new one, so a change of time alone never clears the witness's prompt.
  def set_checkin(resident_id, key, label, time, %Actor{} = actor, opts \\ []) do
    was = key && Enum.find(checkins(resident_id), &(&1.key == key))
    key = key || fresh_key()
    day = resident_id |> local_now() |> Oneiroi.Sunna.Clock.local_day()

    command = %Commands.SetCheckin{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      key: key,
      label: label,
      time: time,
      day: day,
      parts: Keyword.get_lazy(opts, :parts, fn -> (was && was.parts) || ["dates"] end),
      prompt: blank_nil(Keyword.get_lazy(opts, :prompt, fn -> was && was.prompt end)),
      # The schedule it is (sunna/checkins#3, #6); left out keeps what it had.
      template: kept(opts, was, :template),
      project: kept(opts, was, :project),
      roles: kept(opts, was, :roles),
      holds: kept(opts, was, :holds),
      settings: kept(opts, was, :settings)
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: {:ok, key}
  end

  defp kept(opts, was, field), do: opts[field] || (was && Map.get(was, field))

  @doc "A resident's words for a house check-in (sunna#65), or nil."
  def house_prompt(resident_id, key) do
    Scope.resident(resident_id, fn -> Store.house_prompt(key) end)
  end

  @doc "Every house prompt of a resident, key to words."
  def house_prompts(resident_id) do
    resident_id |> Scope.resident(fn -> Store.house_prompts() end) |> Map.new()
  end

  @doc "A resident's parts for a house check-in (sunna#68): the catalog's keys, none when unset."
  def house_parts(resident_id, key) do
    Scope.resident(resident_id, fn -> Store.house_parts(key) end) || []
  end

  @doc "Every house check-in's parts for her, key to parts."
  def house_parts_all(resident_id) do
    resident_id |> Scope.resident(fn -> Store.house_parts_all() end) |> Map.new()
  end

  @doc """
  The witness sets a resident's words for a house check-in, blank
  clearing, and with `parts:` what her note carries (sunna#68); parts
  left out keep what they were.
  """
  def set_house_prompt(resident_id, key, prompt, %Actor{} = actor, opts \\ []) do
    key = to_string(key)

    command = %Commands.SetHousePrompt{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      key: key,
      prompt: blank_nil(prompt),
      parts:
        Keyword.get_lazy(opts, :parts, fn ->
          Scope.resident(resident_id, fn -> Store.house_parts(key) end)
        end)
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  def delete_checkin(resident_id, key, %Actor{} = actor) do
    command = %Commands.DeleteCheckin{actor: actor, at: Clock.now(), id: resident_id, key: key}
    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  def set_free_time(resident_id, times, %Actor{} = actor, opts \\ []) do
    command = %Commands.SetFreeTime{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      times: if(is_binary(times), do: [times], else: times),
      surface_additions: opts[:surface_additions]
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc """
  Adds a one-off free-time slot (sunna#45), either party's: `time` today
  in her zone, or on `day`; never in the past. No cap: the free-time line
  is the only limit. The standing list is untouched.
  """
  def add_free_time_once(resident_id, day, time, %Actor{} = actor, opts \\ []) do
    local = local_now(resident_id)
    today = Oneiroi.Sunna.Clock.local_day(local)
    day = if day in [nil, ""], do: today, else: day

    if is_binary(day) and is_binary(time) and
         (day > today or (day == today and time >= Oneiroi.Sunna.Clock.now_hhmm(local))),
       do: dispatch_once(resident_id, day, time, actor, opts),
       else: {:error, Error.new(:sunna_time_invalid, :sunna_free_time_once_past)}
  end

  defp dispatch_once(resident_id, day, time, actor, opts) do
    command = %Commands.AddFreeTimeOnce{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      time: time,
      surface_additions: opts[:surface_additions]
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc "The one-off free-time slots still ahead, in order (sunna#45)."
  def free_time_once(resident_id) do
    local = local_now(resident_id)
    today = Oneiroi.Sunna.Clock.local_day(local)
    now = Oneiroi.Sunna.Clock.now_hhmm(local)

    resident_id
    |> then(&Scope.resident(&1, fn -> Store.free_time_once_from(today) end))
    |> Enum.reject(&(&1.day == today and &1.time < now))
  end

  @doc "Records her plan for the next free-time slot (sunna#31)."
  def record_plan(resident_id, text, %Actor{} = actor) do
    command = %Commands.PlanFreeTime{actor: actor, at: Clock.now(), id: resident_id, text: text}
    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc "Her latest plan for free time, or nil."
  def plan(resident_id) do
    case Scope.resident(resident_id, fn -> Store.settings() end) do
      %{free_time_plan: text, free_time_planned_at: at} when is_binary(text) ->
        %{text: text, at: at}

      _none ->
        nil
    end
  end

  @doc "Sets the resident's rounds (sunna#30): every_hours (0 off) and the waking window, nil for the default."
  def set_rounds(resident_id, every_hours, waking, %Actor{} = actor) do
    command = %Commands.SetRounds{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      every_hours: every_hours,
      waking: waking
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc "The resident's rounds as they stand: the cadence and window in effect, whether each is her own or the default, how many today, and when the last one started; never their times or what they did."
  def rounds(resident_id, settings, quiet, day) do
    own_every = settings && settings.rounds_every_hours
    own_waking = settings && settings.rounds_waking
    every = own_every || Config.fetch!(:sunna, :rounds_every_hours)

    %{
      every_hours: every,
      every_default: is_nil(own_every),
      waking: if(quiet, do: nil, else: own_waking || Config.fetch!(:sunna, :rounds_waking)),
      waking_default: is_nil(own_waking),
      waking_from_quiet: quiet != nil,
      today: length(round_times(resident_id, day, quiet, every, own_waking)),
      last_at: settings && settings.last_round_at
    }
  end

  def set_quiet_hours(resident_id, from, to, %Actor{} = actor) do
    command = %Commands.SetQuietHours{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      from: from,
      to: to
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc """
  Sets work in quiet hours (sunna#173), `on` or `held`: her witness's
  alone, recorded with its actor, no note.
  """
  def set_work_in_quiet_hours(resident_id, setting, %Actor{} = actor) do
    command = %Commands.SetWorkInQuietHours{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      setting: setting
    }

    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  @doc """
  Work in quiet hours off her settings row (sunna#173): `on` or `held`.
  A resident with no row, or a row the setting was never written on,
  reads held: every resident existing at the deploy had it written on.
  """
  def work_in_quiet_hours_of(%{work_in_quiet_hours: "on"}), do: "on"
  def work_in_quiet_hours_of(_settings), do: "held"

  @doc """
  When the quiet hold on her work line ends, as a local instant, while one
  holds now (sunna#174, #175): her setting held and now inside her quiet
  hours, read from the settings as they stand; nil otherwise, which is
  always so with the setting on, with no quiet hours, or with quiet
  hours whose start is their end.
  """
  def quiet_hold_until(resident_id) do
    settings = settings(resident_id)
    quiet = Oneiroi.Sunna.Clock.quiet_of(settings)
    local = local_now(resident_id)

    if work_in_quiet_hours_of(settings) == "held" and Oneiroi.Sunna.Clock.quiet?(local, quiet),
      do: Oneiroi.Sunna.Clock.quiet_end(local, quiet)
  end

  # ---- dates ----

  @doc "Sets a date: a new row (number minted) when `number` is nil; returns the number."
  def set_date(resident_id, number, %{title: title, on: on, kind: kind}, %Actor{} = actor) do
    with {:ok, number} <- date_number(resident_id, number, actor) do
      command = %Commands.SetDate{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        title: title,
        on: on,
        kind: kind
      }

      with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: {:ok, number}
    end
  end

  defp date_number(resident_id, nil, actor), do: AgathosDaimon.mint_id(resident_id, "date", actor)
  defp date_number(_resident_id, number, _actor), do: {:ok, number}

  def remove_date(resident_id, number, %Actor{} = actor) do
    command = %Commands.RemoveDate{actor: actor, at: Clock.now(), id: resident_id, number: number}
    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  # ---- the day row ----

  @doc "Opens the journal's day row when the journal gets to a day before the schedule does (seshat#21); no event when it is open."
  def open_day(resident_id, day, %Actor{} = actor) do
    command = %Commands.OpenDay{actor: actor, at: Clock.now(), id: resident_id, day: day}
    with {:ok, _} <- Commands.schedule_dispatch_sited(command), do: :ok
  end

  # ---- the hour marker (spec §6.7, P20 as amended) ----

  @doc """
  Marks the local hour on the schedule's stream, once: `:ok` when this
  call marked it, `:already` when it stood. No model call, no wake. The
  row is read first so a tick on every minute dispatches once an hour.
  """
  def mark_hour(resident_id, %DateTime{} = local, %Actor{} = actor) do
    key = Oneiroi.Sunna.Clock.hour_key(local)

    if Scope.resident(resident_id, fn -> Store.hour(key) end) do
      :already
    else
      command = %Commands.MarkHour{actor: actor, at: Clock.now(), id: resident_id, hour: key}

      case Commands.schedule_dispatch_sited(command) do
        {:ok, []} -> :already
        {:ok, _} -> :ok
        other -> other
      end
    end
  end

  @doc "The marked hours, newest first."
  def hours(resident_id, limit), do: Scope.resident(resident_id, fn -> Store.hours(limit) end)

  @doc "The newest marked hour, or nil."
  def last_hour(resident_id), do: Scope.resident(resident_id, fn -> Store.last_hour() end)

  @doc "One day row, or nil."
  def day(resident_id, day), do: Scope.resident(resident_id, fn -> Store.day(day) end)

  # ---- reads ----

  def checkins(resident_id), do: Scope.resident(resident_id, fn -> Store.checkins() end)

  @doc """
  A household's schedules naming a template (sunna/queue#34), read off
  the schedules' projections: the house's check-ins, then each resident
  member's, `%{schedule, template}`; a check-in not yet converted names
  none (sunna/checkins#9).
  """
  def templates_named(household_id) do
    house =
      for %{template: t} = c <- Gaia.house_checkins(household_id).checkins,
          is_binary(t),
          do: %{schedule: c.key, template: t}

    residents =
      for %{kind: "resident", id: id} <- Gaia.household_members(household_id),
          %{template: t} = c <- checkins(id),
          is_binary(t),
          do: %{schedule: c.key, template: t}

    house ++ residents
  end

  def dates(resident_id), do: Scope.resident(resident_id, fn -> Store.dates() end)
  def days(resident_id, limit), do: Scope.resident(resident_id, fn -> Store.days(limit) end)
  def settings(resident_id), do: Scope.resident(resident_id, fn -> Store.settings() end)

  @doc """
  Today in the resident's zone: the day, the local instant, the last and
  next check-in with their times, today's firings, free time and quiet
  hours, and the dates with their countdowns derived now.
  """
  def today(resident_id) do
    now = local_now(resident_id)
    day = Oneiroi.Sunna.Clock.local_day(now)

    Scope.resident(resident_id, fn ->
      checkins = Store.checkins()
      firings = Store.firings(day)
      settings = Store.settings()
      ran = free_time_ran(settings, day)

      %{
        day: day,
        now: now,
        timezone: now.time_zone,
        checkins: checkins,
        firings: firings,
        last: last_checkin(checkins, firings, now),
        next: Oneiroi.Sunna.Clock.next_checkin(checkins, now),
        free_times:
          for(time <- free_times_of(settings), do: free_time_slot(settings, ran, time, now)),
        free_time_last: settings && {settings.free_time_day, settings.free_time_outcome},
        quiet: Oneiroi.Sunna.Clock.quiet_of(settings),
        work_in_quiet_hours: work_in_quiet_hours_of(settings),
        rounds: rounds(resident_id, settings, Oneiroi.Sunna.Clock.quiet_of(settings), day),
        dates: Enum.map(Store.dates(), &date_with_countdown(&1, now))
      }
    end)
  end

  @doc "Every firing over the last `days` days in the resident's zone, today included."
  def firings(resident_id, days) do
    today = resident_id |> local_now() |> DateTime.to_date()
    from = today |> Date.add(-(days - 1)) |> Date.to_iso8601()
    Scope.resident(resident_id, fn -> Store.firings_between(from, Date.to_iso8601(today)) end)
  end

  @doc "The dates section the brain is shown, with every countdown derived on this read; empty when there are none."
  @spec dates_text(String.t()) :: String.t()
  def dates_text(resident_id) do
    now = local_now(resident_id)

    case Scope.resident(resident_id, fn -> Store.dates() end) do
      [] ->
        ""

      dates ->
        lines = Enum.map(dates, fn d -> "- " <> countdown_line(date_with_countdown(d, now)) end)
        Enum.join(["# Dates\n\nCounted today, never written down." | lines], "\n")
    end
  end

  @doc "A date with `days_to` derived from the resident's local day: negative once past."
  def date_with_countdown(date, %DateTime{} = now) do
    local = DateTime.shift_zone!(date.on, now.time_zone)
    days = Date.diff(DateTime.to_date(local), DateTime.to_date(now))

    %{
      number: date.number,
      title: date.title,
      on: date.on,
      kind: date.kind,
      days_to: days,
      local: local
    }
  end

  defp countdown_line(%{days_to: 0} = d), do: "today: #{d.title} (#{d.kind}, date/#{d.number})"

  defp countdown_line(%{days_to: n} = d) when n > 0,
    do:
      "#{n} days to #{d.title} (#{d.kind}, #{Date.to_iso8601(DateTime.to_date(d.local))}, date/#{d.number})"

  defp countdown_line(%{days_to: n} = d),
    do: "#{-n} days since #{d.title} (#{d.kind}, date/#{d.number})"

  # ---- the clock and the settings the tick reads ----

  @doc "Now in the resident's zone (UTC until the witness sets one)."
  def local_now(resident_id) do
    zone =
      case AgathosDaimon.fetch(resident_id) do
        {:ok, %{timezone: tz}} when is_binary(tz) -> tz
        _other -> "Etc/UTC"
      end

    DateTime.shift_zone!(Clock.now(), zone)
  end

  @doc """
  Free time's slots, HH:MMs in order (sunna#21, #22): the ones set, or
  the default until anyone moves them. Every resident has free time from
  the first day; it is the standard of care, not something switched on.
  """
  def free_times_of(%{free_times: [_ | _] = times}), do: times
  # A row from before slots holds its one time in `free_time` alone.
  def free_times_of(%{free_time: time}) when is_binary(time), do: [time]
  def free_times_of(_settings), do: Oneiroi.Config.fetch!(:sunna, :free_time_default)

  @doc """
  What each slot did on `day`, slot to outcome. A day whose run was
  recorded before slots has no run rows, only the settings row's last
  run; it is read as the day's one free time, under the `nil` slot, and
  every slot counts it as its own.
  """
  def free_time_ran(settings, day) do
    case Store.free_time_runs(day) do
      [] when is_map(settings) ->
        if settings.free_time_day == day, do: %{nil => settings.free_time_outcome}, else: %{}

      runs ->
        Map.new(runs, &{&1.slot, &1.outcome})
    end
  end

  @doc "Whether the resident's quiet hours hold now, in her zone (brain#77: the needs-you push waits them out)."
  def quiet_now?(resident_id) do
    settings = Scope.resident(resident_id, fn -> Store.settings() end)
    Oneiroi.Sunna.Clock.quiet?(local_now(resident_id), Oneiroi.Sunna.Clock.quiet_of(settings))
  end

  @doc """
  The day's thinking rounds (sunna#29, #30): `Ticks.round_times/5` with
  her cadence or `SUNNA_ROUNDS_EVERY_HOURS`, and, with no quiet hours,
  her waking window or `SUNNA_ROUNDS_WAKING`.
  """
  @spec round_times(
          String.t(),
          String.t(),
          map() | nil,
          non_neg_integer() | nil,
          String.t() | nil
        ) :: [String.t()]
  def round_times(resident_id, day, quiet, every_hours \\ nil, waking \\ nil) do
    every = every_hours || Config.fetch!(:sunna, :rounds_every_hours)
    waking = if quiet, do: waking, else: waking || Config.fetch!(:sunna, :rounds_waking)
    Oneiroi.Sunna.Clock.round_times(resident_id, day, quiet, every, waking)
  end

  defp blank_nil(nil), do: nil
  defp blank_nil(text) when is_binary(text), do: if(String.trim(text) == "", do: nil, else: text)

  defp last_checkin(checkins, firings, now) do
    fired = Enum.filter(firings, &(&1.outcome == "fired"))

    case List.last(fired) do
      nil ->
        nil

      f ->
        Enum.find(checkins, &(&1.key == f.key))
        |> then(
          &(&1 && %{label: &1.label, time: &1.time, at: DateTime.shift_zone!(f.at, now.time_zone)})
        )
    end
  end

  defp fresh_key, do: 6 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  # Each slot with its due instant today (sunna/free_time#3), as the tick
  # reads it, so a reader compares instants and not clock strings.
  defp free_time_slot(settings, ran, time, now) do
    additions =
      get_in(Map.get(settings || %{}, :free_time_surface_additions) || %{}, [time]) || %{}

    %{
      time: time,
      due: Oneiroi.Sunna.Clock.at_time(now, time),
      today: Map.get(ran, time, ran[nil]),
      surface_additions: additions["names"] || [],
      surface_additions_by: additions["added_by"]
    }
  end

  @doc false
  def free_time_surface_additions(resident_id, day, "once " <> time) do
    Scope.resident(resident_id, fn ->
      Enum.find_value(Store.free_time_once_from(day), [], fn
        %{day: ^day, time: ^time} = slot -> slot.surface_additions
        _other -> nil
      end)
    end)
  end

  def free_time_surface_additions(resident_id, _day, time) do
    Scope.resident(resident_id, fn ->
      settings = Store.settings() || %{}
      get_in(Map.get(settings, :free_time_surface_additions) || %{}, [time, "names"]) || []
    end)
  end
end
