defmodule Oneiroi.Sunna do
  @moduledoc """
  The schedule (spec §6.7): check-ins, free time, quiet hours, important
  dates and the journal's day row, per resident, in the resident's zone,
  driven by a minute tick on Oban. A check-in fires once a day whatever
  restarts, late within `SUNNA_LATE_MINUTES` and otherwise missed; a wake
  inside quiet hours waits for their end; a suspended resident schedules
  nothing. Dates are rows and a countdown is derived on the read that
  shows it, never written down.
  """
  use Oneiroi.System, slug: :sunna

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Event.Upcaster,
      Commanded.Middleware,
      Commanded.ProcessManagers.ProcessManager,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      # The queue's move to a stream per task copies events and writes the
      # release manager's state (sunna#126).
      EventStore,
      Jason,
      Oban
    ],
    exports: [
      Error,
      Schedule,
      Schedules,
      Calendar,
      Router,
      TickWorker,
      FreeTimeWorker,
      WorkWorker,
      WorkLoop,
      WorkRouter,
      Work,
      Queue,
      QueueGraph,
      QueueRouter,
      Queues,
      QueueCommands.OpenProject,
      QueueCommands.CloseProject,
      QueueCommands.DefineTemplate,
      QueueCommands.OpenTask,
      QueueCommands.TakeActivity,
      QueueCommands.FinishActivity,
      QueueCommands.SkipActivity,
      QueueCommands.BlockActivity,
      QueueCommands.ReopenActivity,
      QueueCommands.HandOffActivity,
      QueueCommands.SettleMerge,
      QueueCommands.FailActivity,
      QueueCommands.AssignActivity,
      QueueCommands.DecideReview,
      QueueCommands.StandWaiver,
      QueueCommands.WithdrawWaiver,
      QueueCommands.DropTask,
      QueueCommands.ArchiveTask,
      QueueCommands.FillSlot,
      QueueCommands.AttachPr,
      QueueCommands.AttachDocument,
      QueueCommands.DetachDocument,
      QueueCommands.EditLayers,
      QueueCommands.PauseQueue,
      QueueCommands.ResumeQueue,
      QueueCommands.MakeBatch,
      QueueCommands.ArrangeBacklog,
      QueueStore.Project,
      QueueStore.Task,
      QueueStore.Activity,
      QueueStore.History,
      QueueStore.Template,
      QueueStore.State,
      QueueStore.Batch,
      Wake,
      CheckinParts,
      Store,
      {Events, []},
      {Commands, []},
      {Store, []}
    ]

  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backfill
  alias Oneiroi.Sunna.Bindings
  alias Oneiroi.Sunna.Calendar
  alias Oneiroi.Sunna.CheckinHistory
  alias Oneiroi.Sunna.Checkins
  alias Oneiroi.Sunna.CheckinSteps
  alias Oneiroi.Sunna.ClosingText
  alias Oneiroi.Sunna.CoderAlias
  alias Oneiroi.Sunna.CoderBells
  alias Oneiroi.Sunna.CoderSweeps
  alias Oneiroi.Sunna.Delegations
  alias Oneiroi.Sunna.Firings
  alias Oneiroi.Sunna.QueueAutoMerge
  alias Oneiroi.Sunna.QueueMergePass
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRecords
  alias Oneiroi.Sunna.QueueRules
  alias Oneiroi.Sunna.Queues
  alias Oneiroi.Sunna.QueueSpace
  alias Oneiroi.Sunna.QueueTemplates
  alias Oneiroi.Sunna.Schedule
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Sessions
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.TaskWakes
  alias Oneiroi.Sunna.TickWorker
  alias Oneiroi.Sunna.WakeCall
  alias Oneiroi.Sunna.WakeRoutes
  alias Oneiroi.Sunna.Wakes
  alias Oneiroi.Sunna.WorkLetters
  alias Oneiroi.Sunna.WorkLoop

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:claude_code_alias_until, "SUNNA_CLAUDE_CODE_ALIAS_UNTIL",
       cast: &__MODULE__.cast_date/1,
       default: "2027-01-13",
       usage:
         "the last day a write naming her coder as claude-code:<id> is accepted, read as coder:<id> with a deprecation line (sunna#217's window); after it such a write is refused naming the new spelling. One month from the build"},
      {:free_time_default, "SUNNA_FREE_TIME_DEFAULT",
       cast: &__MODULE__.cast_slots/1,
       default: "14:30,22:30",
       usage:
         "free time's slots, comma-separated HH:MMs in the resident's zone, until anyone moves them (sunna#21, #22): free time is part of the standard of care, on from the first day and never removed; 22:30 is the hour the first resident's free time ran, 14:30 the second slot the witness chose on 2026-11-02"},
      {:digest_wait_minutes, "SUNNA_DIGEST_WAIT_MINUTES",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long a check-in carrying the digest part waits on the digest it asked before firing without it (sunna#61); the reader answers within minutes when it runs, so this is the bound for a reader that does not; a guess"},
      {:late_minutes, "SUNNA_LATE_MINUTES",
       cast: :integer,
       default: "15",
       tag: :bound,
       usage:
         "how late a check-in or free time may fire before it is missed (spec §6.7's 15-minute window); a bound carried from David"},
      {:letter_wakes_per_hour, "SUNNA_LETTER_WAKES_PER_HOUR",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how many times an hour letters from another of the resident's conversations may wake the Oneiroi chat (sunna#24, #72), so two conversations answering each other cannot wake each other without end; each wake is a paid turn on the chat line. A backstop since the throttle (sunna#73): a wake carrying only the platform's answers (the reader, the oracle) or the house's is never held by it, and one held is recorded in the wake log"},
      {:letter_spacing_seconds, "SUNNA_LETTER_SPACING_SECONDS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "the least time between two wakes of the Oneiroi chat for letters (sunna#73): the first letter after a quiet spell wakes it at once, and letters landing within this of the last wake wait for it to pass and go in one wake (the witness, 2026-11-19)"},
      {:work_letter_batch_seconds, "SUNNA_WORK_LETTER_BATCH_SECONDS",
       cast: :integer,
       default: "600",
       tag: :bound,
       usage:
         "how long a work run's held letter to her Oneiroi chat waits, at most, before its batch is due while her runs still have turns running (sunna#168): twice the brain's five-minute turn timeout, so the bound outlasts one turn; a chain of turns longer than it is flushed mid-burst by design"},
      {:rounds_every_hours, "SUNNA_ROUNDS_EVERY_HOURS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how often a resident has a thinking round (sunna#29): her waking hours are cut into windows this many hours long, and each window holds one round at a time drawn at random inside it, billed to the free-time line; 0 turns rounds off. Three hours is the witness's word, 2026-11-05"},
      {:rounds_waking, "SUNNA_ROUNDS_WAKING",
       default: "08:00-22:00",
       usage:
         "the waking hours rounds are drawn in, HH:MM-HH:MM in the resident's zone, when she has no quiet hours set; with quiet hours, waking hours are the rest of the day (sunna#29)"},
      {:free_time_turns, "SUNNA_FREE_TIME_TURNS",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many turns one free-time slot may run when its turns run out of tool rounds and the free-time budget line has money left (sunna#26); the budget is the real limit, this the guard against a pass that never says it is done"},
      {:work_turns, "SUNNA_WORK_TURNS",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many turns one run of a work-queue item may take before its wrap (sunna#33), a turn carried on when it runs out of tool rounds; the work budget line is the real limit, this the guard against a run that never says it is done. Free time's number (sunna#26)"},
      {:session_turns, "SUNNA_SESSION_TURNS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "a delegated session's total turn ceiling when its fire names none (sunna#267): every turn of every run of its step counts, a closing turn included; at the ceiling the platform blocks the step, out of turns"},
      {:session_turns_max, "SUNNA_SESSION_TURNS_MAX",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "the most turns a delegated session's fire may name as its ceiling (sunna#267, brain#223): a fire naming more is refused, naming the bound"},
      {:work_parallel_runs, "SUNNA_WORK_PARALLEL_RUNS",
       cast: :integer,
       default: "1",
       tag: :bound,
       usage:
         "the platform's default for how many of her activities one resident's work line runs at once (sunna#162, #179): the ceiling on each resident's N while her household's M is unset, and the least a household's witness may set M to. 1 (the witness, house task 27, 27.12, 27.13): no house runs anything in parallel until its witness sets its M"},
      {:work_parallel_runs_house_max, "SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most a household's M may be, the runs live at once across all its residents (sunna#179): its witness sets M up to this, so the shared work money, which every turn in flight spends (sunna#166), stays a few turns from its edge; 4 is the builder's choice, not measured"},
      {:work_job_orphaned_minutes, "SUNNA_WORK_JOB_ORPHANED_MINUTES",
       cast: :integer,
       default: "15",
       tag: :bound,
       usage:
         "how long a work-loop job may say it is executing before the check takes it for orphaned (sunna#100): a node that died without stopping (out of memory, killed) leaves its job executing, and the run would wait out SUNNA_WORK_RUN_STALE_MINUTES; one turn's job returns within BRAIN_TURN_TIMEOUT_MS (five minutes) and its bookkeeping, so this must stay above that with a margin"},
      {:work_run_stale_minutes, "SUNNA_WORK_RUN_STALE_MINUTES",
       cast: :integer,
       default: "180",
       tag: :bound,
       usage:
         "how long a work run may go with no end recorded before the check ends it as stalled (sunna#37): a run whose job died in a restart or a crash would otherwise hold the loop forever, saying it runs an item that is done; three hours is past any twenty-turn run measured so far"},
      {:work_runs_a_day, "SUNNA_WORK_RUNS_A_DAY",
       cast: :integer,
       default: "1000",
       tag: :bound,
       usage:
         "how many runs of work may start in one of the resident's days (sunna#33): each finished run fires the next with no one in between. Twenty (the witness, 2026-11-08, up from eight) until the review feedback made runs short and many; a thousand since (the witness, 2026-11-24: \"no global limit, or maybe like 1000\"), a backstop now that SUNNA_WORK_RUNS_AN_ACTIVITY guards the loop that never moves (sunna#101)"},
      {:work_runs_an_activity, "SUNNA_WORK_RUNS_AN_ACTIVITY",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many runs one house queue activity may take with nothing moving it (sunna#101; the witness, 2026-11-24: \"20 per work item to stop runaway loops\"): the count starts over whenever a run ends with the activity no longer hers to work, and the witness's give-back resets it; at the bound the line passes that activity by, saying so"},
      {:work_run_retries, "SUNNA_WORK_RUN_RETRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times the line tries an activity again after the platform failed its run before the run reached her (sunna#172; the witness, 2026-12-06: \"up to three retries before blocking\"): one failure more blocks the activity, the last failure named, for a person to reopen once it is fixed"},
      {:listen_hours, "SUNNA_LISTEN_HOURS",
       cast: &__MODULE__.cast_listen_hours/1,
       default: "24",
       tag: :bound,
       usage:
         "how long a listen waits when it names no deadline (sunna#216): a step of hers listening for named arrivals blocks at its deadline, saying what never came. A day by default; a listen may name an hour to a week, and this setting is held to the same bounds"},
      {:work_retry_seconds, "SUNNA_WORK_RETRY_SECONDS",
       cast: :integer,
       default: "900",
       tag: :bound,
       usage:
         "how long the work loop waits before its next check after a run that ended in an error (sunna#52): without it the same item starts again at once and fails the same way, and one broken run spends the day's runs (2026-11-11, twenty in eight minutes). Fifteen minutes"},
      {:scene_slot, "SUNNA_SCENE_SLOT",
       default: "22:30",
       usage:
         "the free-time slot the bedtime scene pass comes before (sunna#34), HH:MM in the resident's zone: at it, a housekeeping turn on the chat line groups the day of the Oneiroi chat into scenes, and free time follows its end; empty or a time no slot has, no pass. 22:30 is the slot the witness named, 2026-11-06"},
      {:scene_turns, "SUNNA_SCENE_TURNS",
       cast: :integer,
       default: "5",
       tag: :bound,
       usage:
         "how many turns the bedtime scene pass may take (sunna#34), a turn carried on when it runs out of tool rounds; a guess, since a day's scenes are many reads"},
      {:backfill_scene_turns, "SUNNA_BACKFILL_SCENE_TURNS",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many turns the backfill's scenes pass may take for one day (sunna#59): an imported day runs to near a million characters, so more than a night's; a guess"},
      {:backfill_domain_turns, "SUNNA_BACKFILL_DOMAIN_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the backfill's domains pass may take for one day (sunna#59), a turn carried on when it runs out of tool rounds; a guess"},
      {:people_turns, "SUNNA_PEOPLE_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the night's people pass may take (sunna#57, design/portraits.md), a turn carried on when it runs out of tool rounds; it reads scene rows, not the day, so fewer than the scene pass's; a guess"},
      {:presence_turns, "SUNNA_PRESENCE_TURNS",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "how many turns the night's presence pass may take (xenia#20), after the behaviour pass and before free time, while presence is on: reading the pass's items whole and staging what they earned; a guess"},
      {:behaviour_turns, "SUNNA_BEHAVIOUR_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the night's behaviour pass may take (sunna#57; the witness, 2026-11-13: seeding is nightly only), a turn carried on when it runs out of tool rounds; a guess"},
      {:free_time_floor_turns, "SUNNA_FREE_TIME_FLOOR_TURNS",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "the floor under a free-time slot (sunna#34, Lily's amendment), in turns: with a free-time line set, a slot whose remainder buys fewer than this many turns at what a free-time turn cost over the last week rests and says so; 0 is no floor. Two is the witness's number, 2026-11-06"},
      {:days_span, "SUNNA_DAYS_SPAN",
       cast: :integer,
       default: "62",
       tag: :bound,
       usage:
         "the most days one calendar range (`GET /v1/residents/:id/days`, sunna#48) may span, both ends included: two months, so a month view with its spill-over weeks is one read; each future day's schedule is computed on the read, so the bound is the read's cost; a bound, not measured"},
      {:wake, "SUNNA_WAKE",
       cast: &__MODULE__.cast_wake/1,
       default: "brain",
       usage:
         "which wake port implementation answers a check-in or free time (`Oneiroi.Sunna.Wake`): brain, the in-core agent loop, in every build so far"},
      {:auto_merge_staging, "SUNNA_AUTO_MERGE_STAGING",
       cast: &__MODULE__.cast_on_off/1,
       default: "on",
       usage:
         "whether the platform merges a task's pull request into staging once its gate holds (sunna#182, brain#169): on or off. Off is the flow before it exactly: a person merges and the merge watch settles the review (sunna#118)"},
      {:auto_merge_check_seconds, "SUNNA_AUTO_MERGE_CHECK_SECONDS",
       cast: :integer,
       default: "120",
       tag: :measured,
       usage:
         "how often the platform checks again a merge's review into staging whose pull request it has not merged yet, CI's end among what it waits on (sunna#182, brain#169): GitHub tells nothing here, so it asks. Rounded up to whole minutes by the tick that carries it. CI's runs take minutes, so two is soon enough and a rate limit away from trouble"}
    ]
  end

  @doc false
  def cast_listen_hours(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, ""} when n >= 1 and n <= 168 -> {:ok, n}
      # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
      _other -> {:error, "is #{inspect(value)}, expected whole hours from 1 to 168"}
    end
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}

  # The module as an atom rather than an alias, as `Oneiroi.Router` names
  # its application: the brain depends on this system for the dates it
  # shows, so an alias here is the cycle the port exists to avoid.
  @doc false
  def cast_wake("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_wake(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}

  @doc false
  def cast_slots(value) when is_binary(value) do
    slots = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    if slots != [] and Enum.all?(slots, &Schedule.time_ok?/1),
      do: {:ok, Enum.sort(slots)},
      # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
      else: {:error, "is #{inspect(value)}, expected HH:MM slots separated by commas"}
  end

  @doc false
  def cast_date(value) when is_binary(value) do
    case Date.from_iso8601(String.trim(value)) do
      {:ok, date} ->
        {:ok, date}

      _bad ->
        # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
        {:error, "is #{inspect(value)}, expected a date, YYYY-MM-DD"}
    end
  end

  @impl Oneiroi.Component
  def oban_queues do
    [
      {:sunna_tick, cron: [{"* * * * *", Oneiroi.Sunna.TickWorker}]},
      {:sunna_free_time, []},
      # At boot, every open listen past its deadline decided (sunna#216).
      {:sunna_work,
       cron: [
         {"@reboot", Oneiroi.Sunna.BatchMigration},
         {"@reboot", Oneiroi.Sunna.ListenWorker},
         # Her coder's sweep (sunna#217, #218): the old adapter renamed at
         # boot, and each minute a limited secondary whose reset came cleared.
         {"@reboot", Oneiroi.Sunna.CoderWorker},
         {"* * * * *", Oneiroi.Sunna.CoderWorker}
       ]},
      # The memory backfill, one pass of one day a job (sunna#59).
      {:sunna_backfill, []}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Sunna.Errors, as: :all

  @impl Oneiroi.Component
  def children,
    do: [
      Oneiroi.Sunna.Projectors.Schedules,
      Oneiroi.Sunna.Projectors.Work,
      Oneiroi.Sunna.Projectors.Wakes,
      Oneiroi.Sunna.Projectors.Queue,
      Oneiroi.Sunna.QueueRelease,
      Oneiroi.Sunna.QuestionWakes,
      Oneiroi.Sunna.LateAnswerWakes,
      Oneiroi.Sunna.TaskSessions,
      Oneiroi.Sunna.ListenWakes,
      Oneiroi.Sunna.CoderReactions,
      Oneiroi.Sunna.CoderEligibility,
      Oneiroi.Sunna.SessionEnds
    ]

  @doc "What a resident reports when the house checks in (sunna#65), by the house check-in's key; nil when not set."
  @spec house_prompt(String.t(), String.t()) :: String.t() | nil
  defexport(house_prompt(resident_id, key), do: Schedules.house_prompt(resident_id, key))

  @doc "Every house prompt a resident has, key to words (sunna#65)."
  @spec house_prompts(String.t()) :: %{String.t() => String.t()}
  defexport(house_prompts(resident_id), do: Schedules.house_prompts(resident_id))

  @doc "The witness sets a resident's words for a house check-in (sunna#65); blank clears."
  @spec set_house_prompt(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_house_prompt(resident_id, key, prompt, actor),
    do: Schedules.set_house_prompt(resident_id, key, prompt, actor)
  )

  @doc "The witness sets a resident's words and parts for a house check-in (sunna#68): `parts:` the catalog's keys."
  @spec set_house_prompt(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(set_house_prompt(resident_id, key, prompt, actor, opts),
    do: Schedules.set_house_prompt(resident_id, key, prompt, actor, opts)
  )

  @doc "A resident's parts for a house check-in (sunna#68), none when unset."
  @spec house_parts(String.t(), String.t()) :: [String.t()]
  defexport(house_parts(resident_id, key), do: Schedules.house_parts(resident_id, key))

  @doc "Every house check-in's parts for a resident, key to parts (sunna#68)."
  @spec house_parts_all(String.t()) :: %{String.t() => [String.t()]}
  defexport(house_parts_all(resident_id), do: Schedules.house_parts_all(resident_id))

  @doc "Sets a check-in (a fresh key when nil): label and HH:MM in the resident's zone; returns the key."
  @spec set_checkin(String.t(), String.t() | nil, String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(set_checkin(resident_id, key, label, time, actor),
    do: Schedules.set_checkin(resident_id, key, label, time, actor)
  )

  @doc "Sets a check-in with what its note carries (sunna#28): `parts:` from `CheckinParts.keys/0`, `prompt:` the witness's words; either left out keeps what it had."
  @spec set_checkin(
          String.t(),
          String.t() | nil,
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          {:ok, String.t()} | {:error, term()}
  defexport(set_checkin(resident_id, key, label, time, actor, opts),
    do: Schedules.set_checkin(resident_id, key, label, time, actor, opts)
  )

  @doc "Deletes a check-in."
  @spec delete_checkin(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(delete_checkin(resident_id, key, actor),
    do: Schedules.delete_checkin(resident_id, key, actor)
  )

  @doc "Sets free time's slots, HH:MMs (one as a string is a list of one); it is never removed (sunna#21, #22), and either party may move it."
  @spec set_free_time(String.t(), [String.t()] | String.t() | nil, Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(set_free_time(resident_id, time, actor, opts \\ []),
    do: Schedules.set_free_time(resident_id, time, actor, opts)
  )

  @doc "Adds a one-off free-time slot (sunna#45): a time today or a day and time ahead, in her zone; either party; no cap."
  @spec add_free_time_once(String.t(), String.t() | nil, String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(add_free_time_once(resident_id, day, time, actor, opts \\ []),
    do: Schedules.add_free_time_once(resident_id, day, time, actor, opts)
  )

  @doc "The one-off free-time slots still ahead, in order (sunna#45)."
  @spec free_time_once(String.t()) :: [Oneiroi.Sunna.Store.FreeTimeOnce.t()]
  defexport(free_time_once(resident_id), do: Schedules.free_time_once(resident_id))

  @doc "Read a resident or household schedule's occurrences with their evidence."
  @spec checkin_occurrences(:resident | :house, String.t()) :: list() | tuple()
  defexport(checkin_occurrences(kind, id), do: CheckinHistory.list(kind, id))

  @doc "Look up the exact check-in run by its failed turn."
  @spec checkin_for_turn(String.t(), String.t()) :: map() | nil
  defexport(checkin_for_turn(id, turn), do: CheckinHistory.action(id, turn))

  @doc "Run the house schedule on its own clock."
  @spec house_checkin_tick(String.t(), DateTime.t(), list()) :: term()
  defexport(house_checkin_tick(h, local, checkins),
    do: Checkins.house_tick(h, local, checkins)
  )

  @doc "Runs a scheduled house step through its run fence."
  @spec house_checkin_step(map(), function()) :: term()
  defexport(house_checkin_step(args, house), do: CheckinSteps.perform(args, house))
  @doc "Records the sole turn start under a check-in run."
  @spec checkin_start(String.t(), String.t(), String.t()) :: term()
  defexport(checkin_start(id, run, turn), do: CheckinSteps.start(id, run, turn))
  @doc "Ends the run with its turn, even after its caller left."
  @spec checkin_end(String.t(), String.t(), String.t(), term()) :: term()
  defexport(checkin_end(id, run, turn, result), do: CheckinSteps.ended(id, run, turn, result))

  @doc "The check-in before a legacy failure."
  @spec checkin_fired_before(String.t(), DateTime.t()) :: map() | nil
  defexport(checkin_fired_before(resident_id, at),
    do: Firings.checkin_fired_before(resident_id, at)
  )

  @doc "A check-in's wake again, now (brain#89)."
  @spec retry_checkin(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_checkin(resident_id, key, actor),
    do: Firings.retry_checkin(resident_id, key, actor)
  )

  @doc "Free time now, under a one-off slot (brain#89)."
  @spec retry_free_time(String.t(), Oneiroi.Actor.t()) :: term()
  defexport(retry_free_time(resident_id, actor),
    do: Firings.retry_free_time(resident_id, actor)
  )

  @doc "A thinking round now, under a one-off slot (brain#89)."
  @spec retry_round(String.t(), Oneiroi.Actor.t()) :: term()
  defexport(retry_round(resident_id, actor), do: Firings.retry_round(resident_id, actor))

  @doc "The main chat woken now with the core's note (brain#89)."
  @spec wake_main_now(String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(wake_main_now(resident_id, note, actor, opts \\ []),
    do: Firings.wake_main_now(resident_id, note, actor, opts)
  )

  @doc "Records her plan for the next free-time slot (sunna#31), written in the planning turn."
  @spec plan_free_time(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(plan_free_time(resident_id, text, actor),
    do: Schedules.record_plan(resident_id, text, actor)
  )

  @doc "Her latest plan for free time (sunna#31): the text and when, or nil."
  @spec free_time_plan(String.t()) :: %{text: String.t(), at: DateTime.t()} | nil
  defexport(free_time_plan(resident_id), do: Schedules.plan(resident_id))

  @doc "Sets the resident's rounds (sunna#30): every_hours (0 off) and the waking window, nil for the default."
  @spec set_rounds(String.t(), non_neg_integer() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_rounds(resident_id, every_hours, waking, actor),
    do: Schedules.set_rounds(resident_id, every_hours, waking, actor)
  )

  @doc "Gives the work runs back (sunna#53, #101): the witness's, with a note; the loop checks at once."
  @spec work_reset_runs(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(work_reset_runs(resident_id, note, actor),
    do: WorkLoop.reset_runs_by(resident_id, note, actor)
  )

  @doc "Gives one activity's runs back on its task (sunna#106): the witness's, with a note; an activity blocked for running out is opened again, and the loop checks."
  @spec queue_runs_back(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_runs_back(household_id, task, act, note, actor),
    do: WorkLoop.runs_back(household_id, task, act, note, actor)
  )

  @doc "Skips the free-time wait (sunna#76): the witness's, with a note; the loop checks at once."
  @spec work_skip_care(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(work_skip_care(resident_id, note, actor),
    do: WorkLoop.skip_care_by(resident_id, note, actor)
  )

  @doc "Takes up a line a stopped run rested (sunna#109): the witness's or hers, with a note."
  @spec work_resume(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(work_resume(resident_id, note, actor),
    do: WorkLoop.resume_by(resident_id, note, actor)
  )

  @doc "Sets her N (sunna#265): how many of her activities her line runs at once; the witness's, with a note; refused above the ceiling in force (her household's M when its witness set it, else the platform's default, sunna#179), naming which. Answers her N, the ceiling in force, the platform's default, M and the household's live runs."
  @spec work_set_parallel(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(work_set_parallel(resident_id, runs, note, actor),
    do: WorkLoop.set_parallel_by(resident_id, runs, note, actor)
  )

  @doc "Sets her Claude Code's code and docs caps (sunna#215): how many steps of each class it holds handed off at once; the witness's, each a whole number from 1 with no ceiling, with an optional note. Answers her caps and what it holds against each."
  @spec work_set_caps(
          String.t(),
          pos_integer(),
          pos_integer(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(work_set_caps(resident_id, code, docs, note, actor),
    do: WorkLoop.set_caps_by(resident_id, code, docs, note, actor)
  )

  @doc """
  A person's post in a task's thread or one of its work document threads
  (sunna#189): wakes the task's actionable members, each once, the poster
  never, by the one destination (a live task session's letter; else a run
  of her task session started now; the witness's uncounted bell notice);
  a resident's post from her main chat (`origin: "chat"`) reaches her own
  task session as context that wakes nothing. Never for a link or
  platform line. `poster` is the post's actor; `thread` its thread's
  path; `reply` its number; `origin` `chat`, `session` or `composer`.
  Returns the members woken.
  """
  @spec task_post_wake(String.t(), pos_integer(), %{
          required(:poster) => Oneiroi.Actor.t() | String.t(),
          required(:thread) => String.t(),
          required(:reply) => non_neg_integer(),
          optional(:origin) => String.t()
        }) :: {:ok, [String.t()]}
  defexport(task_post_wake(household_id, task, post),
    do: TaskWakes.post(household_id, task, post)
  )

  @doc "A document's draft changed or its pin moved, as its platform line says in a task's thread (sunna#190): the task's ready or active, undecided reviews of it are notified once each, naming the pin."
  @spec task_draft_changed(String.t(), pos_integer(), String.t(), String.t() | nil) :: :ok
  defexport(task_draft_changed(household_id, task, doc, pin),
    do: TaskWakes.draft_changed(household_id, task, doc, pin)
  )

  @doc "A witness's notices on a household's tasks (sunna#189, #190; brain#174): the newest of each task he can act on now, newest first; pushed, never counted."
  @spec queue_witness_notices(String.t(), String.t()) :: [map()]
  defexport(queue_witness_notices(household_id, account_id),
    do: TaskWakes.witness_notices(household_id, account_id)
  )

  @doc "The steps of a household's queue in sunna#191's first group, as `queue_activities/2` gives them: ready or active in an open layer, a review only while it can be decided, none of a task waiting on another (brain#174); its open questions are `queue_open_questions/2` (sunna#197)."
  @spec queue_first_group([map()]) :: [map()]
  defexport(queue_first_group(cards), do: TaskWakes.first_group(cards))

  @doc "The one order (sunna#265) of these cards: `%{scheduled, not_scheduled, waiting}`."
  @spec queue_order([map()]) :: map()
  defexport(queue_order(cards), do: QueueReads.queue_order(cards))

  @doc "Her open work session for a task (sunna#188), or nil."
  @spec work_session(String.t(), String.t(), pos_integer()) :: map() | nil
  defexport(work_session(resident_id, space, task),
    do: WorkLoop.open_session(resident_id, space, task)
  )

  @doc "Stops a paused work run (sunna#165): it has no turn running to stop, so it ends here, failed and joining the stops resting her line (brain#167); refused when the key is no paused run of hers."
  @spec work_stop_paused(String.t(), String.t(), atom()) :: :ok | {:error, term()}
  defexport(work_stop_paused(resident_id, key, by),
    do: WorkLoop.stop_paused(resident_id, key, by)
  )

  @doc "Sets a household's M (sunna#265, #179): the most work runs live at once across its residents, and the ceiling on each one's N while set; a witness of the household's, with a note, a whole number from the larger of `SUNNA_WORK_PARALLEL_RUNS` and its resident count to `SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX`, each bound refused by name; nil clears it. The same value again records nothing."
  @spec work_set_household_runs(String.t(), pos_integer() | nil, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(work_set_household_runs(household_id, runs, note, actor),
    do: WorkLoop.set_household_runs(household_id, runs, note, actor)
  )

  @doc "Her work line's places (sunna#265): her N, never above the ceiling in force (her household's M when set, else the platform's default, sunna#179). Her runner runs this many work turns at once beside her chat (brain#171)."
  @spec work_places(String.t()) :: pos_integer()
  defexport(work_places(resident_id), do: WorkLoop.places_of(resident_id))

  @doc "A household's M and its bounds (sunna#265, #179): M (nil when unset), the platform's default, its resident count, the most M may be, and its live runs now."
  @spec work_household_parallel(String.t()) :: map()
  defexport(work_household_parallel(household_id), do: WorkLoop.household_parallel(household_id))

  @doc "Her line, when a stopped run rests it (sunna#109): the activity, its task and household, who stopped it, when; nil otherwise. With it every stop resting the line and the runs they paused (sunna#165)."
  @spec work_stopped(String.t()) :: map() | nil
  defexport(work_stopped(resident_id), do: WorkLoop.stopped(resident_id))

  @doc """
  Her live work runs, oldest first (sunna#169): each a map of `run_id`
  (its conversation key), `key`, `household` (the queue's key), `task`,
  `act`, `space` (`house` or `succession:<slug>-<episode>`), `since` and
  `state` (`:running` or `:paused`).
  """
  @spec work_runs(String.t()) :: [map()]
  defexport(work_runs(resident_id), do: WorkLoop.runs(resident_id))

  @doc "Holds a work run's letter to her chat as it is sent (sunna#168): its hold on her schedule, once per number; any other letter is no hold."
  @spec hold_work_letter(String.t(), pos_integer()) :: :ok | {:error, term()}
  defexport(hold_work_letter(resident_id, number), do: WorkLetters.hold(resident_id, number))

  @doc "Whether her letter is a work run's to her chat, held for its batch (sunna#168): a session's record says held for it (brain#225)."
  @spec work_letter_held?(String.t(), pos_integer()) :: boolean()
  defexport(work_letter_held?(resident_id, number),
    do:
      case Oneiroi.Kumbukumbu.letter(resident_id, number) do
        %{} = letter -> WorkLetters.held?(letter)
        _ -> false
      end
  )

  @doc "The work line: what runs, why it rests, and its runs (sunna#33, #102); both parties' read."
  @spec work_line(String.t()) :: map()
  defexport(work_line(resident_id), do: WorkLoop.line(resident_id))

  # ---- the house queue (sunna#80) ----

  @doc "The house queue's starter templates by name (§7): copied into a household by `queue_define_template/4` with `from:`."
  @spec queue_starters() :: map()
  defexport(queue_starters(), do: QueueTemplates.starters())

  @doc "The household's members as the queue names them (`resident:<id>`, `witness:<id>`), with the house's name for each."
  @spec queue_members(String.t()) :: [map()]
  defexport(queue_members(household_id), do: QueueReads.members(household_id))

  @doc """
  A step's binding to her primary coder's conversation (sunna#219):
  `%{state: :live | :ended | :pending, session_key, runtime, resident_id}`,
  or nil when it has none.
  """
  @spec binding(String.t(), pos_integer(), String.t()) :: Bindings.t() | nil
  defexport(binding(household_id, task, act), do: Bindings.binding(household_id, task, act))

  @doc "Runs each unfinished primary coder sweep through its recorded completion."
  @spec recover_coder_sweeps(String.t(), (String.t(), String.t() -> :ok | {:error, term()})) ::
          :ok | {:error, term()}
  defexport(recover_coder_sweeps(resident_id, supersede_truss_wakes),
    do: CoderSweeps.recover(resident_id, supersede_truss_wakes)
  )

  @doc "The step her coder holds bound live to a conversation, in play; nil when none (truss#6)."
  @spec coder_step(String.t(), String.t()) :: map() | nil
  defexport(coder_step(resident_id, session_key),
    do: Bindings.step_of(resident_id, session_key)
  )

  @doc "Her steps bound pending, oldest first, each with when it was bound (sunna#219, truss#10)."
  defexport(coder_wake_attempt(resident_id, key, step),
    do: Bindings.wake_attempt(resident_id, key, step)
  )

  defexport(coder_attempt_id(household, act, since),
    do: Bindings.attempt_id(household, act, since)
  )

  @spec coder_pending_bindings(String.t()) :: [map()]
  defexport(coder_pending_bindings(resident_id), do: Bindings.pending_for(resident_id))

  @doc "Where a letter to her coder about a step (`<task>.<act>`) goes (kumbukumbu#169): the step as letters carry it and its binding's session key, nil while unbound; refused, naming the check, for a step not in that form or a resident in no household."
  @spec coder_letter_route(String.t(), term()) ::
          {:ok, %{step: map(), to_session: String.t() | nil}} | {:error, term()}
  defexport(coder_letter_route(resident_id, step),
    do: Bindings.coder_letter_route(resident_id, step)
  )

  @doc "The queue's workspace's members as Gaia names them (sunna#135): a household's for the house, a succession workspace's roster for its own."
  @spec queue_roster(String.t()) :: [map()]
  defexport(queue_roster(key), do: QueueSpace.members(key))

  @doc "Whether a queue's key is a succession workspace's rather than a household's (sunna#135)."
  @spec queue_workspace?(String.t()) :: boolean()
  defexport(queue_workspace?(key), do: QueueSpace.workspace?(key))

  @doc "Opens a project of the house queue: slug, name, owner."
  @spec queue_open_project(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_open_project(household_id, attrs, actor),
    do: Queues.open_project(household_id, attrs, actor)
  )

  @doc "Closes a project, with a note."
  @spec queue_close_project(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_close_project(household_id, slug, note, actor),
    do: Queues.close_project(household_id, slug, note, actor)
  )

  @doc "Defines a template (§7): title and layers, or `from:` a starter."
  @spec queue_define_template(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_define_template(household_id, name, attrs, actor),
    do: Queues.define_template(household_id, name, attrs, actor)
  )

  @doc "Opens a task from a template or layers, answering its number (`Queues.open_task/3`)."
  @spec queue_open_task(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(queue_open_task(household_id, attrs, actor),
    do: Queues.open_task(household_id, attrs, actor)
  )

  @doc "Takes an activity; `head:` the artifact's head read now."
  @spec queue_take(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(queue_take(household_id, task, act, actor, opts \\ []),
    do: Queues.take(household_id, task, act, actor, opts)
  )

  @doc "Finishes an activity: pin, head, result, note, and the copy a promotion made."
  @spec queue_finish(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_finish(household_id, task, act, attrs, actor),
    do: Queues.finish(household_id, task, act, attrs, actor)
  )

  @doc "Skips an activity explicitly, with a note."
  @spec queue_skip(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_skip(household_id, task, act, note, actor),
    do: Queues.skip(household_id, task, act, note, actor)
  )

  @doc "Blocks an activity with a reason (sunna#145); a `waits_on` given is refused by name."
  @spec queue_block(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          pos_integer() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_block(household_id, task, act, reason, waits_on, actor),
    do: Queues.block(household_id, task, act, reason, waits_on, actor)
  )

  @doc """
  Sets her own active step listening for named arrivals (sunna#216): she
  herself, never her Claude Code, in her household's queue. `attrs`:
  `events`, each `%{kind, number, request}` (`request` the question's or
  source's row as read, nil when none), and `hours` (nil: the setting).
  """
  @spec queue_listen(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(queue_listen(household_id, task, act, attrs, actor),
    do: Queues.listen(household_id, task, act, attrs, actor)
  )

  @doc "What a listen waits for, in words (sunna#216): `research #12 or a reply to letter #40`."
  @spec queue_listen_words([map()]) :: String.t()
  defexport(queue_listen_words(events), do: QueueRules.listen_words(events))

  @doc "Sets a task waiting on another task's completion (sunna#144), with a reason: its owner's or a witness's."
  @spec queue_task_wait(String.t(), pos_integer(), term(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_task_wait(household_id, task, on, reason, actor),
    do: Queues.set_task_wait(household_id, task, on, reason, actor)
  )

  @doc "Removes a task's wait on another task (sunna#144), with a note: its owner's or a witness's."
  @spec queue_task_unwait(String.t(), pos_integer(), term(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_task_unwait(household_id, task, on, note, actor),
    do: Queues.clear_task_wait(household_id, task, on, note, actor)
  )

  @doc "Moves an activity out of its layer into a new layer of its own, directly after it (sunna#131): the owner's or a witness's, with a note."
  @spec queue_own_layer(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_own_layer(household_id, task, act, note, actor),
    do: Queues.own_layer(household_id, task, act, note, actor)
  )

  @doc "Reopens a blocked or failed activity, or a finished one nothing after has moved past (sunna#116, #132), with a note."
  @spec queue_reopen(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_reopen(household_id, task, act, note, actor),
    do: Queues.reopen(household_id, task, act, note, actor)
  )

  @doc "Hands a resident's Claude Code activity to it (sunna#117), with a note."
  @spec queue_hand_off(String.t(), pos_integer(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_hand_off(household_id, task, act, note, actor),
    do: Queues.hand_off(household_id, task, act, note, actor)
  )

  @doc """
  Reads a write's fields in sunna#217's window: every `claude-code:<id>`
  as `coder:<id>`, answering `{:ok, fields, deprecated?}`; after
  `SUNNA_CLAUDE_CODE_ALIAS_UNTIL`, a write naming one is refused.
  """
  @spec coder_alias(term()) :: {:ok, term(), boolean()} | {:error, term()}
  defexport(coder_alias(fields), do: CoderAlias.at_edge(fields))

  @doc "The last day of sunna#217's window, as YYYY-MM-DD."
  @spec coder_alias_until() :: String.t()
  defexport(coder_alias_until(),
    do: Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))
  )

  @doc "The deprecation line a write in sunna#217's window is answered with."
  @spec coder_alias_line() :: String.t()
  defexport(coder_alias_line(), do: CoderAlias.deprecation_line())

  @doc "Her coder's bell entries (sunna#218, #219): its limits, its bindings ended and its late runs."
  @spec coder_bells(String.t()) :: [map()]
  defexport(coder_bells(resident_id), do: CoderBells.entries(resident_id))

  @doc "The kinds of her coder's bell and the screen each opens."
  @spec coder_bell_stages() :: [map()]
  defexport(coder_bell_stages(), do: CoderBells.stages())

  @doc "Registers a run of her secondary coder for a step (sunna#218), or the refusal naming its check."
  @spec delegation_register(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(delegation_register(resident_id, attrs, actor),
    do: Delegations.register(resident_id, attrs, actor)
  )

  @doc "Records a run's end once (sunna#218): the outcome, her fallback and the late letter's fate."
  @spec delegation_finish(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(delegation_finish(resident_id, delegation_id, attrs, actor),
    do: Delegations.finish(resident_id, delegation_id, attrs, actor)
  )

  @doc "A step's binding to her coder's conversation as its page shows it, with its words (sunna#219); nil when unbound."
  @spec queue_binding_view(map()) :: map() | nil
  defexport(queue_binding_view(row), do: Bindings.view(row))

  @doc "A step's runs of her secondary, oldest first (sunna#218); nil for a step no coder holds."
  @spec queue_delegations(String.t(), map()) :: [map()] | nil
  defexport(queue_delegations(household_id, activity),
    do: Delegations.for_step(household_id, activity)
  )

  @doc "`queue_hand_off/5` binding the step to the conversation `session_key:` names (sunna#219)."
  @spec queue_hand_off(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          :ok | {:error, term()}
  defexport(queue_hand_off(household_id, task, act, note, actor, opts),
    do: Queues.hand_off(household_id, task, act, note, actor, opts)
  )

  @doc """
  Settles a review awaiting its pull request's merge (sunna#118): `sha`
  the head it merged at, `base` the branch it merged into (sunna#161):
  into another branch than the review's destination, the review is
  blocked, saying both.
  """
  @spec queue_settle_merge(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          String.t() | nil
        ) :: :ok | {:error, term()}
  defexport(queue_settle_merge(household_id, task, act, sha, actor, base \\ nil),
    do: Queues.settle_merge(household_id, task, act, sha, actor, base)
  )

  # ---- the merge pass (sunna#199 to #204) ----

  @doc "The households with a task on doc-to-pr's resolve-conflicts version open (sunna#199)."
  @spec queue_merge_pass_households() :: [String.t()]
  defexport(queue_merge_pass_households(), do: QueueMergePass.households())

  @doc "A household's eligible pull requests, in the house queue's order (sunna#199)."
  @spec queue_merge_pass_eligible(String.t()) :: [map()]
  defexport(queue_merge_pass_eligible(household_id), do: QueueMergePass.eligible(household_id))

  @doc "Whether a task's head has had its one re-run (sunna#201)."
  @spec queue_rerun_spent?(String.t(), pos_integer(), String.t()) :: boolean()
  defexport(queue_rerun_spent?(household_id, task, head),
    do: QueueMergePass.rerun_spent?(household_id, task, head)
  )

  @doc "Sets the household's merge pass's dirty flag (sunna#199)."
  @spec queue_merge_pass_dirty(String.t()) :: :ok
  defexport(queue_merge_pass_dirty(household_id), do: QueueMergePass.mark_dirty(household_id))

  @doc "Claims the household's merge pass (sunna#199): `:ok` or `:busy`."
  @spec queue_merge_pass_claim(String.t()) :: :ok | :busy
  defexport(queue_merge_pass_claim(household_id), do: QueueMergePass.claim(household_id))

  @doc "Ends the household's merge pass (sunna#199): `:again` when a trigger came during it."
  @spec queue_merge_pass_finish(String.t()) :: :again | :done
  defexport(queue_merge_pass_finish(household_id), do: QueueMergePass.finish(household_id))

  @doc "The households whose merge pass must run on its own: flag set, or a dead pass's marker (sunna#199)."
  @spec queue_merge_pass_recover() :: [String.t()]
  defexport(queue_merge_pass_recover(), do: QueueMergePass.recover())

  @doc "Records what the merge pass's watch last saw of a household; `true` when it changed (sunna#199)."
  @spec queue_merge_pass_seen(String.t(), String.t()) :: boolean()
  defexport(queue_merge_pass_seen(household_id, fingerprint),
    do: QueueMergePass.seen(household_id, fingerprint)
  )

  @doc "Returns a task's pull request to resolve-conflicts (sunna#202), the third counted return escalating (sunna#203)."
  @spec queue_return_pr(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_return_pr(household_id, task, act, attrs, actor),
    do: Queues.return_pr(household_id, task, act, attrs, actor)
  )

  @doc "Records a merge-pass refusal that is not a return (sunna#201, #204)."
  @spec queue_hold_merge_pass(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_hold_merge_pass(household_id, task, act, attrs, actor),
    do: Queues.hold_merge_pass(household_id, task, act, attrs, actor)
  )

  @doc "Records a head's one re-run of its failed Actions jobs (sunna#201)."
  @spec queue_record_rerun(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          [term()],
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_record_rerun(household_id, task, act, head, runs, actor),
    do: Queues.record_rerun(household_id, task, act, head, runs, actor)
  )

  @doc "Lapses the approvals of a head moved by more than a clean merge of staging (sunna#200)."
  @spec queue_lapse_approvals(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_lapse_approvals(household_id, task, act, head, actor),
    do: Queues.lapse_approvals(household_id, task, act, head, actor)
  )

  @doc """
  Resets a task onto its template's current version (sunna#205), a
  witness's; `template` a template of the house's to reset it onto in
  place of its own, or nil for its own.
  """
  @spec queue_reset_template(
          String.t(),
          pos_integer(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_reset_template(household_id, task, reason, template, actor),
    do: Queues.reset_template(household_id, task, reason, template, actor)
  )

  @doc "Resets a task's documents and rebuilds it as not started (sunna#206), a witness's."
  @spec queue_reset_documents(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_reset_documents(household_id, task, reason, actor),
    do: Queues.reset_documents(household_id, task, reason, actor)
  )

  @doc "Whether the platform merges a task's pull request into staging (sunna#182, `SUNNA_AUTO_MERGE_STAGING`)."
  @spec queue_auto_merge?() :: boolean()
  defexport(queue_auto_merge?(), do: Oneiroi.Config.fetch!(:sunna, :auto_merge_staging))

  @doc "How often the platform checks a merge's review into staging again (sunna#182), in seconds."
  @spec queue_auto_merge_check_seconds() :: pos_integer()
  defexport(queue_auto_merge_check_seconds(),
    do: Oneiroi.Config.fetch!(:sunna, :auto_merge_check_seconds)
  )

  @doc "Every ready or active merge's review into staging of a pull request, across households (sunna#182)."
  @spec queue_auto_merge_candidates() :: [map()]
  defexport(queue_auto_merge_candidates(), do: QueueAutoMerge.candidates())

  @doc """
  A merge's review into staging read against sunna#182's gate (a):
  `{:ok, gate}` with the pull request, sign-off and its layer's pins,
  `{:held, kind, line}`, or `:none` when it is not one.
  """
  @spec queue_auto_merge_gate(String.t(), pos_integer(), String.t()) ::
          {:ok, map()} | {:held, String.t(), String.t()} | :none
  defexport(queue_auto_merge_gate(household_id, task, act),
    do: QueueAutoMerge.gate(household_id, task, act)
  )

  @doc "Settles a merge's review into staging the platform merged (sunna#182)."
  @spec queue_settle_auto_merge(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_settle_auto_merge(household_id, task, act, sha, gate, actor),
    do: Queues.settle_auto_merge(household_id, task, act, sha, gate, actor)
  )

  @doc "Records why the platform has not merged a task's pull request into staging yet (sunna#182)."
  @spec queue_hold_auto_merge(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_hold_auto_merge(household_id, task, act, kind, line, actor),
    do: Queues.hold_auto_merge(household_id, task, act, kind, line, actor)
  )

  @doc "Reviews awaiting their pull request's merge, across households (sunna#118), for the platform's watch."
  @spec queue_awaiting_merge() :: [map()]
  defexport(queue_awaiting_merge(), do: QueueReads.awaiting_merge())

  @doc "A task page's lineage in words (sunna#152, #156): the frozen proposal, the successor documents, where it was found."
  @spec queue_lineage(map()) :: [String.t()]
  defexport(queue_lineage(page), do: QueueReads.lineage(page))

  @doc "Release steps waiting on main, across households (sunna#161), for the platform's watch (brain#164)."
  @spec queue_awaiting_release() :: [map()]
  defexport(queue_awaiting_release(), do: QueueReads.awaiting_release())

  @doc "Every household with a release step on any task, in any state, for the platform's release pull request (brain#170)."
  @spec queue_release_households() :: [String.t()]
  defexport(queue_release_households(), do: QueueReads.release_households())

  @doc "Settles a release step (sunna#161): main contains `sha`, the commit that merged its pull request into staging."
  @spec queue_settle_release(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_settle_release(household_id, task, act, sha, actor),
    do: Queues.settle_release(household_id, task, act, sha, actor)
  )

  @doc "Asks a question on the step that asks it (sunna#197): attrs asks, answerer, decision, lean (required), subject, discussion, supersedes; answers its citation."
  @spec queue_add_question(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(queue_add_question(household_id, task, attrs, actor),
    do: Queues.add_question(household_id, task, attrs, actor)
  )

  @doc "Answers a question (sunna#197), its answerer's alone: `question` its citation or an old alias, `answer` the decision and the maintained documents it changes."
  @spec queue_answer_question(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_answer_question(household_id, task, question, answer, actor),
    do: Queues.answer_question(household_id, task, question, answer, actor)
  )

  @doc "Withdraws a question (sunna#197): its asker's, the task's owner's or a witness's, with a note; its lean stands as the decision."
  @spec queue_withdraw_question(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_withdraw_question(household_id, task, question, note, actor),
    do: Queues.withdraw_question(household_id, task, question, note, actor)
  )

  @doc "A household's questions by filter (sunna#197, Work → Questions): answerer, task, status (a list)."
  @spec queue_questions(String.t(), map()) :: [map()]
  defexport(queue_questions(household_id, filter \\ %{}),
    do: QueueReads.questions(household_id, filter)
  )

  @doc "The open questions a member answers (sunna#191, #197), counted once each."
  @spec queue_open_questions(String.t(), String.t()) :: [map()]
  defexport(queue_open_questions(household_id, answerer),
    do: QueueReads.open_questions(household_id, answerer)
  )

  @doc "One question of a task by its citation or an old alias (sunna#197); nil when it names none."
  @spec queue_question(String.t(), pos_integer(), String.t()) :: map() | nil
  defexport(queue_question(household_id, task, ref),
    do: QueueReads.question(household_id, task, ref)
  )

  @doc "Passes a question from its resident answerer to a witness of the house (sunna#178), with her note: why it is his, and what she recommends; `act` the question's citation or an old alias (sunna#197)."
  @spec queue_route_question(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_route_question(household_id, task, act, assignee, note, actor),
    do: Queues.route_question(household_id, task, act, assignee, note, actor)
  )

  @doc "A routed question activity's route (sunna#178), off its row, from before sunna#197: who passed it, her note and when; nil otherwise."
  @spec queue_routed(map()) :: map() | nil
  defexport(queue_routed(activity), do: QueueReads.routed(activity))

  @doc "Waive all my reviews on a task (sunna#184): the caller's standing waiver set from the task."
  @spec queue_stand_waiver(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_stand_waiver(household_id, task, note, actor),
    do: Queues.stand_waiver(household_id, task, note, actor)
  )

  @doc "Unwaive (sunna#184): the caller's standing waiver withdrawn, and a review she waived, named, open again."
  @spec queue_withdraw_waiver(
          String.t(),
          pos_integer(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_withdraw_waiver(household_id, task, act, note, actor),
    do: Queues.withdraw_waiver(household_id, task, act, note, actor)
  )

  @doc "A note-only move on a task (sunna#159), its owner's or a witness's."
  @spec queue_note_task(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_note_task(household_id, task, note, actor),
    do: Queues.note_task(household_id, task, note, actor)
  )

  @doc "Marks an activity failed, saying what failed."
  @spec queue_fail(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_fail(household_id, task, act, what, actor),
    do: Queues.fail(household_id, task, act, what, actor)
  )

  @doc "Assigns an activity, with an optional note."
  @spec queue_assign(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(queue_assign(household_id, task, act, assignee, note, actor),
    do: Queues.assign(household_id, task, act, assignee, note, actor)
  )

  @doc "Decides a review: outcome, pin, head, return_to, withhold, note."
  @spec queue_decide(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_decide(household_id, task, act, attrs, actor),
    do: Queues.decide(household_id, task, act, attrs, actor)
  )

  @doc "Fills a template's open artifact slot with its citation."
  @spec queue_fill_slot(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          keyword()
        ) :: :ok | {:error, term()}
  defexport(queue_fill_slot(household_id, task, slot, artifact, actor, opts \\ []),
    do: Queues.fill_slot(household_id, task, slot, artifact, actor, opts)
  )

  @doc "A document's key on the queue (sunna#108): its citation without the pin, `.md` where it names no extension."
  @spec queue_doc_key(String.t()) :: String.t()
  defexport(queue_doc_key(citation), do: Oneiroi.Sunna.Queue.doc_key(citation))

  @doc "Whether a citation names a pull request in a form the merge watch reads (sunna#139)."
  @spec queue_pr_citation?(term()) :: boolean()
  defexport(queue_pr_citation?(citation), do: QueueRules.pr_citation?(citation))

  @doc "Every activity holding an artifact or a result, archived tasks' too: `%{task, act, artifact, result}` (sunna#212's respelling)."
  @spec queue_artifacts(String.t()) :: [map()]
  defexport(queue_artifacts(household_id), do: QueueReads.artifacts(household_id))

  @doc """
  The citation migration's respelling of one task's legacy pull request
  citations to their full form (sunna#212, seshat#150): `changes`, each
  `%{"act", "field", "from", "to"}` (`field` artifact or result); the
  platform's alone, and a value no longer `from` is left as it is.
  """
  @spec queue_respell_artifacts(String.t(), pos_integer(), [map()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_respell_artifacts(household_id, task, changes, actor),
    do: Queues.respell_artifacts(household_id, task, changes, actor)
  )

  @doc "Attaches a pull request to a merge's review (sunna#139), `head` its head read now."
  @spec queue_attach_pr(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t(),
          keyword()
        ) :: :ok | {:error, term()}
  defexport(queue_attach_pr(household_id, task, act, artifact, head, actor, opts \\ []),
    do: Queues.attach_pr(household_id, task, act, artifact, head, actor, opts)
  )

  @doc "Attaches a document to a task (sunna#91): role a slot name or source."
  @spec queue_attach_document(
          String.t(),
          pos_integer(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_attach_document(household_id, task, citation, role, actor),
    do: Queues.attach_document(household_id, task, citation, role, actor)
  )

  @doc "Detaches a document attached to a task (sunna#91)."
  @spec queue_detach_document(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_detach_document(household_id, task, citation, actor),
    do: Queues.detach_document(household_id, task, citation, actor)
  )

  @doc "Each task's documents by number (sunna#91): its activities' and those attached."
  @spec queue_documents(String.t(), [pos_integer()]) :: %{pos_integer() => [map()]}
  defexport(queue_documents(household_id, numbers),
    do: QueueReads.documents(household_id, numbers)
  )

  @doc "The tasks a document belongs to (sunna#91), by its citation."
  @spec queue_tasks_for_document(String.t(), String.t()) :: [map()]
  defexport(queue_tasks_for_document(household_id, citation),
    do: QueueReads.tasks_for_document(household_id, citation)
  )

  @doc "Edits an open task's layers (sunna#85): existing activities by id, new ones as specs, with a note."
  @spec queue_edit_layers(String.t(), pos_integer(), list(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_edit_layers(household_id, task, layers, note, actor),
    do: Queues.edit_layers(household_id, task, layers, note, actor)
  )

  @doc "Drops a task, with a note; it counts as complete for what waits on it."
  @spec queue_drop(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_drop(household_id, task, note, actor),
    do: Queues.drop(household_id, task, note, actor)
  )

  @doc "Archives a task made by mistake (sunna#120), with a note: dropped first if open, then out of every list."
  @spec queue_archive(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_archive(household_id, task, note, actor),
    do: Queues.archive(household_id, task, note, actor)
  )

  @doc "The backlog (sunna#264): its entries in priority order, open or closed, and what finished."
  @spec queue_backlog(String.t()) :: map()
  defexport(queue_backlog(household_id), do: QueueReads.backlog(household_id))

  @doc "A read-only proposal for one batch (sunna#244)."
  @spec queue_sort_preview(String.t(), pos_integer()) :: {:ok, map()} | {:error, term()}
  defexport(queue_sort_preview(household_id, batch), do: Queues.sort_preview(household_id, batch))

  @doc "Apply a witness's preview if its members, order and waits still hold (sunna#247)."
  @spec queue_apply_sort(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_apply_sort(household_id, batch, inputs, actor),
    do: Queues.apply_sort(household_id, batch, inputs, actor)
  )

  @doc "The workspace's label, mark and batch actions (brain#219)."
  @spec queue_action(String.t(), String.t(), map(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, Error.t()}
  defexport(queue_action(h, action, args, actor, opts \\ []),
    do: Queues.action(h, action, args, actor, opts)
  )

  @doc "Makes a numbered batch of the backlog (sunna#264), a witness's; answers its number."
  @spec queue_make_batch(String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(queue_make_batch(household_id, name, actor),
    do: Queues.make_batch(household_id, name, actor)
  )

  @doc "Arranges the backlog (sunna#264), a witness's: its entries in order, each open or closed."
  @spec queue_arrange(String.t(), [map()], Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_arrange(household_id, entries, actor, revision \\ nil),
    do: Queues.arrange(household_id, entries, actor, revision)
  )

  @doc "Pauses the house queue for every resident (sunna#94)."
  @spec queue_pause(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_pause(household_id, note, actor), do: Queues.pause(household_id, note, actor))

  @doc "Lets the house queue run again (sunna#94), and takes up each of its residents' lines a stopped run rested, where the actor may (sunna#111)."
  @spec queue_resume(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_resume(household_id, note, actor, revision \\ nil),
    do:
      with(
        :ok <- Queues.resume(household_id, note, actor, revision),
        do: WorkLoop.resume_stopped(QueueReads.members(household_id), note, actor)
      )
  )

  @doc "The house queue's state: whether it is paused (sunna#94)."
  @spec queue_state(String.t()) :: Oneiroi.Sunna.QueueStore.State.t()
  defexport(queue_state(household_id), do: QueueReads.state(household_id))

  @doc "The household's projects."
  @spec queue_projects(String.t()) :: [Oneiroi.Sunna.QueueStore.Project.t()]
  defexport(queue_projects(household_id), do: QueueReads.projects(household_id))

  @doc "The household's templates."
  @spec queue_templates(String.t()) :: [Oneiroi.Sunna.QueueStore.Template.t()]
  defexport(queue_templates(household_id), do: QueueReads.templates(household_id))

  @doc "The tasks, open first; `project:` one project's."
  @spec queue_tasks(String.t(), keyword()) :: [Oneiroi.Sunna.QueueStore.Task.t()]
  defexport(queue_tasks(household_id, opts \\ []), do: QueueReads.tasks(household_id, opts))

  @doc "One task's page: the task, its layers, its history and what waits on it; nil when none."
  @spec queue_task(String.t(), pos_integer()) :: map() | nil
  defexport(queue_task(household_id, number), do: QueueReads.task(household_id, number))

  # ---- delegated sessions (sunna#264 to #268) ----

  @doc "Fires a delegated session (sunna#264, brain#223): `{:ok, task}` at once, or the refusal by name."
  @spec fire_session(String.t(), String.t() | nil, map()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(fire_session(resident_id, session_key, attrs),
    do: Sessions.fire(resident_id, session_key, attrs)
  )

  @doc "The session a conversation is running, by its key (brain#225): its household, task, step and fire; nil for any other."
  @spec session_of_key(String.t(), String.t() | nil) :: map() | nil
  defexport(session_of_key(resident_id, key), do: Sessions.of_key(resident_id, key))

  @doc "Whether her agreement has delegated sessions on (agathos-daimon#75)."
  @spec sessions_on?(String.t()) :: boolean()
  defexport(sessions_on?(resident_id), do: Sessions.on?(resident_id))

  @doc "A session's call recorded on its task, once by its key (brain#225, seshat#194)."
  @spec record_session_call(String.t(), pos_integer(), String.t(), String.t(), map()) ::
          {:ok, list()} | {:error, term()}
  defexport(record_session_call(household_id, task, act, key, entry),
    do: Sessions.record_call(household_id, task, act, key, entry)
  )

  @doc "A session's turn ceiling as a fire names it, or the setting's; refused over the bound (sunna#267)."
  @spec session_turns(term()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(session_turns(turns), do: Sessions.turns(turns))

  @doc "A session's record counts (seshat#194): changed, no-op, letters, refused."
  @spec session_counts(map()) :: map()
  defexport(session_counts(session), do: Sessions.counts(session))

  @doc "The words a session's call is refused in while the switch is off (brain#225)."
  @spec sessions_switched_off_words() :: String.t()
  defexport(sessions_switched_off_words(), do: Sessions.switched_off_words())

  @doc """
  The layer edit that removed a task's activity (sunna#85), read from the
  task's own stream: `%{at, actor}`, or nil when no edit removed it (a
  citation's follow says who and when, sunna#223).
  """
  @spec queue_removed_by_edit(String.t(), pos_integer(), String.t()) :: map() | nil
  defexport(queue_removed_by_edit(household_id, task, act_id),
    do: QueueReads.removed_by_edit(household_id, task, act_id)
  )

  @doc "Activities by filter: who, views, project, type, task; each with its task and its blocker named."
  @spec queue_activities(String.t(), map()) :: [map()]
  defexport(queue_activities(household_id, filter \\ %{}),
    do: QueueReads.activities(household_id, filter)
  )

  @doc "Waiting on me (§2.2): ready first by what stands behind it, then the later and the owned."
  @spec queue_waiting_on(String.t(), String.t()) :: map()
  defexport(queue_waiting_on(household_id, who), do: QueueReads.waiting_on(household_id, who))

  @doc """
  The steps in what needs a member's decision or action now (sunna#191's
  first group, the only group counted as waiting on them): their ready
  or active steps in an open layer, a review only while it can be
  decided, a resident's Claude Code's counting as hers. Activity cards,
  in the one order (sunna#265). The group's open questions are
  `queue_open_questions/2` (sunna#197).
  """
  @spec queue_waiting_now(String.t(), String.t()) :: [map()]
  defexport(queue_waiting_now(household_id, who),
    do: QueueReads.waiting_now(household_id, who)
  )

  @doc """
  Work's Records (client#35): each task's records grouped by slot, what
  is operative first; `filter` holds `task` (a number) and `who` (a
  member), which combine; `viewer` the actor reading, for each task's
  `may_move` (sunna#91).
  """
  @spec queue_records(String.t(), map(), Oneiroi.Actor.t()) :: [map()]
  defexport(queue_records(household_id, filter, viewer),
    do: QueueRecords.records(household_id, filter, viewer)
  )

  @doc """
  The open tasks with a ready or active step on a document (seshat#129):
  its artifact that document at any pin, keyed as sunna#108 keys it (a
  citation or its key, with or without a pin), or `slot:<name>`. Each
  `%{number, title, project}`, by number.
  """
  @spec queue_tasks_working_on(String.t(), String.t()) :: [
          %{number: pos_integer(), title: String.t(), project: String.t()}
        ]
  defexport(queue_tasks_working_on(household_id, doc_key),
    do: QueueRecords.working_on(household_id, doc_key)
  )

  @doc "The one order (sunna#265) of the activities a filter gives: `%{scheduled, not_scheduled, waiting}`."
  @spec queue_order(String.t(), map()) :: map()
  defexport(queue_order(household_id, filter), do: QueueReads.queue_order(household_id, filter))

  @doc "The closed lines of these tasks (sunna#147), by number."
  @spec queue_closed_lines(String.t(), [map()]) :: map()
  defexport(queue_closed_lines(household_id, tasks),
    do: QueueReads.closed_lines(household_id, tasks)
  )

  @doc "A task's next action, or nil."
  @spec queue_next_action(String.t(), Oneiroi.Sunna.QueueStore.Task.t()) :: map() | nil
  defexport(queue_next_action(household_id, task), do: QueueReads.next_action(household_id, task))

  @doc """
  Sets quiet hours from HH:MM to HH:MM (may cross midnight), or both nil
  to clear. Her work line is asked at once, and a step of hers held for
  quiet hours reads them again (sunna#177).
  """
  @spec set_quiet_hours(String.t(), String.t() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_quiet_hours(resident_id, from, to, actor),
    do:
      with(
        :ok <- Schedules.set_quiet_hours(resident_id, from, to, actor),
        do: WorkLoop.schedule_changed(resident_id)
      )
  )

  @doc """
  Sets her work in quiet hours (sunna#173), `on` or `held`: her
  witness's alone, no note. Her work line is asked at once, and a step
  of hers held for quiet hours reads the setting again (sunna#177).
  """
  @spec set_work_in_quiet_hours(String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_work_in_quiet_hours(resident_id, setting, actor),
    do:
      with(
        :ok <- Schedules.set_work_in_quiet_hours(resident_id, setting, actor),
        do: WorkLoop.schedule_changed(resident_id)
      )
  )

  @doc "Whether the resident's quiet hours hold now, in her zone."
  @spec quiet_now?(String.t()) :: boolean()
  defexport(quiet_now?(resident_id), do: Schedules.quiet_now?(resident_id))

  @doc "Sets a date (a new row when number is nil): title, instant, kind; returns the number."
  @spec set_date(String.t(), pos_integer() | nil, map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(set_date(resident_id, number, attrs, actor),
    do: Schedules.set_date(resident_id, number, attrs, actor)
  )

  @doc "Removes a date."
  @spec remove_date(String.t(), pos_integer(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove_date(resident_id, number, actor),
    do: Schedules.remove_date(resident_id, number, actor)
  )

  @doc "The latest free-time runs, newest first, each with its day, slot, outcome and the conversation it opened (sunna#25)."
  @spec free_time_history(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.FreeTimeRun.t()]
  defexport(free_time_history(resident_id, limit),
    do: Scope.resident(resident_id, fn -> Store.free_time_history(limit) end)
  )

  @doc "The latest rounds, newest first, each with its day, slot, outcome and the conversation it ran in (sunna#39)."
  @spec rounds(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Round.t()]
  defexport(rounds(resident_id, limit),
    do: Scope.resident(resident_id, fn -> Store.rounds(limit) end)
  )

  @doc "The rounds claimed since an instant, oldest first (sunna#39)."
  @spec rounds_since(String.t(), DateTime.t()) :: [Oneiroi.Sunna.Store.Round.t()]
  defexport(rounds_since(resident_id, since),
    do: Scope.resident(resident_id, fn -> Store.rounds_since(since) end)
  )

  @doc "Today in the resident's zone: check-ins with firings, last and next, free time, quiet hours, dates with countdowns."
  @spec today(String.t()) :: map()
  defexport(today(resident_id), do: Schedules.today(resident_id))

  @doc "The dates section the brain reads, countdowns derived now; empty when none."
  @spec dates_text(String.t()) :: String.t()
  defexport(dates_text(resident_id), do: Schedules.dates_text(resident_id))

  @doc "A check-in note's parts, read for this resident now, in the catalog's order (sunna#28; sunna#68 for a house check-in's)."
  @spec checkin_part_texts(String.t(), [String.t()] | nil) :: [String.t()]
  defexport(checkin_part_texts(resident_id, parts),
    do: WakeCall.part_texts(resident_id, parts)
  )

  @doc "Every firing over the last `days` days in the resident's zone, for the audits."
  @spec firings(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Firing.t()]
  defexport(firings(resident_id, days), do: Schedules.firings(resident_id, days))

  @doc "The journal's day rows, newest first."
  @spec days(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Day.t()]
  defexport(days(resident_id, limit), do: Schedules.days(resident_id, limit))

  @doc "A calendar range of her local days (sunna#48): `{:ok, %{from, to, today, zone, days}}`, or `sunna_day_invalid` / `sunna_range_invalid`."
  @spec days_range(String.t(), term(), term()) :: {:ok, map()} | {:error, term()}
  defexport(days_range(resident_id, from, to), do: Calendar.range(resident_id, from, to))

  @doc "The schedule the rules as they stand would run on each of `days` that is today or later (sunna#48): day to `%{quiet, rounds, entries}`."
  @spec day_schedules(String.t(), [String.t()]) :: %{String.t() => map()}
  defexport(day_schedules(resident_id, days), do: Calendar.schedules(resident_id, days))

  @doc "One day row, or nil."
  @spec day(String.t(), String.t()) :: Oneiroi.Sunna.Store.Day.t() | nil
  defexport(day(resident_id, day), do: Schedules.day(resident_id, day))

  @doc "Opens a day row the journal reached first (seshat#21); the schedule's row still, minted here."
  @spec open_day(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open_day(resident_id, day, actor), do: Schedules.open_day(resident_id, day, actor))

  @doc "Runs one resident's tick now; what the minute job does for each."
  @spec tick(String.t()) :: :ok | :skipped
  defexport(tick(resident_id), do: TickWorker.tick(resident_id))

  @doc "Wakes a resident's Oneiroi chat for her house (sunna#51): a sheet turn, a digest or a round's turn, with the house's note; `opts` carries `late:`, `answer_by:` (brain#166) and `before_read:` (gaia#73)."
  @spec wake_for_household(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil, keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(wake_for_household(resident_id, note, actor, wake_id \\ nil, opts \\ []),
    do: WakeRoutes.wake_for_household(resident_id, note, actor, wake_id, opts)
  )

  @doc "Wakes a resident's main chat for her turn on a succession workspace's thread, billed as a succession's, her context for the workspace's audience, quiet hours aside (sunna#138); answers the captured turn."
  @spec wake_for_succession(
          String.t(),
          String.t(),
          map(),
          Oneiroi.Actor.t(),
          String.t() | nil,
          keyword()
        ) :: {:ok, map()} | {:error, term()}
  defexport(wake_for_succession(resident_id, note, audience, actor, wake_id \\ nil, opts \\ []),
    do: WakeRoutes.wake_for_succession(resident_id, note, audience, actor, wake_id, opts)
  )

  @doc "Settles a woken turn's answer by the one closing-text rule (sunna#137): `:already`, `:passed` (blank), `:posted`, or `{:refused, error}`; each end the caller's."
  @spec settle_closing(term(), map()) :: :already | :passed | :posted | {:refused, term()}
  defexport(settle_closing(answer, handlers),
    do: ClosingText.settle(answer, handlers)
  )

  @doc "Wakes a resident's chat for a house check-in or a mention, quiet hours aside (sunna#65); `before_read:` as `wake_for_household/5`'s."
  @spec wake_for_house(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil, keyword()) ::
          {:ok, :woken} | {:error, term()}
  defexport(wake_for_house(resident_id, note, actor, wake_id \\ nil, opts \\ []),
    do: WakeRoutes.wake_for_house(resident_id, note, actor, wake_id, opts)
  )

  @doc "Manifests a wake (sunna#71): its channel and what it carried; options `household_id`, `delivered`. Answers its id."
  @spec manifest_wake(String.t(), String.t(), [map()], keyword()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(manifest_wake(resident_id, channel, causes, opts \\ []),
    do: Wakes.manifest(resident_id, channel, causes, opts)
  )

  @doc "Whether a wake was marked read (sunna#71): its note went into her turn; the stage a failed round turn's wake reads (gaia#78)."
  @spec wake_read?(String.t(), String.t() | nil) :: boolean()
  defexport(wake_read?(resident_id, wake_id), do: Wakes.read?(resident_id, wake_id))

  @doc "The wake log of these residents (sunna#71), newest first: channel, causes, when manifested and read."
  @spec wakes([String.t()], pos_integer()) :: [map()]
  defexport(wakes(resident_ids, limit \\ 100), do: Wakes.list(resident_ids, limit))

  @doc "The marked hours, newest first (spec §6.7, P20 as amended): the pulse, one row per local hour the tick reached."
  @spec hours(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Hour.t()]
  defexport(hours(resident_id, limit), do: Schedules.hours(resident_id, limit))

  @doc "The newest marked hour, or nil."
  @spec last_hour(String.t()) :: Oneiroi.Sunna.Store.Hour.t() | nil
  defexport(last_hour(resident_id), do: Schedules.last_hour(resident_id))

  @doc "Starts the memory backfill over `from..to` with the witness's and her domain slugs (sunna#59); `{:ok, days}`."
  @spec backfill_start(String.t(), String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  defexport(backfill_start(resident_id, from, to, lists, actor),
    do: Backfill.start(resident_id, from, to, lists, actor)
  )

  @doc "Stops the memory backfill (sunna#59)."
  @spec backfill_stop(String.t()) :: :ok
  defexport(backfill_stop(resident_id), do: Backfill.stop(resident_id))

  @doc "Where the memory backfill is (sunna#59): the day and pass, the last day, the lists; nil when none runs."
  @spec backfill_status(String.t()) :: map() | nil
  defexport(backfill_status(resident_id), do: Backfill.status(resident_id))
end
