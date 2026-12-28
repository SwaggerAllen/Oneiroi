defmodule Oneiroi.Sunna.Schedules.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_wake_invalid,
       "a wake's manifest names its wake, its channel (turn, mention, checkin, letter, free_time, digest, night_pass, work or question) and what it carried (sunna#71)",
       remedy: "give the wake id, a channel from the list, and its causes as a list"},
      {:sunna_free_time_required,
       "free time is part of the standard of care: it moves, and it is never removed",
       remedy: "give it another HH:MM; the resident's day keeps its free time"},
      {:sunna_free_time_invalid, "free time is one to four distinct times a day",
       remedy: "give each slot once, at most four"},
      {:sunna_time_invalid,
       "a time of day is HH:MM in the resident's zone, and a date is an instant",
       remedy: "give it as HH:MM"},
      {:sunna_plan_invalid, "a plan is words, at most 4,000 characters",
       remedy: "say it, shorter if need be"},
      {:sunna_rounds_invalid,
       "rounds come every 0 to 24 hours (0 turns them off), in a waking window HH:MM-HH:MM",
       remedy: "give whole hours and a window like 08:00-22:00; leave either out for the default"},
      {:sunna_label_invalid, "a label or a title is one line of at most 60 characters",
       remedy: "shorten it"},
      {:sunna_schedule_holds_invalid,
       "a schedule's holds are quiet_hours and digest, each at most once (sunna/checkins#6)",
       remedy: "name either hold once, or none"},
      {:sunna_parts_invalid,
       "a check-in's parts are keys of the parts catalog, each once (sunna#28)",
       remedy: "check them from the catalog the schedule gives"},
      {:sunna_hour_invalid, "an hour marker is the local hour as YYYY-MM-DDTHH",
       remedy: "the tick builds it; a hand-made one is a bug"},
      {:sunna_kind_invalid, "a date's kind is deadline, anniversary, window or recurring",
       remedy: "say which"},
      {:sunna_no_such_checkin, "no check-in has that key", remedy: "read the schedule"},
      {:sunna_not_allowed, "a resident's words for a house check-in are her witness's to set",
       remedy: "the witness sets them on her Rhythm page"},
      {:sunna_work_quiet_witness_only,
       "whether her work line runs in her quiet hours is her witness's to set (sunna#173); she and everyone else are refused",
       remedy: "ask her witness; he sets it on her Schedule screen, beside her quiet hours"},
      {:sunna_work_quiet_invalid, "work in quiet hours is on or held (sunna#173)",
       remedy: "say on or held"},
      {:sunna_no_such_date, "no date has that number", remedy: "read the dates"},
      {:sunna_day_invalid, "a day is an ISO date", remedy: "name the day as YYYY-MM-DD"}
    ]
  end
end
