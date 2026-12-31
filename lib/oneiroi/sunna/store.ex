defmodule Oneiroi.Sunna.Store do
  @moduledoc "The schedule projections and their queries, under the resident's scope."
  # oneiroi:allow unwrapped_export projection schemas the subsystems query (from s in Store.Day) and match
  use Boundary,
    deps: [],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :store
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Repo

  defmodule HousePrompt do
    @moduledoc "What a resident reports when the house checks in (sunna#65), by the house check-in's key."
    use Ecto.Schema
    @primary_key false
    schema "sunna_house_prompt" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:prompt, :string)
      field(:parts, {:array, :string})
      field(:set_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Checkin do
    @moduledoc "A check-in: its label, its time of day in the resident's zone, and its last outcome."
    use Ecto.Schema
    @primary_key false
    schema "sunna_checkin" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:label, :string)
      field(:time, :string)
      field(:parts, {:array, :string}, default: ["dates"])
      field(:prompt, :string)
      # The schedule it is (sunna/checkins#3, #6); nil until converted.
      field(:template, :string)
      field(:project, :string)
      field(:roles, :map)
      field(:holds, {:array, :string})
      # Its steps' settings by template position (sunna/queue#36).
      field(:settings, :map)
      field(:changed_day, :string)
      field(:last_day, :string)
      field(:last_outcome, :string)
      field(:last_at, :utc_datetime_usec)
      # Why its last occurrence was missed, when the miss says (sunna/checkins#22).
      field(:last_note, :string)
      field(:set_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Firing do
    @moduledoc "One day's outcome for a check-in: fired, missed, or deferred until an instant."
    use Ecto.Schema
    @primary_key false
    schema "sunna_firing" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:day, :string, primary_key: true)
      field(:outcome, :string)
      field(:defer_reason, :string)
      field(:at, :utc_datetime_usec)
      field(:until, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Day do
    @moduledoc "The journal's day row (spec §6.5), opened at the day's first check-in."
    use Ecto.Schema
    @primary_key false
    schema "sunna_day" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:day, :string, primary_key: true)
      field(:opened_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Wake do
    @moduledoc "One wake (sunna#71): its channel, what it carried, and when it was read."
    use Ecto.Schema
    @primary_key false
    schema "sunna_wake" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:wake_id, :string, primary_key: true)
      field(:household_id, :binary_id)
      field(:channel, :string)
      # The causes as a map, `%{"list" => [...]}`: a jsonb column holds a map.
      field(:causes, :map)
      field(:delivered, :boolean)
      field(:manifested_at, :utc_datetime_usec)
      field(:read_at, :utc_datetime_usec)
      # Its turn failed (sunna/wake#3): when, and the error's kind and meaning.
      field(:failed_at, :utc_datetime_usec)
      field(:failure, :map)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Hour do
    @moduledoc "One marked local hour (spec §6.7, P20 as amended): the pulse."
    use Ecto.Schema
    @primary_key false
    schema "sunna_hour" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:hour, :string, primary_key: true)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Date do
    @moduledoc "An important date as a row (spec §6.7, F56); the countdown is derived when read, never stored."
    use Ecto.Schema
    @primary_key false
    schema "sunna_date" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:title, :string)
      field(:on, :utc_datetime_usec)
      field(:kind, :string)
      field(:set_by_kind, :string)
      field(:set_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule FreeTimeRun do
    @moduledoc "One free-time slot's run on a day (sunna#22): ran, or failed with its reason; `slot` is nil for a day recorded before slots."
    use Ecto.Schema
    @primary_key false
    schema "sunna_free_time_run" do
      field(:resident_id, :binary_id)
      field(:day, :string)
      field(:slot, :string)
      field(:outcome, :string)
      field(:session_key, :string)
      field(:at, :utc_datetime_usec)
      field(:planning_nanos, :integer)
      # Set on a missed row and on no other (sunna/free_time#3): when the
      # loss was noticed; its `at` is the instant the slot was due.
      field(:noticed_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule FreeTimeList do
    @moduledoc "One standing free-time list and the instant it came into force (sunna/free_time#3), folded from FreeTimeScheduled: which slots the tick offers as owed."
    use Ecto.Schema
    @primary_key false
    schema "sunna_free_time_list" do
      field(:resident_id, :binary_id)
      field(:from_at, :utc_datetime_usec)
      field(:times, {:array, :string})
    end

    @type t :: %__MODULE__{}
  end

  defmodule FreeTimeOnce do
    @moduledoc "A one-off free-time slot (sunna#45): a day and a time in her zone, and who added it."
    use Ecto.Schema
    @primary_key false
    schema "sunna_free_time_once" do
      field(:resident_id, :binary_id)
      field(:day, :string)
      field(:time, :string)
      field(:added_by, :string)
      field(:surface_additions, {:array, :string}, default: [])
      field(:added_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Round do
    @moduledoc "One thinking round (sunna#39): claimed at its drawn slot, then ran in a conversation or failed with its kind."
    use Ecto.Schema
    @primary_key false
    schema "sunna_round" do
      field(:resident_id, :binary_id)
      field(:day, :string)
      field(:slot, :string)
      field(:outcome, :string)
      field(:session_key, :string)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule WorkItem do
    @moduledoc "An item of the retired work queue (sunna#33, #102): its rows as they were written, folded no more (sunna#122)."
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_item" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:what, :string)
      field(:done_when, :string)
      field(:status, :string)
      field(:blocked_on, :string)
      # Held for the witness (sunna#54): the ask, who held it, when.
      field(:held_ask, :string)
      field(:held_by, :string)
      field(:held_at, :utc_datetime_usec)
      field(:position, :integer)
      field(:added_by, :string)
      field(:surface_additions, {:array, :string}, default: [])
      field(:added_at, :utc_datetime_usec)
      field(:note, :string)
      field(:moved_by, :string)
      field(:moved_at, :utc_datetime_usec)
      field(:shipped, :string)
      field(:slipped, :string)
      field(:why, :string)
      field(:wrapped_at, :utc_datetime_usec)
      field(:runs, :integer, default: 0)
      field(:session_key, :string)
      # How long it has been in work (sunna#58): its first run's start, and
      # the seconds its ended runs took.
      field(:first_started_at, :utc_datetime_usec)
      field(:worked_seconds, :integer, default: 0)
    end

    @type t :: %__MODULE__{}
  end

  defmodule WorkLine do
    @moduledoc """
    Her work line's state (sunna#33, #86), in `sunna_work_queue`: the
    activity running, its task, household and conversation, and since
    when; the rest and its reason; the day's runs; the last run the check
    cut off (#100), the run a stop ended (#109) and the run's quiet hold
    and held time (#176). `running` and the
    `armed` columns are the retired items' and arm's (sunna#102, #122),
    kept as written and set by nothing.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_queue" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:running, :integer)
      field(:running_key, :string)
      field(:running_since, :utc_datetime_usec)
      field(:rested_reason, :string)
      field(:rested_at, :utc_datetime_usec)
      field(:run_day, :string)
      field(:runs_on_day, :integer, default: 0)
      field(:armed, :boolean, default: false)
      field(:armed_at, :utc_datetime_usec)
      field(:armed_by, :string)
      field(:care_skipped_at, :utc_datetime_usec)
      # A house queue activity's run (sunna#86).
      field(:running_act, :string)
      field(:running_task, :integer)
      field(:running_household, :binary_id)
      # The last run the check ended rather than she (sunna#100).
      field(:cut_act, :string)
      field(:cut_key, :string)
      field(:cut_since, :utc_datetime_usec)
      field(:cut_at, :utc_datetime_usec)
      # The run a stop ended, while it rests the line (sunna#109).
      field(:stopped_act, :string)
      field(:stopped_task, :integer)
      field(:stopped_household, :binary_id)
      field(:stopped_key, :string)
      field(:stopped_by, :string)
      # Her N (sunna#265): how many of her activities run at once.
      field(:parallel, :integer, default: 1)
      # Her Claude Code's caps (sunna#215): nil until her witness sets
      # them, each then the rule's default, 4.
      field(:code_cap, :integer)
      field(:docs_cap, :integer)
      # Her yes to her witness reading her work sessions (sunna/work#3):
      # when, by whose hand (`resident` or `platform`) and its citation.
      field(:reads_agreed_at, :utc_datetime_usec)
      field(:reads_agreed_by, :string)
      field(:reads_citation, :string)
      # The stops resting her line, each its run's id, key, activity,
      # task, queue, who and when, oldest first (sunna#165, brain#167).
      field(:stops, {:array, :map}, default: [])
      # Each activity's last cut run, by `<queue>/<act>` (sunna#100, #164).
      field(:cuts, :map, default: %{})
      # The oldest live run's hold (sunna#176, #186), kept as `running_*`
      # is: open since when, until when, and its held time closed so far,
      # in seconds. Each run's own is on its row in `sunna_work_runs`.
      field(:held_since, :utc_datetime_usec)
      field(:held_until, :utc_datetime_usec)
      field(:held_seconds, :integer, default: 0)
    end

    @type t :: %__MODULE__{}
  end

  defmodule WorkRun do
    @moduledoc """
    One live run of her work line (sunna#163, #169), in `sunna_work_runs`:
    its run id (its conversation's key), its queue's key, task and
    activity, since when it runs, whether it is running or paused
    (sunna#165) and since when, when its stale clock starts (its start or
    its resume, sunna#164), its last turn and the turn it waits to take.
    The row goes when the run ends.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_runs" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:run_id, :string, primary_key: true)
      field(:key, :string)
      field(:household, :binary_id)
      field(:task, :integer)
      field(:act, :string)
      field(:since, :utc_datetime_usec)
      field(:clock_at, :utc_datetime_usec)
      field(:state, :string, default: "running")
      field(:paused_at, :utc_datetime_usec)
      field(:turn, :string)
      field(:held_turn, :string)
      field(:seq, :integer, default: 0)
      # Its one hold (sunna#176, #186): open since when (or since the
      # resume that carried it), the holds that apply now (`"quiet"`,
      # `"care"` or both; none while no hold is open), quiet hours' end
      # while they apply, and its held time closed so far, in seconds.
      field(:held_since, :utc_datetime_usec)
      field(:holds, {:array, :string}, default: [])
      field(:held_until, :utc_datetime_usec)
      field(:held_seconds, :integer, default: 0)
    end

    @type t :: %__MODULE__{}
  end

  defmodule WorkSession do
    @moduledoc """
    Her work session for one task of her household's queue (sunna#188),
    in `sunna_work_session`: the queue's key and the task's number, the
    conversation every run of hers on it runs in, the step that opened
    it, and when it opened and was released (nil while open), with how
    the task closed.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_session" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:session_key, :string, primary_key: true)
      field(:space, :binary_id)
      field(:task, :integer)
      field(:act, :string)
      field(:opened_at, :utc_datetime_usec)
      field(:released_at, :utc_datetime_usec)
      field(:released_reason, :string)
      # When a turn in it last ended, and the artifact pins it saw then
      # (sunna/work#4): the next turn's summary is of what changed since.
      field(:last_turn_ended_at, :utc_datetime_usec)
      field(:pins_seen, :map)
    end

    @type t :: %__MODULE__{}
  end

  defmodule WorkActivityRuns do
    @moduledoc "Her runs of one house queue activity since it last moved (sunna#101)."
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_activity_runs" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:act, :string, primary_key: true)
      field(:runs, :integer, default: 0)
      field(:failures, :integer, default: 0)
      field(:last_failure, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule CoderNotice do
    @moduledoc "A bell her coder owes her witness (sunna#218, #219), one a ref: its kind, since when and what it names."
    use Ecto.Schema
    @primary_key false
    schema "sunna_coder_notice" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:kind, :string, primary_key: true)
      field(:ref, :string, primary_key: true)
      field(:about, :map, default: %{})
      field(:since, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Settings do
    @moduledoc "The resident's one schedule row: free time, quiet hours, work in quiet hours, the last free-time run."
    use Ecto.Schema
    @primary_key false
    schema "sunna_schedule" do
      field(:resident_id, :binary_id, primary_key: true)
      field(:free_time, :string)
      field(:free_times, {:array, :string})
      field(:free_time_surface_additions, :map, default: %{})
      field(:quiet_from, :string)
      field(:quiet_to, :string)
      field(:free_time_day, :string)
      field(:free_time_outcome, :string)
      field(:free_time_session_key, :string)
      field(:rounds_every_hours, :integer)
      field(:rounds_waking, :string)
      field(:last_round_at, :utc_datetime_usec)
      field(:free_time_plan, :string)
      field(:free_time_planned_at, :utc_datetime_usec)
      # Work in quiet hours (sunna#173): "on" or "held"; nil reads held.
      field(:work_in_quiet_hours, :string)
    end

    @type t :: %__MODULE__{}
  end

  @spec checkins() :: [Checkin.t()]
  defexport(checkins, do: Repo.all(from(c in Checkin, where: ^tenant(), order_by: c.time)))

  @spec firings(String.t()) :: [Firing.t()]
  defexport(firings(day),
    do: Repo.all(from(f in Firing, where: ^tenant(), where: f.day == ^day, order_by: f.at))
  )

  @doc "Every firing on a day in [from, to], by day then time."
  @spec firings_between(String.t(), String.t()) :: [Firing.t()]
  defexport(firings_between(from, to),
    do:
      Repo.all(
        from(f in Firing,
          where: ^tenant(),
          where: f.day >= ^from and f.day <= ^to,
          order_by: [f.day, f.at]
        )
      )
  )

  @spec hour(String.t()) :: Hour.t() | nil
  defexport(hour(key), do: Repo.one(from(h in Hour, where: ^tenant(), where: h.hour == ^key)))

  @spec hours(pos_integer()) :: [Hour.t()]
  defexport(hours(limit),
    do: Repo.all(from(h in Hour, where: ^tenant(), order_by: [desc: h.hour], limit: ^limit))
  )

  @spec last_hour() :: Hour.t() | nil
  defexport(last_hour,
    do: Repo.one(from(h in Hour, where: ^tenant(), order_by: [desc: h.hour], limit: 1))
  )

  @spec days(pos_integer()) :: [Day.t()]
  defexport(days(limit),
    do: Repo.all(from(d in Day, where: ^tenant(), order_by: [desc: d.day], limit: ^limit))
  )

  @spec day(String.t()) :: Day.t() | nil
  defexport(day(day), do: Repo.one(from(d in Day, where: ^tenant(), where: d.day == ^day)))

  @spec dates() :: [Date.t()]
  defexport(dates, do: Repo.all(from(d in Date, where: ^tenant(), order_by: d.on)))

  @doc "The free-time runs recorded on a day, any slot."
  @spec free_time_runs(String.t()) :: [FreeTimeRun.t()]
  defexport(free_time_runs(day),
    do: Repo.all(from(r in FreeTimeRun, where: ^tenant(), where: r.day == ^day, order_by: r.at))
  )

  @doc "The latest free-time runs, any day, newest first (sunna/free_time#4), misses included."
  @spec free_time_history(pos_integer()) :: [FreeTimeRun.t()]
  defexport(free_time_history(limit),
    do: Repo.all(from(r in FreeTimeRun, where: ^tenant(), order_by: [desc: r.at], limit: ^limit))
  )

  @doc "The latest free-time runs that are not misses, newest first: what the tick asks of what ran (sunna/free_time#3)."
  @spec free_time_ran_history(pos_integer()) :: [FreeTimeRun.t()]
  defexport(free_time_ran_history(limit),
    do:
      Repo.all(
        from(r in FreeTimeRun,
          where: ^tenant(),
          where: is_nil(r.noticed_at),
          order_by: [desc: r.at],
          limit: ^limit
        )
      )
  )

  @doc "The last free-time run that ran, or nil: the heartbeat's read (sunna/free_time#3)."
  @spec free_time_last_ran() :: FreeTimeRun.t() | nil
  defexport(free_time_last_ran,
    do:
      Repo.one(
        from(r in FreeTimeRun,
          where: ^tenant(),
          where: is_nil(r.noticed_at) and r.outcome == "ran",
          order_by: [desc: r.at],
          limit: 1
        )
      )
  )

  @doc "Every free-time row, misses included, on the days from `from` to `to` (sunna/free_time#3)."
  @spec free_time_runs_between(String.t(), String.t()) :: [FreeTimeRun.t()]
  defexport(free_time_runs_between(from, to),
    do:
      Repo.all(
        from(r in FreeTimeRun,
          where: ^tenant(),
          where: r.day >= ^from and r.day <= ^to,
          order_by: r.at
        )
      )
  )

  @doc "The missed free-time rows on the days from `from` on, latest due first (sunna/free_time#3)."
  @spec free_time_missed_from(String.t()) :: [FreeTimeRun.t()]
  defexport(free_time_missed_from(from),
    do:
      Repo.all(
        from(r in FreeTimeRun,
          where: ^tenant(),
          where: not is_nil(r.noticed_at) and r.day >= ^from,
          order_by: [desc: r.at, asc: r.slot]
        )
      )
  )

  @doc "Every standing free-time list with the instant it came into force, oldest first (sunna/free_time#3)."
  @spec free_time_lists() :: [FreeTimeList.t()]
  defexport(free_time_lists,
    do: Repo.all(from(l in FreeTimeList, where: ^tenant(), order_by: l.from_at))
  )

  @doc """
  The newest read wake of a channel whose causes contain `cause`
  (sunna/free_time#3), delivered, or nil: `%{read_at, failed_at}`.
  """
  @spec wake_read_matching(String.t(), map()) :: map() | nil
  defexport(wake_read_matching(channel, cause),
    do:
      Repo.one(
        from(w in Wake,
          where: ^tenant(),
          where: w.channel == ^channel and w.delivered and not is_nil(w.read_at),
          where: fragment("? @> ?", w.causes, ^%{"list" => [cause]}),
          order_by: [desc: w.read_at],
          limit: 1,
          select: %{read_at: w.read_at, failed_at: w.failed_at}
        )
      )
  )

  @doc "The one-off free-time slots from `day` on, in order (sunna#45)."
  @spec free_time_once_from(String.t()) :: [FreeTimeOnce.t()]
  defexport(free_time_once_from(day),
    do:
      Repo.all(
        from(o in FreeTimeOnce, where: ^tenant(), where: o.day >= ^day, order_by: [o.day, o.time])
      )
  )

  @doc "The latest rounds, any day, newest first (sunna#39)."
  @spec rounds(pos_integer()) :: [Round.t()]
  defexport(rounds(limit),
    do: Repo.all(from(r in Round, where: ^tenant(), order_by: [desc: r.at], limit: ^limit))
  )

  @doc "The rounds claimed since `since`, oldest first (sunna#39)."
  @spec rounds_since(DateTime.t()) :: [Round.t()]
  defexport(rounds_since(since),
    do: Repo.all(from(r in Round, where: ^tenant(), where: r.at >= ^since, order_by: r.at))
  )

  @doc "Whether a session is one a free-time run opened or resumed (sunna#44)."
  @spec free_time_session?(String.t()) :: boolean()
  defexport(free_time_session?(key),
    do: Repo.exists?(from(r in FreeTimeRun, where: ^tenant(), where: r.session_key == ^key))
  )

  @doc "Her work line's state, or nil before it ever ran or rested."
  @spec work_line() :: WorkLine.t() | nil
  defexport(work_line, do: Repo.one(from(q in WorkLine, where: ^tenant(), limit: 1)))

  @doc "Her live work runs, oldest first (sunna#169)."
  @spec work_runs() :: [WorkRun.t()]
  defexport(work_runs,
    do: Repo.all(from(r in WorkRun, where: ^tenant(), order_by: [r.seq, r.since]))
  )

  @doc "Her open work session for a task (sunna#188), or nil."
  @spec work_session(String.t(), integer()) :: WorkSession.t() | nil
  defexport(work_session(space, task),
    do:
      Repo.one(
        from(s in WorkSession,
          where: ^tenant(),
          where: s.space == ^space and s.task == ^task and is_nil(s.released_at),
          limit: 1
        )
      )
  )

  @doc "Her work session by its conversation's key (sunna#188), open or released; nil when the key is no task session."
  @spec work_session_by_key(String.t()) :: WorkSession.t() | nil
  defexport(work_session_by_key(key),
    do: Repo.one(from(s in WorkSession, where: ^tenant(), where: s.session_key == ^key, limit: 1))
  )

  @doc "Every work session of a task, open or released, across residents, under the caller's (platform) scope (sunna/work#3)."
  @spec task_work_sessions(String.t(), integer()) :: [WorkSession.t()]
  defexport(task_work_sessions(space, task),
    do:
      Repo.all(
        from(s in WorkSession,
          where: ^tenant(),
          where: s.space == ^space and s.task == ^task,
          order_by: [s.opened_at]
        )
      )
  )

  @doc "Every open work session of a task, across residents, under the caller's (platform) scope (sunna#188)."
  @spec open_work_sessions(String.t(), integer()) :: [WorkSession.t()]
  defexport(open_work_sessions(space, task),
    do:
      Repo.all(
        from(s in WorkSession,
          where: ^tenant(),
          where: s.space == ^space and s.task == ^task and is_nil(s.released_at),
          order_by: [s.opened_at]
        )
      )
  )

  @doc "The live runs of these residents, under the caller's scope (sunna#265): a household's count."
  @spec work_runs_of([String.t()]) :: [WorkRun.t()]
  defexport(work_runs_of(resident_ids),
    do: Repo.all(from(r in WorkRun, where: r.resident_id in ^resident_ids))
  )

  @doc """
  Takes the household's claim lock for the rest of the caller's
  transaction (sunna#265): a Postgres advisory lock, so two residents'
  claims count the household's live runs one after the other.
  """
  @spec lock_household(String.t()) :: :ok
  defexport lock_household(household_id) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [
        :erlang.phash2({:sunna_work_household, household_id}, 2_147_483_647)
      ])

    :ok
  end

  @doc """
  Serialises one resident's secondary-run registrations for the rest of
  the transaction (sunna#218): two registrations never both take her last
  place or one worktree.
  """
  @spec lock_coder_runs(String.t()) :: :ok
  defexport lock_coder_runs(resident_id) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [
        :erlang.phash2({:sunna_coder_runs, resident_id}, 2_147_483_647)
      ])

    :ok
  end

  @doc "Her runs of each activity since it last moved (sunna#101), by activity id."
  @spec work_activity_runs() :: %{String.t() => non_neg_integer()}
  defexport(work_activity_runs,
    do: Map.new(Repo.all(from(r in WorkActivityRuns, where: ^tenant(), select: {r.act, r.runs})))
  )

  @doc "The platform's failures of each activity's runs that never reached her (sunna#172), with the last one's words, by activity id; only those with one."
  @spec work_activity_failures() :: %{String.t() => {pos_integer(), String.t() | nil}}
  defexport(work_activity_failures,
    do:
      Map.new(
        Repo.all(
          from(r in WorkActivityRuns,
            where: ^tenant(),
            where: r.failures > 0,
            select: {r.act, {r.failures, r.last_failure}}
          )
        )
      )
  )

  @doc "The conversations of free-time runs since `since` with no closing turn recorded (sunna#96)."
  @spec free_time_unclosed(DateTime.t()) :: [{String.t(), DateTime.t()}]
  defexport(free_time_unclosed(since),
    do:
      Repo.all(
        from(r in FreeTimeRun,
          where: ^tenant(),
          where:
            r.outcome == "ran" and r.at >= ^since and is_nil(r.planning_nanos) and
              not is_nil(r.session_key),
          select: {r.session_key, r.at}
        )
      )
  )

  @spec settings() :: Settings.t() | nil
  defexport(settings, do: Repo.one(from(s in Settings, where: ^tenant(), limit: 1)))

  @doc "Every resident with something scheduled, for the tick: a cross-tenant read under the platform scope, named in the system doc."
  @spec scheduled_residents() :: [String.t()]
  defexport scheduled_residents do
    checkins = from(c in Checkin, where: ^tenant(), select: c.resident_id)

    free =
      from(s in Settings, where: ^tenant(), where: not is_nil(s.free_time), select: s.resident_id)

    Repo.all(checkins) |> Kernel.++(Repo.all(free)) |> Enum.uniq()
  end

  @doc "A house prompt's words, by the house check-in's key (sunna#65)."
  defexport(house_prompt(key),
    do: Repo.one(from(p in HousePrompt, where: ^tenant(), where: p.key == ^key, select: p.prompt))
  )

  @doc "Every house prompt set, as {key, words}."
  defexport(house_prompts,
    do:
      Repo.all(
        from(p in HousePrompt,
          where: ^tenant(),
          where: not is_nil(p.prompt),
          select: {p.key, p.prompt}
        )
      )
  )

  @doc "A house check-in's parts for her, by its key (sunna#68), or nil."
  defexport(house_parts(key),
    do: Repo.one(from(p in HousePrompt, where: ^tenant(), where: p.key == ^key, select: p.parts))
  )

  @doc "Every house check-in's parts for her, as {key, parts}."
  defexport(house_parts_all,
    do:
      Repo.all(
        from(p in HousePrompt,
          where: ^tenant(),
          where: not is_nil(p.parts),
          select: {p.key, p.parts}
        )
      )
  )
end
