defmodule Oneiroi.Sunna.Schedules.Projector do
  @moduledoc "Folds the schedule streams into check-ins, firings, days, dates and the settings row (work in quiet hours on it, sunna#173)."
  use Oneiroi.Projection, name: "sunna_schedules"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Sunna.Events

  alias Oneiroi.Sunna.Store.{
    Checkin,
    Date,
    Day,
    Firing,
    FreeTimeList,
    FreeTimeOnce,
    FreeTimeRun,
    Hour,
    Round,
    Settings
  }

  fold(%Events.CheckinSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :checkin,
      %Checkin{
        resident_id: e.id,
        key: e.key,
        label: e.label,
        time: e.time,
        parts: e.parts || ["dates"],
        prompt: e.prompt,
        template: e.template,
        project: e.project,
        roles: e.roles,
        holds: e.holds,
        settings: e.settings,
        changed_day: e.day,
        set_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :key]
    )
  end)

  fold(%Events.CheckinChanged{} = e, _metadata, fn multi ->
    set_checkin(multi, e.id, e.key,
      label: e.label,
      time: e.time,
      parts: e.parts || ["dates"],
      prompt: e.prompt,
      changed_day: e.day,
      set_at: e.at
    )
    |> schedule_fields(e.id, e.key, e)
  end)

  fold(%Events.CheckinsConverted{} = e, _metadata, fn multi ->
    Enum.reduce(e.schedules || [], multi, fn s, multi ->
      schedule_fields(multi, e.id, s[:key] || s["key"], s)
    end)
  end)

  fold(%Events.HousePromptSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :house_prompt,
      %Oneiroi.Sunna.Store.HousePrompt{
        resident_id: e.id,
        key: e.key,
        prompt: e.prompt,
        parts: e.parts,
        set_at: e.at
      },
      on_conflict: [set: [prompt: e.prompt, parts: e.parts, set_at: e.at]],
      conflict_target: [:resident_id, :key]
    )
  end)

  fold(%Events.CheckinDeleted{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :checkin,
      from(c in Checkin, where: c.resident_id == ^e.id and c.key == ^e.key)
    )
  end)

  fold(%Events.CheckinFired{} = e, _metadata, fn multi -> firing(multi, e, "fired", nil) end)
  fold(%Events.CheckinMissed{} = e, _metadata, fn multi -> firing(multi, e, "missed", nil) end)

  fold(%Events.WakeDeferred{} = e, _metadata, fn multi ->
    firing(multi, e, "deferred", e.until)
  end)

  fold(%Events.DayOpened{} = e, _metadata, fn multi ->
    Multi.insert(multi, :day, %Day{resident_id: e.id, day: e.day, opened_at: e.at},
      on_conflict: :nothing,
      conflict_target: [:resident_id, :day]
    )
  end)

  fold(%Events.HourMarked{} = e, _metadata, fn multi ->
    Multi.insert(multi, :hour, %Hour{resident_id: e.id, hour: e.hour, at: e.at},
      on_conflict: :nothing,
      conflict_target: [:resident_id, :hour]
    )
  end)

  fold(%Events.FreeTimeScheduled{} = e, _metadata, fn multi ->
    times = e.times || List.wrap(e.time)

    multi
    |> settings(e.id,
      free_times: times,
      free_time: List.last(times),
      free_time_surface_additions: e.surface_additions || %{}
    )
    # The list's history (sunna/free_time#3): which slots were owed when.
    |> Multi.insert(
      :free_time_list,
      %FreeTimeList{resident_id: e.id, from_at: e.at, times: times},
      on_conflict: {:replace, [:times]},
      conflict_target: [:resident_id, :from_at]
    )
  end)

  # The settings row keeps the last run of any slot (what the schedule
  # route has always said); each slot's run is its own row (sunna#22).
  fold(%Events.FreeTimeRan{} = e, _metadata, fn multi ->
    multi
    |> settings(e.id,
      free_time_day: e.day,
      free_time_outcome: "ran",
      free_time_session_key: e.session_key
    )
    |> free_time_run(e, "ran", e.session_key)
  end)

  fold(%Events.FreeTimeRested{} = e, _metadata, fn multi ->
    multi
    |> settings(e.id,
      free_time_day: e.day,
      free_time_outcome: "rested: " <> e.reason,
      free_time_session_key: nil
    )
    |> free_time_run(e, "rested: " <> e.reason, nil)
  end)

  fold(%Events.FreeTimeFailed{} = e, _metadata, fn multi ->
    multi
    |> settings(e.id,
      free_time_day: e.day,
      free_time_outcome: "failed: " <> e.reason,
      free_time_session_key: nil
    )
    |> free_time_run(e, "failed: " <> e.reason, nil)
  end)

  # A miss is its row alone (sunna/free_time#3): no settings row, which
  # keeps the last run, is touched.
  fold(%Events.FreeTimeMissed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :free_time_run,
      %FreeTimeRun{
        resident_id: e.id,
        day: e.day,
        slot: e.slot,
        outcome: missed_outcome(e.reason),
        at: e.due,
        noticed_at: e.at
      },
      on_conflict: :nothing
    )
  end)

  fold(%Events.PlanningTurnRan{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :planning,
      from(r in FreeTimeRun, where: r.resident_id == ^e.id and r.session_key == ^e.session_key),
      set: [planning_nanos: e.cost_nanos]
    )
  end)

  fold(%Events.FreeTimeOnceAdded{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :free_time_once,
      %FreeTimeOnce{
        resident_id: e.id,
        day: e.day,
        time: e.time,
        added_by: to_string(Map.get(e.actor || %{}, :kind)),
        surface_additions: e.surface_additions || [],
        added_at: e.at
      },
      on_conflict: :nothing
    )
  end)

  fold(%Events.FreeTimePlanned{} = e, _metadata, fn multi ->
    settings(multi, e.id, free_time_plan: e.text, free_time_planned_at: e.at)
  end)

  fold(%Events.RoundsSet{} = e, _metadata, fn multi ->
    settings(multi, e.id, rounds_every_hours: e.every_hours, rounds_waking: e.waking)
  end)

  fold(%Events.RoundRan{} = e, _metadata, fn multi ->
    round(multi, e, outcome: "ran", session_key: e.session_key)
  end)

  fold(%Events.RoundFailed{} = e, _metadata, fn multi ->
    round(multi, e, outcome: "failed: " <> e.reason, session_key: e.session_key)
  end)

  fold(%Events.RoundStarted{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :round,
      %Round{resident_id: e.id, day: e.day, slot: e.slot, outcome: "started", at: e.at},
      on_conflict: :nothing
    )
    |> settings(e.id, last_round_at: e.at)
  end)

  fold(%Events.QuietHoursSet{} = e, _metadata, fn multi ->
    settings(multi, e.id, quiet_from: e.from, quiet_to: e.to)
  end)

  # Work in quiet hours (sunna#173): her witness's setting, on or held.
  fold(%Events.WorkInQuietHoursSet{} = e, _metadata, fn multi ->
    settings(multi, e.id, work_in_quiet_hours: e.setting)
  end)

  fold(%Events.DateSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :date,
      %Date{
        resident_id: e.id,
        number: e.number,
        title: e.title,
        on: e.on,
        kind: e.kind,
        set_by_kind: actor_kind(e.actor),
        set_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end)

  fold(%Events.DateChanged{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :date,
      from(d in Date, where: d.resident_id == ^e.id and d.number == ^e.number),
      set: [title: e.title, on: e.on, kind: e.kind, set_at: e.at]
    )
  end)

  fold(%Events.DateRemoved{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :date,
      from(d in Date, where: d.resident_id == ^e.id and d.number == ^e.number)
    )
  end)

  defp firing(multi, e, outcome, until) do
    multi
    |> Multi.insert(
      :firing,
      %Firing{
        resident_id: e.id,
        key: e.key,
        day: e.day,
        outcome: outcome,
        defer_reason: Map.get(e, :reason),
        at: e.at,
        until: until
      },
      on_conflict: [
        set: [outcome: outcome, defer_reason: Map.get(e, :reason), at: e.at, until: until]
      ],
      conflict_target: [:resident_id, :key, :day]
    )
    |> set_checkin(e.id, e.key,
      last_day: e.day,
      last_outcome: outcome,
      last_at: e.at,
      last_note: unfit(e)
    )
  end

  # Why a miss's template could not be opened, as its snapshot says
  # (sunna/checkins#3, #22); nil for every other outcome.
  defp unfit(%Events.CheckinMissed{snapshot: s}) when is_binary(s) do
    case Jason.decode(s) do
      {:ok, %{"unfit" => why}} when is_binary(why) -> why
      _ -> nil
    end
  end

  defp unfit(_e), do: nil

  # A schedule's own fields where the event names them; a change that
  # names none (version 2) keeps them.
  defp schedule_fields(multi, resident_id, key, from) do
    set =
      for k <- [:template, :project, :roles, :holds, :settings],
          v = Map.get(from, k, Map.get(from, Atom.to_string(k))),
          not is_nil(v),
          do: {k, v}

    if set == [], do: multi, else: set_checkin(multi, resident_id, key, set)
  end

  defp set_checkin(multi, resident_id, key, set),
    do:
      Multi.update_all(
        multi,
        {:checkin, key, Keyword.keys(set)},
        from(c in Checkin, where: c.resident_id == ^resident_id and c.key == ^key),
        set: set
      )

  defp round(multi, e, set),
    do:
      Multi.update_all(
        multi,
        :round,
        from(r in Round, where: r.resident_id == ^e.id and r.day == ^e.day and r.slot == ^e.slot),
        set: set
      )

  # A run, rest or failure replaces the miss of its day and slot
  # (sunna/free_time#3): the miss's row is deleted, never updated, and
  # first, so a run at the miss's own instant is not swallowed by it. A
  # real run's row is never deleted: only rows with `noticed_at`.
  defp free_time_run(multi, e, outcome, session_key) do
    multi
    |> replace_miss(e)
    |> Multi.insert(
      :free_time_run,
      %FreeTimeRun{
        resident_id: e.id,
        day: e.day,
        slot: e.slot,
        outcome: outcome,
        session_key: session_key,
        at: e.at
      },
      on_conflict: :nothing
    )
  end

  defp replace_miss(multi, %{slot: slot} = e) when is_binary(slot),
    do:
      Multi.delete_all(
        multi,
        :free_time_missed,
        from(r in FreeTimeRun,
          where:
            r.resident_id == ^e.id and r.day == ^e.day and r.slot == ^slot and
              not is_nil(r.noticed_at)
        )
      )

  defp replace_miss(multi, _e), do: multi

  # The outcome's words (sunna/free_time#3), by the reason recorded.
  defp missed_outcome("cut_off"), do: "missed: it began, and no end was recorded"

  defp missed_outcome("after_passes"),
    do: "missed: the night's passes began, and free time never followed"

  defp missed_outcome(_never_began), do: "missed"

  # One settings row per resident, made on first use.
  defp settings(multi, id, set) do
    Multi.insert(
      multi,
      {:settings, Keyword.keys(set)},
      struct!(Settings, [resident_id: id] ++ set),
      on_conflict: [set: set],
      conflict_target: [:resident_id]
    )
  end

  defp actor_kind(%{} = actor), do: to_string(Map.get(actor, :kind) || Map.get(actor, "kind"))
  defp actor_kind(_other), do: nil
end
