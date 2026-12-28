defmodule Oneiroi.Sunna.Schedules do
  @moduledoc """
  Her schedule stream (systems/sunna/schedules.md): the aggregate, its settings and reads, its projection, and the check-in parts catalog.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :schedules

  alias Oneiroi.Sunna.Schedules.Errors
  alias Oneiroi.Sunna.Schedules.Parts
  alias Oneiroi.Sunna.Schedules.Schedule
  alias Oneiroi.Sunna.Schedules.Service

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:free_time_default, "SUNNA_FREE_TIME_DEFAULT",
       cast: &__MODULE__.cast_slots/1,
       default: "14:30,22:30",
       usage:
         "free time's slots, comma-separated HH:MMs in the resident's zone, until anyone moves them (sunna#21, #22): free time is part of the standard of care, on from the first day and never removed; 22:30 is the hour the first resident's free time ran, 14:30 the second slot the witness chose on 2026-11-02"},
      {:rounds_every_hours, "SUNNA_ROUNDS_EVERY_HOURS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how often a resident has a thinking round (sunna#29): her waking hours are cut into windows this many hours long, and each window holds one round at a time drawn at random inside it, billed to the free-time line; 0 turns rounds off. Three hours is the witness's word, 2026-11-05"},
      {:rounds_waking, "SUNNA_ROUNDS_WAKING",
       default: "08:00-22:00",
       usage:
         "the waking hours rounds are drawn in, HH:MM-HH:MM in the resident's zone, when she has no quiet hours set; with quiet hours, waking hours are the rest of the day (sunna#29)"}
    ]
  end

  @doc false
  def cast_slots(value) when is_binary(value) do
    slots = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    if slots != [] and Enum.all?(slots, &Schedule.time_ok?/1),
      do: {:ok, Enum.sort(slots)},
      # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
      else: {:error, "is #{inspect(value)}, expected HH:MM slots separated by commas"}
  end

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Schedules.Projector
    ]

  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Parts.all/0`."
  defexport(parts_all(), span: false, do: Parts.all())

  @doc "See `Parts.keys/0`."
  defexport(parts_keys(), span: false, do: Parts.keys())

  @doc "See `Service.add_free_time_once/4`."
  defexport(add_free_time_once(resident_id, day, time, actor),
    do: Service.add_free_time_once(resident_id, day, time, actor)
  )

  @doc "See `Service.add_free_time_once/5`."
  defexport(add_free_time_once(resident_id, day, time, actor, opts),
    do: Service.add_free_time_once(resident_id, day, time, actor, opts)
  )

  @doc "See `Service.checkins/1`."
  defexport(checkins(resident_id), do: Service.checkins(resident_id))

  @doc """
  Each schedule of a household that names a template, and the template
  (`%{schedule, template}`), as the queue's disable reads them
  (sunna/queue#34). Today's schedules name none: a check-in opens the
  built-in template its own code names, and the check-ins' plugins are
  never disabled; a schedule that names a template answers here.
  """
  @spec templates_named(String.t()) :: [%{schedule: String.t(), template: String.t()}]
  defexport(templates_named(household_id), do: Service.templates_named(household_id))

  @doc "See `Service.dates_text/1`."
  defexport(dates_text(resident_id), do: Service.dates_text(resident_id))

  @doc "See `Service.day/2`."
  defexport(day(resident_id, day), do: Service.day(resident_id, day))

  @doc "See `Service.days/2`."
  defexport(days(resident_id, limit), do: Service.days(resident_id, limit))

  @doc "See `Service.delete_checkin/3`."
  defexport(delete_checkin(resident_id, key, actor),
    do: Service.delete_checkin(resident_id, key, actor)
  )

  @doc "See `Service.firings/2`."
  defexport(firings(resident_id, days), do: Service.firings(resident_id, days))

  @doc "See `Service.free_time_once/1`."
  defexport(free_time_once(resident_id), do: Service.free_time_once(resident_id))

  @doc "See `Service.free_time_ran/2`."
  defexport(free_time_ran(settings, day), do: Service.free_time_ran(settings, day))

  @doc "See `Service.free_time_surface_additions/3`."
  defexport(free_time_surface_additions(resident_id, day, time),
    do: Service.free_time_surface_additions(resident_id, day, time)
  )

  @doc "See `Service.free_times_of/1`."
  defexport(free_times_of(settings), do: Service.free_times_of(settings))

  @doc "See `Service.hours/2`."
  defexport(hours(resident_id, limit), do: Service.hours(resident_id, limit))

  @doc "See `Service.house_parts/2`."
  defexport(house_parts(resident_id, key), do: Service.house_parts(resident_id, key))

  @doc "See `Service.house_parts_all/1`."
  defexport(house_parts_all(resident_id), do: Service.house_parts_all(resident_id))

  @doc "See `Service.house_prompt/2`."
  defexport(house_prompt(resident_id, key), do: Service.house_prompt(resident_id, key))

  @doc "See `Service.house_prompts/1`."
  defexport(house_prompts(resident_id), do: Service.house_prompts(resident_id))

  @doc "See `Service.last_hour/1`."
  defexport(last_hour(resident_id), do: Service.last_hour(resident_id))

  @doc "See `Service.local_now/1`."
  defexport(local_now(resident_id), do: Service.local_now(resident_id))

  @doc "See `Service.mark_hour/3`."
  defexport(mark_hour(resident_id, local, actor),
    do: Service.mark_hour(resident_id, local, actor)
  )

  @doc "See `Service.open_day/3`."
  defexport(open_day(resident_id, day, actor), do: Service.open_day(resident_id, day, actor))

  @doc "See `Service.plan/1`."
  defexport(plan(resident_id), do: Service.plan(resident_id))

  @doc "See `Service.quiet_hold_until/1`."
  defexport(quiet_hold_until(resident_id), do: Service.quiet_hold_until(resident_id))

  @doc "See `Service.quiet_now?/1`."
  defexport(quiet_now?(resident_id), do: Service.quiet_now?(resident_id))

  @doc "See `Service.record_plan/3`."
  defexport(record_plan(resident_id, text, actor),
    do: Service.record_plan(resident_id, text, actor)
  )

  @doc "See `Service.remove_date/3`."
  defexport(remove_date(resident_id, number, actor),
    do: Service.remove_date(resident_id, number, actor)
  )

  @doc "See `Service.round_times/3`."
  defexport(round_times(resident_id, day, quiet),
    do: Service.round_times(resident_id, day, quiet)
  )

  @doc "See `Service.round_times/4`."
  defexport(round_times(resident_id, day, quiet, every_hours),
    do: Service.round_times(resident_id, day, quiet, every_hours)
  )

  @doc "See `Service.round_times/5`."
  defexport(round_times(resident_id, day, quiet, every_hours, waking),
    do: Service.round_times(resident_id, day, quiet, every_hours, waking)
  )

  @doc "See `Service.set_checkin/5`."
  defexport(set_checkin(resident_id, key, label, time, actor),
    do: Service.set_checkin(resident_id, key, label, time, actor)
  )

  @doc "See `Service.set_checkin/6`."
  defexport(set_checkin(resident_id, key, label, time, actor, opts),
    do: Service.set_checkin(resident_id, key, label, time, actor, opts)
  )

  @doc "See `Service.set_date/4`."
  defexport(set_date(resident_id, number, date, actor),
    do: Service.set_date(resident_id, number, date, actor)
  )

  @doc "See `Service.set_free_time/3`."
  defexport(set_free_time(resident_id, times, actor),
    do: Service.set_free_time(resident_id, times, actor)
  )

  @doc "See `Service.set_free_time/4`."
  defexport(set_free_time(resident_id, times, actor, opts),
    do: Service.set_free_time(resident_id, times, actor, opts)
  )

  @doc "See `Service.set_house_prompt/4`."
  defexport(set_house_prompt(resident_id, key, prompt, actor),
    do: Service.set_house_prompt(resident_id, key, prompt, actor)
  )

  @doc "See `Service.set_house_prompt/5`."
  defexport(set_house_prompt(resident_id, key, prompt, actor, opts),
    do: Service.set_house_prompt(resident_id, key, prompt, actor, opts)
  )

  @doc "See `Service.set_quiet_hours/4`."
  defexport(set_quiet_hours(resident_id, from, to, actor),
    do: Service.set_quiet_hours(resident_id, from, to, actor)
  )

  @doc "See `Service.set_rounds/4`."
  defexport(set_rounds(resident_id, every_hours, waking, actor),
    do: Service.set_rounds(resident_id, every_hours, waking, actor)
  )

  @doc "See `Service.set_work_in_quiet_hours/3`."
  defexport(set_work_in_quiet_hours(resident_id, setting, actor),
    do: Service.set_work_in_quiet_hours(resident_id, setting, actor)
  )

  @doc "See `Service.settings/1`."
  defexport(settings(resident_id), do: Service.settings(resident_id))

  @doc "See `Service.today/1`."
  defexport(today(resident_id), do: Service.today(resident_id))

  @doc "See `Service.work_in_quiet_hours_of/1`."
  defexport(work_in_quiet_hours_of(settings), do: Service.work_in_quiet_hours_of(settings))
end
