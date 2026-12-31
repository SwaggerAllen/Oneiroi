defmodule Oneiroi.Sunna.Schedules.Schedule do
  @moduledoc """
  The schedule aggregate on `schedule-<resident_id>` (spec §6.7). Pure:
  the day, the instant and the number arrive on the command; the tick
  decides what is due and this aggregate decides what has already
  happened, so a check-in fires once a day whatever restarts.
  """

  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Schedules.Parts

  defstruct [
    :id,
    checkins: %{},
    cutover: nil,
    # Whether its check-ins were made schedules (sunna/checkins#9).
    converted: false,
    claimed: %{},
    settled: MapSet.new(),
    free_times: nil,
    # Every list she has had, newest first, each with the instant it came
    # into force (sunna/free_time#3): which slots were owed when.
    free_time_lists: [],
    free_time_surface_additions: %{},
    free_time_days: %{},
    # The slots recorded missed, {day, slot} (sunna/free_time#3).
    free_time_missed: MapSet.new(),
    free_time_once: MapSet.new(),
    quiet: nil,
    work_in_quiet_hours: nil,
    dates: %{},
    days: MapSet.new(),
    hours: MapSet.new(),
    letters_woken: MapSet.new(),
    batches_woken: MapSet.new(),
    # A letter wake's failures (sunna/wakes#4): each letter's count, the
    # instant a retried one is due again, and the failed wakes recorded.
    letter_failures: %{},
    letters_due: %{},
    letter_wakes_failed: MapSet.new(),
    wakes: MapSet.new(),
    wakes_read: MapSet.new(),
    letter_wakes: [],
    rounds: MapSet.new(),
    rounds_recorded: MapSet.new(),
    round_settings: {nil, nil}
  ]

  @hour ~r/\A\d{4}-\d{2}-\d{2}T([01]\d|2[0-3])\z/

  @time ~r/\A([01]\d|2[0-3]):[0-5]\d\z/
  # Work in quiet hours' two settings (sunna#173).
  @work_in_quiet_hours ~w(on held)
  @date_kinds ~w(deadline anniversary window recurring)
  @label_limit 60
  # A bound (sunna#22): free time is one to this many slots a day, so a
  # list cannot grow into a resident who is never not on her own time.
  @free_time_slots 4

  @doc "The kinds a date takes (spec §6.7)."
  @spec date_kinds() :: [String.t()]
  def date_kinds, do: @date_kinds

  @doc "Whether a time of day is well formed: `HH:MM`."
  @spec time_ok?(term()) :: boolean()
  def time_ok?(time), do: is_binary(time) and Regex.match?(@time, time)

  # ---- check-ins ----

  def execute(%{cutover: nil}, %Commands.CutOverCheckins{} = c),
    do: %Events.CheckinsCutOver{id: c.id, at: c.at, actor: c.actor}

  def execute(_, %Commands.CutOverCheckins{}), do: []

  # Once per stream (sunna/checkins#9): every key without a template
  # gets what the command says it is made with; a key the command does
  # not name, or one that names a template already, is left as it is.
  def execute(%{converted: true}, %Commands.ConvertCheckins{}), do: []

  def execute(%__MODULE__{checkins: checkins}, %Commands.ConvertCheckins{} = c) do
    schedules =
      for s <- List.wrap(c.schedules),
          key = s[:key] || s["key"],
          match?(%{template: nil}, Map.get(checkins, key)),
          do: s

    %Events.CheckinsConverted{actor: c.actor, at: c.at, id: c.id, schedules: schedules}
  end

  # Her words for a house check-in (sunna#65): the witness's to set.
  def execute(%__MODULE__{}, %Commands.SetHousePrompt{actor: %{kind: k}}) when k != :witness,
    do: {:error, Error.new(:sunna_not_allowed, :sunna_house_prompt_party)}

  def execute(%__MODULE__{}, %Commands.SetHousePrompt{} = c) do
    if is_nil(c.parts) or parts_ok?(c.parts),
      do: %Events.HousePromptSet{
        actor: c.actor,
        at: c.at,
        id: c.id,
        key: c.key,
        prompt: c.prompt,
        parts: c.parts
      },
      else:
        {:error,
         Error.new(:sunna_parts_invalid, :sunna_house_prompt_parts_invalid, parts: Parts.keys())}
  end

  def execute(%__MODULE__{checkins: checkins}, %Commands.SetCheckin{} = c) do
    # A command that says nothing of its parts carries the dates, the
    # note every check-in had before sunna#28.
    c = %{c | parts: c.parts || ["dates"]}

    cond do
      not time_ok?(c.time) ->
        {:error, Error.new(:sunna_time_invalid, :sunna_checkin_time_invalid)}

      not label_ok?(c.label) ->
        {:error, Error.new(:sunna_label_invalid, :sunna_checkin_label_invalid)}

      not parts_ok?(c.parts) ->
        {:error,
         Error.new(:sunna_parts_invalid, :sunna_checkin_parts_invalid, parts: Parts.keys())}

      not holds_ok?(c.holds) ->
        {:error, Error.new(:sunna_schedule_holds_invalid, :sunna_schedule_holds_invalid)}

      not Map.has_key?(checkins, c.key) ->
        %Events.CheckinSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          label: c.label,
          time: c.time,
          day: c.day,
          parts: c.parts,
          prompt: c.prompt,
          template: c.template,
          project: c.project,
          roles: c.roles,
          holds: c.holds,
          settings: c.settings
        }

      same_checkin?(checkins[c.key], c) ->
        []

      true ->
        %Events.CheckinChanged{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          label: c.label,
          time: c.time,
          day: c.day,
          parts: c.parts,
          prompt: c.prompt,
          template: c.template,
          project: c.project,
          roles: c.roles,
          holds: c.holds,
          settings: c.settings
        }
    end
  end

  def execute(%__MODULE__{checkins: checkins}, %Commands.DeleteCheckin{} = c) do
    if Map.has_key?(checkins, c.key),
      do: %Events.CheckinDeleted{actor: c.actor, at: c.at, id: c.id, key: c.key},
      else: {:error, Error.new(:sunna_no_such_checkin, :sunna_checkin_delete_absent, key: c.key)}
  end

  # Once a day: a second fire or a miss after a fire is no event, a
  # deferred wake fires at its end, and the first firing of a day opens
  # the day (the journal's row). The first version returned no event for
  # every recorded outcome, deferral included, so a check-in inside quiet
  # hours was deferred and then never woke; the test for quiet hours
  # found it.
  def execute(%__MODULE__{} = s, %Commands.FireCheckin{} = c) do
    case guarded(s, c) do
      :no_such_checkin ->
        {:error, Error.new(:sunna_no_such_checkin, :sunna_checkin_fire_absent, key: c.key)}

      nil ->
        fire(s, c)

      {:deferred, _until} ->
        fire(s, c)

      _already ->
        []
    end
  end

  def execute(%__MODULE__{} = s, %Commands.MissCheckin{} = c) do
    case guarded(s, c) do
      :no_such_checkin ->
        {:error, Error.new(:sunna_no_such_checkin, :sunna_checkin_miss_absent, key: c.key)}

      nil ->
        %Events.CheckinMissed{
          snapshot: c.snapshot,
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          day: c.day
        }

      _already ->
        []
    end
  end

  def execute(%__MODULE__{} = s, %Commands.DeferWake{} = c) do
    case guarded(s, c) do
      :no_such_checkin ->
        {:error, Error.new(:sunna_no_such_checkin, :sunna_checkin_defer_absent, key: c.key)}

      outcome when is_nil(outcome) or elem(outcome, 0) == :deferred ->
        if is_nil(outcome) or extend_deferral?(outcome, c) do
          %Events.WakeDeferred{
            reason: c.reason,
            actor: c.actor,
            at: c.at,
            id: c.id,
            key: c.key,
            day: c.day,
            until: c.until
          }
        else
          []
        end

      _already ->
        []
    end
  end

  # ---- the day row ----

  # The hour marker (P20 as amended): once per local hour, and never a
  # wake.
  def execute(%__MODULE__{hours: hours}, %Commands.MarkHour{} = c) do
    cond do
      not (is_binary(c.hour) and Regex.match?(@hour, c.hour)) ->
        {:error, Error.new(:sunna_hour_invalid, :sunna_hour_marker_invalid)}

      MapSet.member?(hours, c.hour) ->
        []

      true ->
        %Events.HourMarked{actor: c.actor, at: c.at, id: c.id, hour: c.hour}
    end
  end

  # A letter's wake (sunna#24): each letter wakes the chat once, and at
  # most `limit` wakes in the hour before the command's instant; a letter
  # held back by the bound is taken by a later tick.
  # The wake log (sunna#71): a manifest once per wake id; its read mark
  # once, and only for a wake manifested and delivered.
  @wake_channels ~w(turn mention checkin letter free_time digest night_pass work question)

  def execute(%__MODULE__{wakes: wakes}, %Commands.ManifestWake{} = c) do
    cond do
      MapSet.member?(wakes, c.wake_id) ->
        []

      not (is_binary(c.wake_id) and c.channel in @wake_channels and is_list(c.causes)) ->
        {:error, Error.new(:sunna_wake_invalid, :sunna_wake_manifest_shape)}

      true ->
        %Events.WakeManifested{
          actor: c.actor,
          at: c.at,
          id: c.id,
          wake_id: c.wake_id,
          channel: c.channel,
          causes: c.causes,
          household_id: c.household_id,
          delivered: c.delivered != false
        }
    end
  end

  # A letter wake whose turn crashed or never ran (sunna/wakes#4), once a
  # wake: each letter it took counts a failure; one with a retry left is
  # no longer woken, due again after its wait, and the rest stay woken.
  def execute(%__MODULE__{} = s, %Commands.FailLettersWake{} = c) do
    numbers =
      c.numbers |> List.wrap() |> Enum.filter(&MapSet.member?(s.letters_woken, &1)) |> Enum.sort()

    delays = List.wrap(c.delays)

    cond do
      numbers == [] ->
        []

      is_binary(c.wake_id) and MapSet.member?(s.letter_wakes_failed, c.wake_id) ->
        []

      true ->
        failures = Map.new(numbers, &{&1, Map.get(s.letter_failures, &1, 0) + 1})
        retried = Enum.filter(numbers, &(failures[&1] <= length(delays)))

        delay =
          retried |> Enum.map(&Enum.at(delays, failures[&1] - 1)) |> Enum.max(fn -> 0 end)

        %Events.LettersWakeFailed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          wake_id: c.wake_id,
          numbers: numbers,
          retried: retried,
          delay: delay
        }
    end
  end

  # A manifested wake's failure (sunna/wake#3), recorded as it is told.
  def execute(%__MODULE__{} = s, %Commands.FailWake{} = c) do
    if MapSet.member?(s.wakes, c.wake_id),
      do: %Events.WakeFailed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        wake_id: c.wake_id,
        kind: c.kind,
        reason: c.reason
      },
      else: []
  end

  def execute(%__MODULE__{} = s, %Commands.ReadWake{} = c) do
    if MapSet.member?(s.wakes, c.wake_id) and not MapSet.member?(s.wakes_read, c.wake_id),
      do: %Events.WakeRead{actor: c.actor, at: c.at, id: c.id, wake_id: c.wake_id},
      else: []
  end

  # The one evaluation a tick (sunna#168): the letters today's rule
  # wakes, and her work runs' held letters joining them when their batch
  # is due or another letter is there to carry them. The guards then
  # apply to the combined set: spacing to all of it, and the hourly
  # bound to it as capped once a held letter is in it, since a work run
  # is another of her conversations. A deferral reserves nothing.
  def execute(%__MODULE__{} = s, %Commands.WakeForLetters{} = c) do
    fresh = c.numbers |> Enum.reject(&taken?(s, &1, c.at)) |> Enum.sort()
    batch = batch(s, c, fresh)
    numbers = Enum.sort(fresh ++ batch)
    capped = c.capped != false or batch != []
    hour_ago = DateTime.add(c.at, -3600, :second)
    recent = Enum.count(s.letter_wakes, &(DateTime.compare(&1, hour_ago) == :gt))
    name = List.last(batch)

    cond do
      numbers == [] ->
        []

      name != nil and MapSet.member?(s.batches_woken, name) ->
        []

      too_soon?(s, c) ->
        []

      capped and recent >= c.limit ->
        held(s, c, numbers)

      true ->
        %Events.LettersWoke{actor: c.actor, at: c.at, id: c.id, numbers: numbers, batch: name}
    end
  end

  def execute(%__MODULE__{days: days}, %Commands.OpenDay{} = c) do
    cond do
      not day_ok?(c.day) ->
        {:error, Error.new(:sunna_day_invalid, :sunna_day_open_invalid, day: inspect(c.day))}

      MapSet.member?(days, c.day) ->
        []

      true ->
        %Events.DayOpened{actor: c.actor, at: c.at, id: c.id, day: c.day}
    end
  end

  # ---- free time ----

  # A one-off slot (sunna#45): a real day and a time, once each; no cap,
  # the free-time line the only limit.
  def execute(%__MODULE__{free_time_once: once}, %Commands.AddFreeTimeOnce{} = c) do
    cond do
      not time_ok?(c.time) or not day_ok?(c.day) or not surface_labels?(c.surface_additions || []) ->
        {:error, Error.new(:sunna_time_invalid, :sunna_free_time_once_invalid)}

      MapSet.member?(once, {c.day, c.time}) ->
        []

      true ->
        %Events.FreeTimeOnceAdded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          time: c.time,
          surface_additions: c.surface_additions
        }
    end
  end

  def execute(%__MODULE__{free_times: current} = state, %Commands.SetFreeTime{} = c) do
    times = List.wrap(c.times)
    additions = free_time_additions(state, c, times)

    cond do
      # Free time moves and is never removed (sunna#21): at least one slot.
      times == [] ->
        {:error, Error.new(:sunna_free_time_required, :sunna_free_time_removed)}

      not Enum.all?(times, &time_ok?/1) ->
        {:error, Error.new(:sunna_time_invalid, :sunna_free_time_time_invalid)}

      invalid_free_time_count?(times) ->
        {:error,
         Error.new(:sunna_free_time_invalid, :sunna_free_time_slots_invalid,
           slots: length(times),
           bound: @free_time_slots
         )}

      additions == :invalid ->
        {:error, Error.new(:sunna_free_time_invalid, :sunna_free_time_surface_additions_invalid)}

      unchanged_free_time?(state, current, times, additions) ->
        []

      true ->
        %Events.FreeTimeScheduled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          times: Enum.sort(times),
          surface_additions: additions
        }
    end
  end

  # A round runs once: claiming it again is no event (sunna#29).
  def execute(%__MODULE__{rounds: rounds}, %Commands.StartRound{} = c) do
    if MapSet.member?(rounds, {c.day, c.slot}),
      do: [],
      else: %Events.RoundStarted{actor: c.actor, at: c.at, id: c.id, day: c.day, slot: c.slot}
  end

  # Once a round (sunna#39), and only a claimed one.
  def execute(%__MODULE__{rounds: rounds, rounds_recorded: recorded}, %Commands.RecordRound{} = c) do
    cond do
      not MapSet.member?(rounds, {c.day, c.slot}) or MapSet.member?(recorded, {c.day, c.slot}) ->
        []

      is_nil(c.reason) ->
        %Events.RoundRan{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          slot: c.slot,
          session_key: c.session_key
        }

      true ->
        %Events.RoundFailed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          slot: c.slot,
          session_key: c.session_key,
          reason: c.reason
        }
    end
  end

  def execute(%__MODULE__{free_time_days: days}, %Commands.RecordFreeTime{} = c) do
    cond do
      # A day recorded before slots (a version 1 event, `:all`) had its
      # one free time, and runs no other. Otherwise the tick decides
      # whether a slot has run, by its instant (sunna#27); a run whose day
      # and slot an earlier run carries, after a change of zone, is
      # another slot and is recorded.
      # The same record again, at the same instant, is the same run.
      Map.has_key?(days, {c.day, :all}) or Map.get(days, {c.day, c.slot}) == c.at ->
        []

      is_binary(c.session_key) ->
        %Events.FreeTimeRan{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          slot: c.slot,
          session_key: c.session_key
        }

      true ->
        %Events.FreeTimeFailed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          slot: c.slot,
          reason: c.reason || "unknown"
        }
    end
  end

  # A slot rested under the floor (sunna#34): recorded once, as a run is.
  def execute(%__MODULE__{free_time_days: days}, %Commands.RestFreeTime{} = c) do
    if Map.has_key?(days, {c.day, :all}) or Map.get(days, {c.day, c.slot}) == c.at,
      do: [],
      else: %Events.FreeTimeRested{
        actor: c.actor,
        at: c.at,
        id: c.id,
        day: c.day,
        slot: c.slot,
        reason: c.reason
      }
  end

  # Slots lost (sunna/free_time#3): the tick offers its candidates and
  # this aggregate keeps the last word. A slot is recorded only if it was
  # owed by the list in force at its due instant (a one-off: once added),
  # and its day and label have no run and no miss, and its day no run from
  # before slots. The default list comes on the command, since no event
  # carries config; it answers only for instants before her first list.
  def execute(%__MODULE__{} = s, %Commands.RecordFreeTimeMissed{} = c) do
    {events, _seen} =
      Enum.reduce(List.wrap(c.misses), {[], MapSet.new()}, fn miss, {acc, seen} ->
        key = {miss.day, miss.slot}

        if MapSet.member?(seen, key) or not missable?(s, miss, c.default_times),
          do: {acc, seen},
          else: {[missed_event(c, miss) | acc], MapSet.put(seen, key)}
      end)

    Enum.reverse(events)
  end

  # ---- the plan for the next slot (sunna#31) ----

  def execute(%__MODULE__{}, %Commands.RecordPlanningTurn{} = c),
    do: %Events.PlanningTurnRan{
      actor: c.actor,
      at: c.at,
      id: c.id,
      session_key: c.session_key,
      cost_nanos: c.cost_nanos
    }

  def execute(%__MODULE__{}, %Commands.PlanFreeTime{} = c) do
    text = if is_binary(c.text), do: String.trim(c.text), else: ""

    if text != "" and String.length(text) <= 4_000,
      do: %Events.FreeTimePlanned{actor: c.actor, at: c.at, id: c.id, text: text},
      else: {:error, Error.new(:sunna_plan_invalid, :sunna_plan_text_invalid)}
  end

  # ---- rounds (sunna#30) ----

  def execute(%__MODULE__{round_settings: now}, %Commands.SetRounds{} = c) do
    cond do
      not (is_nil(c.every_hours) or (is_integer(c.every_hours) and c.every_hours in 0..24)) ->
        {:error, Error.new(:sunna_rounds_invalid, :sunna_rounds_every_invalid)}

      not (is_nil(c.waking) or window_ok?(c.waking)) ->
        {:error, Error.new(:sunna_rounds_invalid, :sunna_rounds_waking_invalid)}

      now == {c.every_hours, c.waking} ->
        []

      true ->
        %Events.RoundsSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          every_hours: c.every_hours,
          waking: c.waking
        }
    end
  end

  # ---- quiet hours, dates ----

  def execute(%__MODULE__{quiet: quiet}, %Commands.SetQuietHours{} = c) do
    cond do
      not ((is_nil(c.from) and is_nil(c.to)) or (time_ok?(c.from) and time_ok?(c.to))) ->
        {:error, Error.new(:sunna_time_invalid, :sunna_quiet_hours_time_invalid)}

      quiet == quiet_of(c) ->
        []

      true ->
        %Events.QuietHoursSet{actor: c.actor, at: c.at, id: c.id, from: c.from, to: c.to}
    end
  end

  # Work in quiet hours (sunna#173): her witness's alone, she included in
  # everyone else refused, and no note asked; the same setting again is
  # nothing.
  def execute(%__MODULE__{}, %Commands.SetWorkInQuietHours{actor: %{kind: k}})
      when k != :witness,
      do: {:error, Error.new(:sunna_work_quiet_witness_only, :sunna_work_quiet_party)}

  def execute(%__MODULE__{work_in_quiet_hours: now}, %Commands.SetWorkInQuietHours{} = c) do
    cond do
      c.setting not in @work_in_quiet_hours ->
        {:error, Error.new(:sunna_work_quiet_invalid, :sunna_work_quiet_setting_invalid)}

      now == c.setting ->
        []

      true ->
        %Events.WorkInQuietHoursSet{actor: c.actor, at: c.at, id: c.id, setting: c.setting}
    end
  end

  def execute(%__MODULE__{dates: dates}, %Commands.SetDate{} = c) do
    cond do
      not label_ok?(c.title) ->
        {:error, Error.new(:sunna_label_invalid, :sunna_date_title_invalid)}

      c.kind not in @date_kinds ->
        {:error, Error.new(:sunna_kind_invalid, :sunna_date_kind_invalid, kinds: @date_kinds)}

      not match?(%DateTime{}, c.on) ->
        {:error, Error.new(:sunna_time_invalid, :sunna_date_on_invalid)}

      not Map.has_key?(dates, c.number) ->
        %Events.DateSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          title: c.title,
          on: c.on,
          kind: c.kind
        }

      dates[c.number] == date_of(c) ->
        []

      true ->
        %Events.DateChanged{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          title: c.title,
          on: c.on,
          kind: c.kind
        }
    end
  end

  def execute(%__MODULE__{dates: dates}, %Commands.RemoveDate{} = c) do
    if Map.has_key?(dates, c.number),
      do: %Events.DateRemoved{actor: c.actor, at: c.at, id: c.id, number: c.number},
      else: {:error, Error.new(:sunna_no_such_date, :sunna_date_remove_absent, number: c.number)}
  end

  # ---- apply ----

  # The throttle (sunna#73; the witness, 2026-11-19: "having the first
  # wake fire immediately gives us fast reactions at low traffic"): a
  # letter wake within `spacing` seconds of the last waits for the next
  # tick past it, and the letters landing meanwhile go in that one wake.
  defp too_soon?(s, c) do
    spacing = c.spacing || 0
    since = DateTime.add(c.at, -spacing, :second)
    spacing > 0 and Enum.any?(s.letter_wakes, &(DateTime.compare(&1, since) == :gt))
  end

  # A letter already woken, or retried and not yet due again (sunna/wakes#4).
  defp taken?(s, number, at) do
    MapSet.member?(s.letters_woken, number) or
      case Map.get(s.letters_due, number) do
        %DateTime{} = due -> DateTime.compare(due, at) == :gt
        nil -> false
      end
  end

  # The held work letters that join this tick's set (sunna#168): every
  # one not yet woken, up to the highest held now, when the batch is due
  # (the line quiet, or the oldest held past the bound) or the set
  # already holds a letter to carry them; none otherwise.
  defp batch(s, c, fresh) do
    held =
      c.held
      |> List.wrap()
      |> Enum.reject(&taken?(s, &1.number, c.at))
      |> Enum.sort_by(& &1.number)

    oldest = held |> Enum.map(& &1.at) |> Enum.min(DateTime, fn -> nil end)

    due =
      held != [] and
        (c.quiet_line == true or
           DateTime.diff(c.at, oldest, :second) >= (c.bound || 0))

    if due or (held != [] and fresh != []), do: Enum.map(held, & &1.number), else: []
  end

  # Held by the hourly bound (sunna#72): recorded once for the letters it
  # holds, as a wake not delivered, so the log shows it waiting; the next
  # tick past the bound wakes her for them.
  defp held(s, c, fresh) do
    wake_id = "held-" <> Enum.map_join(fresh, "-", &Integer.to_string/1)

    if MapSet.member?(s.wakes, wake_id),
      do: [],
      else: %Events.WakeManifested{
        actor: c.actor,
        at: c.at,
        id: c.id,
        wake_id: wake_id,
        channel: "letter",
        causes: for(n <- fresh, do: %{"kind" => "letter", "number" => n}),
        household_id: nil,
        delivered: false
      }
  end

  def apply(%__MODULE__{} = s, %Events.HousePromptSet{}), do: s

  def apply(%__MODULE__{} = s, %Events.WakeManifested{} = e),
    do: %{s | id: e.id, wakes: MapSet.put(s.wakes, e.wake_id)}

  def apply(%__MODULE__{} = s, %Events.WakeRead{} = e),
    do: %{s | wakes_read: MapSet.put(s.wakes_read, e.wake_id)}

  def apply(%__MODULE__{} = s, %Events.WakeFailed{}), do: s

  def apply(%__MODULE__{} = s, %Events.CheckinSet{} = e),
    do: %{
      s
      | id: e.id,
        checkins:
          Map.put(s.checkins, e.key, %{
            label: e.label,
            time: e.time,
            parts: e.parts,
            prompt: e.prompt,
            changed_day: e.day,
            outcomes: %{},
            template: e.template,
            project: e.project,
            roles: e.roles,
            holds: e.holds,
            settings: e.settings
          })
    }

  def apply(%__MODULE__{} = s, %Events.CheckinChanged{} = e) do
    update_in(
      s.checkins[e.key],
      &(Map.merge(&1, %{
          outcomes: Map.reject(&1.outcomes, fn {_, v} -> match?({:deferred, _}, v) end),
          label: e.label,
          time: e.time,
          parts: e.parts,
          prompt: e.prompt,
          changed_day: e.day
        })
        |> schedule_fields(e))
    )
  end

  def apply(%__MODULE__{} = s, %Events.CheckinsConverted{} = e) do
    checkins =
      Enum.reduce(e.schedules || [], s.checkins, fn sched, acc ->
        key = sched[:key] || sched["key"]

        case acc do
          %{^key => c} -> Map.put(acc, key, schedule_fields(c, sched))
          _ -> acc
        end
      end)

    %{s | converted: true, checkins: checkins}
  end

  def apply(%__MODULE__{} = s, %Events.CheckinDeleted{} = e),
    do: %{s | checkins: Map.delete(s.checkins, e.key)}

  def apply(s, %Events.CheckinsCutOver{} = e), do: %{s | cutover: e.at}

  def apply(s, %Events.CheckinFired{} = e) do
    s = settle(s, e, :fired)
    if e.snapshot, do: %{s | claimed: Map.put(s.claimed, e.key, e)}, else: s
  end

  def apply(%__MODULE__{} = s, %Events.CheckinMissed{} = e),
    do: settle(s, e, :missed)

  def apply(%__MODULE__{} = s, %Events.WakeDeferred{} = e),
    do: put_outcome(s, e.key, e.day, {:deferred, e.until})

  def apply(%__MODULE__{} = s, %Events.DayOpened{} = e),
    do: %{s | id: e.id, days: MapSet.put(s.days, e.day)}

  def apply(%__MODULE__{} = s, %Events.HourMarked{} = e),
    do: %{s | id: e.id, hours: MapSet.put(s.hours, e.hour)}

  def apply(%__MODULE__{} = s, %Events.LettersWoke{} = e) do
    hour_ago = DateTime.add(e.at, -3600, :second)

    %{
      s
      | id: e.id,
        letters_woken: MapSet.union(s.letters_woken, MapSet.new(e.numbers)),
        batches_woken:
          if(is_integer(Map.get(e, :batch)),
            do: MapSet.put(s.batches_woken, e.batch),
            else: s.batches_woken
          ),
        letter_wakes: [
          e.at | Enum.filter(s.letter_wakes, &(DateTime.compare(&1, hour_ago) == :gt))
        ]
    }
  end

  # Its retried letters wait out their delay and then wake as any
  # waiting letter does, a held batch among them due again with them.
  def apply(%__MODULE__{} = s, %Events.LettersWakeFailed{} = e) do
    retried = MapSet.new(e.retried)
    due = DateTime.add(e.at, e.delay || 0, :second)

    %{
      s
      | id: e.id,
        letters_woken: MapSet.difference(s.letters_woken, retried),
        batches_woken: MapSet.difference(s.batches_woken, retried),
        letter_failures:
          Enum.reduce(e.numbers, s.letter_failures, &Map.update(&2, &1, 1, fn n -> n + 1 end)),
        letters_due: Map.merge(s.letters_due, Map.new(e.retried, &{&1, due})),
        letter_wakes_failed:
          if(is_binary(e.wake_id),
            do: MapSet.put(s.letter_wakes_failed, e.wake_id),
            else: s.letter_wakes_failed
          )
    }
  end

  def apply(%__MODULE__{} = s, %Events.FreeTimeScheduled{} = e) do
    times = e.times || List.wrap(e.time)

    %{
      s
      | id: e.id,
        free_times: times,
        free_time_lists: [{e.at, times} | s.free_time_lists],
        free_time_surface_additions: e.surface_additions || %{}
    }
  end

  def apply(%__MODULE__{} = s, %Events.FreeTimeMissed{} = e),
    do: %{s | id: e.id, free_time_missed: MapSet.put(s.free_time_missed, {e.day, e.slot})}

  def apply(%__MODULE__{} = s, %Events.RoundStarted{} = e),
    do: %{s | id: e.id, rounds: MapSet.put(s.rounds, {e.day, e.slot})}

  def apply(%__MODULE__{} = s, %Events.RoundRan{} = e),
    do: %{s | rounds_recorded: MapSet.put(s.rounds_recorded, {e.day, e.slot})}

  def apply(%__MODULE__{} = s, %Events.RoundFailed{} = e),
    do: %{s | rounds_recorded: MapSet.put(s.rounds_recorded, {e.day, e.slot})}

  def apply(%__MODULE__{} = s, %Events.FreeTimeRan{} = e),
    do: %{s | free_time_days: Map.put(s.free_time_days, {e.day, e.slot || :all}, e.at)}

  def apply(%__MODULE__{} = s, %Events.FreeTimeFailed{} = e),
    do: %{s | free_time_days: Map.put(s.free_time_days, {e.day, e.slot || :all}, e.at)}

  def apply(%__MODULE__{} = s, %Events.FreeTimeRested{} = e),
    do: %{s | free_time_days: Map.put(s.free_time_days, {e.day, e.slot}, e.at)}

  def apply(%__MODULE__{} = s, %Events.FreeTimePlanned{} = e), do: %{s | id: e.id}

  def apply(%__MODULE__{} = s, %Events.FreeTimeOnceAdded{} = e),
    do: %{s | id: e.id, free_time_once: MapSet.put(s.free_time_once, {e.day, e.time})}

  def apply(%__MODULE__{} = s, %Events.PlanningTurnRan{} = e), do: %{s | id: e.id}

  def apply(%__MODULE__{} = s, %Events.RoundsSet{} = e),
    do: %{s | id: e.id, round_settings: {e.every_hours, e.waking}}

  def apply(%__MODULE__{} = s, %Events.QuietHoursSet{} = e),
    do: %{s | id: e.id, quiet: quiet_of(e)}

  def apply(%__MODULE__{} = s, %Events.WorkInQuietHoursSet{} = e),
    do: %{s | id: e.id, work_in_quiet_hours: e.setting}

  def apply(%__MODULE__{} = s, %Events.DateSet{} = e),
    do: %{s | id: e.id, dates: Map.put(s.dates, e.number, date_of(e))}

  def apply(%__MODULE__{} = s, %Events.DateChanged{} = e),
    do: %{s | dates: Map.put(s.dates, e.number, date_of(e))}

  def apply(%__MODULE__{} = s, %Events.DateRemoved{} = e),
    do: %{s | dates: Map.delete(s.dates, e.number)}

  # ---- helpers ----

  defp settle(s, e, value),
    do: put_outcome(%{s | settled: MapSet.put(s.settled, {e.key, e.day})}, e.key, e.day, value)

  defp extend_deferral?({:deferred, until}, c) do
    DateTime.compare(c.at, until) != :lt and DateTime.compare(c.until, until) == :gt
  end

  defp guarded(s, c) do
    cond do
      MapSet.member?(s.settled, {c.key, c.day}) -> :settled
      stale?(s.checkins[c.key], Map.get(c, :snapshot)) -> :stale
      true -> outcome(s, c.key, c.day)
    end
  end

  defp stale?(nil, _), do: false
  defp stale?(_, nil), do: false

  defp stale?(current, data) do
    snapshot = Jason.decode!(data)

    current.label != snapshot["label"] or current.time != snapshot["time"] or
      current.prompt != snapshot["prompt"] or (current.parts || ["dates"]) != snapshot["parts"]
  end

  defp fire(%__MODULE__{days: days}, c) do
    fired = %Events.CheckinFired{
      snapshot: c.snapshot,
      actor: c.actor,
      at: c.at,
      id: c.id,
      key: c.key,
      day: c.day
    }

    if MapSet.member?(days, c.day),
      do: fired,
      else: [%Events.DayOpened{actor: c.actor, at: c.at, id: c.id, day: c.day}, fired]
  end

  @doc "The outcome of a check-in on a day: nil, :fired, :missed, {:deferred, until}, or :no_such_checkin."
  def outcome(%__MODULE__{checkins: checkins}, key, day) do
    case Map.get(checkins, key) do
      nil -> :no_such_checkin
      %{outcomes: outcomes} -> Map.get(outcomes, day)
    end
  end

  defp put_outcome(s, key, day, outcome) do
    case Map.get(s.checkins, key) do
      nil -> s
      _ -> update_in(s.checkins[key].outcomes, &Map.put(&1, day, outcome))
    end
  end

  defp same_checkin?(was, c),
    do:
      was.label == c.label and was.time == c.time and Map.get(was, :parts) == c.parts and
        Map.get(was, :prompt) == c.prompt and Map.get(was, :template) == c.template and
        Map.get(was, :project) == c.project and Map.get(was, :roles) == c.roles and
        Map.get(was, :holds) == c.holds and Map.get(was, :settings) == c.settings

  # A schedule's own fields (sunna/checkins#3), from a v3 set or change or
  # from the conversion; a v2 change, which carries none, keeps them. Its
  # steps' settings (sunna/queue#36) from a v4 one.
  defp schedule_fields(c, from) do
    Enum.reduce([:template, :project, :roles, :holds, :settings], c, fn k, acc ->
      case Map.get(from, k, Map.get(from, Atom.to_string(k))) do
        nil -> Map.put_new(acc, k, nil)
        v -> Map.put(acc, k, v)
      end
    end)
  end

  # A resident's schedule's holds (sunna/checkins#6): quiet hours and the
  # digest, each at most once; none is a schedule held by nothing.
  defp holds_ok?(nil), do: true

  defp holds_ok?(holds),
    do:
      is_list(holds) and holds == Enum.uniq(holds) and
        Enum.all?(holds, &(&1 in ["quiet_hours", "digest"]))

  # The parts a note carries are the catalog's keys, each once.
  defp parts_ok?(parts),
    do:
      is_list(parts) and parts == Enum.uniq(parts) and
        Enum.all?(parts, &(&1 in Parts.keys()))

  defp day_ok?(day), do: is_binary(day) and match?({:ok, _}, Date.from_iso8601(day))

  defp label_ok?(label),
    do: is_binary(label) and String.trim(label) != "" and String.length(label) <= @label_limit

  defp window_ok?(window) when is_binary(window) do
    case String.split(window, "-") do
      [from, to] -> time_ok?(from) and time_ok?(to) and from != to
      _other -> false
    end
  end

  defp window_ok?(_window), do: false

  defp quiet_of(%{from: nil, to: nil}), do: nil
  defp quiet_of(%{from: from, to: to}), do: %{from: from, to: to}

  defp date_of(c), do: %{title: c.title, on: c.on, kind: c.kind}

  defp missable?(s, %{day: day, slot: slot, due: %DateTime{} = due}, default)
       when is_binary(day) and is_binary(slot) do
    not Map.has_key?(s.free_time_days, {day, :all}) and
      not Map.has_key?(s.free_time_days, {day, slot}) and
      not MapSet.member?(s.free_time_missed, {day, slot}) and
      owed?(s, day, slot, due, default)
  end

  defp missable?(_s, _miss, _default), do: false

  defp owed?(s, day, "once " <> time, _due, _default),
    do: MapSet.member?(s.free_time_once, {day, time})

  defp owed?(s, _day, slot, due, default), do: slot in in_force(s.free_time_lists, due, default)

  # The list in force at an instant: the latest set at or before it, or
  # the default before the first.
  defp in_force(lists, due, default) do
    Enum.find_value(lists, List.wrap(default), fn {at, times} ->
      if DateTime.compare(at, due) != :gt, do: times
    end)
  end

  defp missed_event(c, miss),
    do: %Events.FreeTimeMissed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      day: miss.day,
      slot: miss.slot,
      due: miss.due,
      reason: to_string(miss.reason)
    }

  defp invalid_free_time_count?(times),
    do: length(times) > @free_time_slots or length(Enum.uniq(times)) != length(times)

  defp unchanged_free_time?(state, current, times, additions),
    do: current == Enum.sort(times) and additions == (state.free_time_surface_additions || %{})

  defp free_time_additions(state, %{surface_additions: nil}, times),
    do: kept_free_time_additions(state, times)

  defp free_time_additions(state, %{surface_additions: additions, actor: actor}, times)
       when is_map(additions) do
    if Enum.all?(additions, fn {time, names} -> time in times and surface_labels?(names) end) do
      additions =
        Map.new(additions, fn {time, names} ->
          {time, %{"names" => Enum.uniq(names), "added_by" => to_string(actor.kind)}}
        end)

      Map.merge(kept_free_time_additions(state, times), additions)
    else
      :invalid
    end
  end

  defp free_time_additions(_state, _command, _times), do: :invalid

  defp kept_free_time_additions(state, times) do
    original = state.free_time_surface_additions || %{}
    remaining = Map.take(original, times)
    previous = state.free_times || []

    case {previous -- times, times -- previous} do
      {[from], [to]} when is_map_key(original, from) -> Map.put(remaining, to, original[from])
      _other -> remaining
    end
  end

  defp surface_labels?(names) when is_list(names),
    do: Enum.all?(names, &(is_binary(&1) and String.trim(&1) != ""))

  defp surface_labels?(_names), do: false
end
