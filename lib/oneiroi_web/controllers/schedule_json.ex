defmodule OneiroiWeb.ScheduleJSON do
  @moduledoc """
  The shapes the schedule routes answer with (sunna, spec §6.7; apsu#49):
  today with its check-ins, firings, free time, quiet hours, rounds and
  dates, the dates alone, and free time and rounds remembered. Every time
  is HH:MM in the resident's zone. `OneiroiWeb.ScheduleController` and
  `Oneiroi.Brain.Bookmarks.FreeTime` build them; the schedule test holds each
  answer to its schema, and the client's types are generated from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "ScheduleCheckin" => checkin_schema(),
      "ScheduleFiring" => firing_schema(),
      "ScheduleDate" => date_schema(),
      "FreeTimeSlot" => free_time_slot_schema(),
      "FreeTimeRun" => free_time_run_schema(),
      "CheckinPart" => checkin_part_schema(),
      "ScheduleToday" => today_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp list(name), do: %Schema{type: :array, items: ref(name)}
  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp instant, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_instant, do: %Schema{type: :string, format: :"date-time", nullable: true}

  defp object(required, properties, extra \\ []) do
    struct!(
      %Schema{
        type: :object,
        additionalProperties: false,
        required: required,
        properties: properties
      },
      extra
    )
  end

  defp checkin_schema do
    object(
      ~w(key label time parts prompt last_day last_outcome last_at)a,
      %{
        key: string(),
        label: string(),
        time: string(),
        parts: %Schema{
          type: :array,
          items: string(),
          description: "the catalog's keys the note carries (sunna#28)"
        },
        prompt: %Schema{type: :string, nullable: true, description: "the witness's own words"},
        last_day: nullable_string(),
        last_outcome: nullable_string(),
        last_at: nullable_instant()
      },
      title: "ScheduleCheckin",
      description:
        "A check-in, HH:MM in the resident's zone, with what its note carries and how it last went."
    )
  end

  defp firing_schema do
    object(
      ~w(key day outcome at until)a,
      %{
        key: string(),
        day: string(),
        outcome: string(),
        at: instant(),
        until: nullable_instant()
      },
      title: "ScheduleFiring",
      description: "What a check-in did today."
    )
  end

  defp date_schema do
    object(
      ~w(number title on kind days_to)a,
      %{
        number: %Schema{type: :integer},
        title: string(),
        on: instant(),
        kind: string(),
        days_to: %Schema{
          type: :integer,
          description: "days from the resident's local day, negative once past"
        }
      },
      title: "ScheduleDate",
      description: "An important date with its countdown derived now (spec §6.7)."
    )
  end

  defp free_time_slot_schema do
    object(
      [:time, :today, :due],
      %{
        time: string(),
        due: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "the instant the slot is due today, so a client compares instants and not clock strings (sunna/free_time#3)"
        },
        surface_additions: %Schema{type: :array, items: string()},
        surface_additions_by: nullable_string(),
        today: %Schema{
          type: :string,
          nullable: true,
          description:
            "\"ran\", \"rested: <reason>\", \"failed: <kind>\", \"missed\" or \"missed: <reason>\" (sunna/free_time#3), or null when nothing is recorded yet"
        }
      },
      title: "FreeTimeSlot",
      description: "One free-time slot and what it did today (sunna#22)."
    )
  end

  defp free_time_run_schema do
    object(
      ~w(day slot outcome session_key at due noticed_at turns did)a,
      %{
        day: string(),
        slot: %Schema{
          type: :string,
          nullable: true,
          description: "HH:MM in the resident's zone, null when it ran off a slot"
        },
        outcome: %Schema{
          type: :string,
          description:
            "\"ran\", \"rested: <reason>\", \"failed: <reason>\", \"missed\" or \"missed: <reason>\" (sunna/free_time#3)"
        },
        session_key: nullable_string(),
        at: instant(),
        due: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "a missed slot's due instant, equal to its `at`; null on every other row (sunna/free_time#3)"
        },
        noticed_at: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "when a missed slot was noticed; null on every other row (sunna/free_time#3)"
        },
        turns: %Schema{type: :integer},
        did: %Schema{
          type: :array,
          description: "the receipts of what it made, the platform's words and never hers",
          items: object([:tool, :result], %{tool: string(), result: string()})
        }
      },
      title: "FreeTimeRun",
      description:
        "One free-time run or round remembered (brain#53, sunna/free_time#4, sunna#39), newest first. Free time is private as to its words, so its conversation is named and not opened."
    )
  end

  defp checkin_part_schema do
    object(
      [:key, :label, :about],
      %{key: string(), label: string(), about: string()},
      title: "CheckinPart",
      description: "What a check-in's note can carry (sunna#28)."
    )
  end

  defp today_schema do
    object(
      ~w(day now timezone checkins firings last next free_times free_time_once free_time_last
         quiet work_in_quiet_hours rounds dates checkin_parts)a,
      %{
        day: string(),
        now: instant(),
        timezone: string(),
        checkins: list("ScheduleCheckin"),
        firings: list("ScheduleFiring"),
        last:
          object(
            [:label, :time, :at],
            %{label: string(), time: string(), at: instant()},
            nullable: true,
            description: "the last check-in that fired today, or null"
          ),
        next:
          object(
            [:label, :time, :tomorrow],
            %{label: string(), time: string(), tomorrow: %Schema{type: :boolean}},
            nullable: true,
            description: "the next check-in, or null with none"
          ),
        free_times: list("FreeTimeSlot"),
        free_time_once: %Schema{
          type: :array,
          description: "one-off slots still ahead (sunna#45), beside the standing list",
          items:
            object([:day, :time, :added_by], %{
              day: string(),
              time: string(),
              added_by: nullable_string(),
              surface_additions: %Schema{type: :array, items: string()}
            })
        },
        free_time_last:
          object([:day, :outcome], %{day: string(), outcome: string()}, nullable: true),
        quiet: object([:from, :to], %{from: string(), to: string()}, nullable: true),
        work_in_quiet_hours: %Schema{
          type: :string,
          enum: ~w(on held),
          description:
            "work in quiet hours (sunna#173), her witness's: `on`, her work line runs through her quiet hours; `held`, it is held inside them; no effect with no quiet hours"
        },
        rounds:
          object(
            ~w(every_hours every_default waking waking_default waking_from_quiet today last_at)a,
            %{
              every_hours: %Schema{type: :integer},
              every_default: %Schema{type: :boolean},
              waking: nullable_string(),
              waking_default: %Schema{type: :boolean},
              waking_from_quiet: %Schema{type: :boolean},
              today: %Schema{type: :integer},
              last_at: nullable_instant()
            },
            description:
              "her thinking rounds (sunna#29, #30): the cadence and window in effect, whether each is her own or the default, how many today, and when the last one started; never their times or what they did"
          ),
        dates: list("ScheduleDate"),
        checkin_parts: %Schema{
          type: :array,
          items: ref("CheckinPart"),
          description: "what a check-in's note can carry, in the note's order (sunna#28)"
        }
      },
      title: "ScheduleToday",
      description:
        "The schedule route's today (sunna, spec §6.7): every time is HH:MM in the resident's zone."
    )
  end
end
