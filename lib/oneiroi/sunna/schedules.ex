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
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :schedules

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Schedules.Errors.all()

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

    if slots != [] and Enum.all?(slots, &Oneiroi.Sunna.Schedules.Schedule.time_ok?/1),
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
end
