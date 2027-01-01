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
      # oneiroi:allow unwrapped_export a struct brain's house queue builds with sunna's kinds, and the web matches
      Error,
      # oneiroi:allow unwrapped_export the wake port's behaviour, which the brain implements by name
      Wake,
      # oneiroi:allow unwrapped_export the activity plugins' behaviour, which a plugin's code implements by name
      Plugin,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.WorkSessionOpened,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.WorkSessionReleased,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.ArtifactRepointed,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.BatchSorted,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex matches (sunna/queue#29)
      Events.Queue.GateAdded,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex matches (sunna/queue#29)
      Events.Queue.GateDropped,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.MergedByPlatform,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.MergeSettled,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.PrAttached,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.ReviewDecided,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.SlotFilled,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.StepBound,
      # oneiroi:allow unwrapped_export an event seshat's QueueIndex or truss's LetterWakes matches
      Events.Queue.TaskOpened
    ]

  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Subsystem.Registry
  alias Oneiroi.Sunna.Checkins
  alias Oneiroi.Sunna.Coder
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.MergePass
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Tick
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Wakes
  alias Oneiroi.Sunna.Work

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  # What the subsystems declare (apsu#93): each facade's settings, error
  # kinds, subscriptions and cron, gathered at run time so this module
  # lists none of them and depends on no subsystem for them.
  @impl Oneiroi.Component
  def config, do: gathered(:config)

  @impl Oneiroi.Component
  def oban_queues do
    cron = gathered(:cron)

    queues = [
      :sunna_tick,
      :sunna_free_time,
      :sunna_work,
      # The memory backfill, one pass of one day a job (sunna#59).
      :sunna_backfill
    ]

    for {queue, _schedule, worker} <- cron, queue not in queues do
      raise ArgumentError,
            "#{inspect(worker)}'s cron names #{inspect(queue)}, which is no queue of Oneiroi.Sunna"
    end

    Enum.map(queues, &{&1, queue_cron(cron, &1)})
  end

  defp queue_cron(cron, queue) do
    case for {^queue, schedule, worker} <- cron, do: {schedule, worker} do
      [] -> []
      entries -> [cron: entries]
    end
  end

  @impl Oneiroi.Component
  def errors, do: gathered(:errors)

  @impl Oneiroi.Component
  def children, do: gathered(:children)

  # One of the system's registries, gathered once by the registry itself:
  # `errors/0` is read on every error built (apsu#93).
  defp gathered(key), do: Registry.gathered(__MODULE__, key)

  @doc "What a resident reports when the house checks in (sunna#65), by the house check-in's key; nil when not set."
  @spec house_prompt(String.t(), String.t()) :: String.t() | nil
  defexport(house_prompt(resident_id, key),
    do: Schedules.house_prompt(resident_id, key)
  )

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
  defexport(house_parts(resident_id, key),
    do: Schedules.house_parts(resident_id, key)
  )

  @doc "Every house check-in's parts for a resident, key to parts (sunna#68)."
  @spec house_parts_all(String.t()) :: %{String.t() => [String.t()]}
  defexport(house_parts_all(resident_id),
    do: Schedules.house_parts_all(resident_id)
  )

  @doc "Sets a check-in (a fresh key when nil): label and HH:MM in the resident's zone; returns the key."
  @spec set_checkin(String.t(), String.t() | nil, String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(set_checkin(resident_id, key, label, time, actor),
    do: Checkins.set_resident_schedule(resident_id, key, label, time, actor, [])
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
    do: Checkins.set_resident_schedule(resident_id, key, label, time, actor, opts)
  )

  @doc "Sets a house check-in's schedule on the household's clock (sunna/checkins#3): `template:`, `project:`, `roles:`; a template that would leave a step with nobody is refused, naming the step."
  @spec set_house_schedule(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          :ok | {:error, term()}
  defexport(set_house_schedule(h, key, label, time, actor, opts),
    do: Checkins.set_house_schedule(h, key, label, time, actor, opts)
  )

  @doc "A task's local day, HH:MM and zone from its timing (sunna/queue#36), nils with none."
  @spec scheduled_local(map() | nil) :: map()
  defexport(scheduled_local(timing), span: false, do: Checkins.local(timing))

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
  defexport(checkin_occurrences(kind, id), do: Checkins.history_list(kind, id))

  @doc "Look up the exact check-in run by its failed turn."
  @spec checkin_for_turn(String.t(), String.t()) :: map() | nil
  defexport(checkin_for_turn(id, turn), do: Checkins.history_action(id, turn))

  @doc "The check-ins recorded missed that ring the witness's bell for this resident, hers and her household's (sunna/checkins#22)."
  @spec missed_checkins(String.t()) :: [map()]
  defexport(missed_checkins(resident_id), do: Checkins.missed(resident_id))

  @doc "Run the house schedule on its own clock."
  @spec house_checkin_tick(String.t(), DateTime.t(), list()) :: term()
  defexport(house_checkin_tick(h, local, checkins),
    do: Checkins.house_tick(h, local, checkins)
  )

  @doc "Runs a scheduled task's step through its run fence (sunna/checkins#5)."
  @spec scheduled_step(map()) :: term()
  defexport(scheduled_step(args), do: Checkins.step_perform(args))
  @doc "Records the sole turn start under a check-in run."
  @spec checkin_start(String.t(), String.t(), String.t()) :: term()
  defexport(checkin_start(id, run, turn), do: Checkins.step_start(id, run, turn))
  @doc "Ends the run with its turn, even after its caller left."
  @spec checkin_end(String.t(), String.t(), String.t(), term()) :: term()
  defexport(checkin_end(id, run, turn, result), do: Checkins.step_ended(id, run, turn, result))

  @doc "The check-in before a legacy failure."
  @spec checkin_fired_before(String.t(), DateTime.t()) :: map() | nil
  defexport(checkin_fired_before(resident_id, at),
    do: Checkins.checkin_fired_before(resident_id, at)
  )

  @doc "A check-in's wake again, now (brain#89)."
  @spec retry_checkin(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_checkin(resident_id, key, actor),
    do: Checkins.retry_checkin(resident_id, key, actor)
  )

  @doc "Free time now, under a one-off slot (brain#89)."
  @spec retry_free_time(String.t(), Oneiroi.Actor.t()) :: term()
  defexport(retry_free_time(resident_id, actor),
    do: Checkins.retry_free_time(resident_id, actor)
  )

  @doc "A thinking round now, under a one-off slot (brain#89)."
  @spec retry_round(String.t(), Oneiroi.Actor.t()) :: term()
  defexport(retry_round(resident_id, actor), do: Checkins.retry_round(resident_id, actor))

  @doc "The main chat woken now with the core's note (brain#89)."
  @spec wake_main_now(String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(wake_main_now(resident_id, note, actor, opts \\ []),
    do: Checkins.wake_main_now(resident_id, note, actor, opts)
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
    do: Work.reset_runs_by(resident_id, note, actor)
  )

  @doc "Gives one activity's runs back on its task (sunna#106): the witness's, with a note; an activity blocked for running out is opened again, and the loop checks."
  @spec queue_runs_back(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_runs_back(household_id, task, act, note, actor),
    do: Work.runs_back(household_id, task, act, note, actor)
  )

  @doc "Skips the free-time wait (sunna#76): the witness's, with a note; the loop checks at once."
  @spec work_skip_care(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(work_skip_care(resident_id, note, actor),
    do: Work.skip_care_by(resident_id, note, actor)
  )

  @doc "Takes up a line a stopped run rested (sunna#109): the witness's or hers, with a note."
  @spec work_resume(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(work_resume(resident_id, note, actor),
    do: Work.resume_by(resident_id, note, actor)
  )

  @doc "Sets her N (sunna#265): how many of her activities her line runs at once; the witness's, with a note; refused above the ceiling in force (her household's M when its witness set it, else the platform's default, sunna#179), naming which. Answers her N, the ceiling in force, the platform's default, M and the household's live runs."
  @spec work_set_parallel(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(work_set_parallel(resident_id, runs, note, actor),
    do: Work.set_parallel_by(resident_id, runs, note, actor)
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
    do: Work.set_caps_by(resident_id, code, docs, note, actor)
  )

  @doc """
  A post in a task's thread or one of its work document threads
  (sunna/wakes#5, seshat/turns#2, seshat/turns#3): a person's (the
  witness's, or a resident's from her main chat, `origin` `composer` or
  `chat`) starts the thread's round or joins it, or gives the single
  sessions it names one turn each; a session's (`session`) or the
  worker's (`worker`) wakes the task's actionable members outside a
  round, each once, the poster never, a session it names given one turn
  instead. Never for a link or platform line. `text` the post's words;
  in a work document thread `doc` and `doc_commit` (the draft it was
  written against). Answers `%{woken, note, round}`: `note` what the
  writer is told about a mention that woke nobody, or nil.
  """
  @spec task_post_wake(String.t(), pos_integer(), %{
          required(:poster) => Oneiroi.Actor.t() | String.t(),
          required(:thread) => String.t(),
          required(:reply) => non_neg_integer(),
          optional(:origin) => String.t(),
          optional(:text) => String.t(),
          optional(:doc) => String.t() | nil,
          optional(:doc_commit) => String.t() | nil
        }) :: {:ok, map()}
  defexport(task_post_wake(household_id, task, post),
    do: Wakes.task_post(household_id, task, post)
  )

  @doc "The task mentions (`@T<n>`, `@T<n>-<resident>`, `-coder`) a post in a house thread, or in another task's thread, carries (seshat/turns#3): each a turn of the session named, there; `{:ok, note}`, the note nil unless a mention woke nobody. `post` as `task_post_wake/3`'s."
  @spec task_mentions(String.t(), map()) :: {:ok, String.t() | nil}
  defexport(task_mentions(household_id, post), do: Wakes.task_mentions(household_id, post))

  @doc "The witness stops the round running in a thread of a task (seshat/turns#2): `:ok`, or refused `sunna_task_round_none` when none runs there."
  @spec task_round_stop(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  defexport(task_round_stop(household_id, task, thread),
    do: Wakes.task_round_stop(household_id, task, thread)
  )

  @doc "The rounds running in a task's threads (seshat/turns#2): `%{thread, round_id, pass, current, started_at, by}` each."
  @spec task_rounds(String.t(), pos_integer()) :: [map()]
  defexport(task_rounds(household_id, task), do: Wakes.task_rounds(household_id, task))

  @doc "A document's draft changed or its pin moved, as its platform line says in a task's thread (sunna#190): the task's ready or active, undecided reviews of it are notified once each, naming the pin."
  @spec task_draft_changed(String.t(), pos_integer(), String.t(), String.t() | nil) :: :ok
  defexport(task_draft_changed(household_id, task, doc, pin),
    do: Wakes.task_draft_changed(household_id, task, doc, pin)
  )

  @doc "A witness's notices on a household's tasks (sunna#189, #190; brain#174): the newest of each task he can act on now, newest first; pushed, never counted."
  @spec queue_witness_notices(String.t(), String.t()) :: [map()]
  defexport(queue_witness_notices(household_id, account_id),
    do: Wakes.task_witness_notices(household_id, account_id)
  )

  @doc "The steps of a household's queue in sunna#191's first group, as `queue_activities/2` gives them: ready or active in an open layer, a review only while it can be decided, none of a task waiting on another (brain#174); its open questions are `queue_open_questions/2` (sunna#197)."
  @spec queue_first_group([map()]) :: [map()]
  defexport(queue_first_group(cards), do: Wakes.task_first_group(cards))

  @doc "The one order (sunna#265) of these cards: `%{scheduled, not_scheduled, waiting}`."
  @spec queue_order([map()]) :: map()
  defexport(queue_order(cards), do: Queue.queue_order(cards))

  @doc "One turn (one assignment) of a resident's task session for a round or a mention (sunna/work#3, sunna/wakes#6): enqueued, held as work is held, opening her session if she is on the task and has none; a round's turn tells `Oneiroi.Sunna.Wakes.TaskRounds.turn_ended/4` when it ends."
  @spec task_turn(map()) :: :ok | {:error, Oneiroi.Error.t()}
  defexport(task_turn(attrs), do: Work.task_turn(attrs))

  @doc "The state of a task now and, with `since`, the net summary since it (sunna/work#4), for one resident: what heads every turn in her task session."
  @spec task_brief(String.t(), pos_integer(), String.t(), DateTime.t() | nil) :: String.t()
  defexport(task_brief(household_id, task, resident_id, since),
    do: Work.task_brief(household_id, task, resident_id, since)
  )

  @doc "Her task session for a task she is on, opened now when she has none (sunna/work#3, sunna/work#5): `{:ok, session_key}`, refused for a closed task or one she is not on."
  @spec open_task_session_for(String.t(), pos_integer(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_task_session_for(household_id, task, resident_id),
    do: Work.open_task_session_for(household_id, task, resident_id)
  )

  @doc "What heads her witness's message's turn in her task session (sunna/work#5, sunna/questions#4): the brief, the direct-talk frame and the authority rule; nil for any other conversation."
  @spec task_direct_notice(String.t(), String.t()) :: String.t() | nil
  defexport(task_direct_notice(resident_id, key), do: Work.task_direct_notice(resident_id, key))

  @doc "Her yes to her witness reading her work sessions (sunna/work#3): `%{given_at, citation, by}`, or nil until she gives it."
  @spec work_consent(String.t()) :: map() | nil
  defexport(work_consent(resident_id), do: Work.consent(resident_id))

  @doc "Whether her witness reads a work session of hers opened at `opened_at` (sunna/work#3): her yes given at or before it."
  @spec witness_reads_work_session?(String.t(), DateTime.t()) :: boolean()
  defexport(witness_reads_work_session?(resident_id, opened_at),
    do: Work.consent_reads?(resident_id, opened_at)
  )

  @doc "Records her yes to her witness reading her work sessions (sunna/work#3): hers by her own act, or the platform's record of a yes she gave, with its citation; refused by name for anyone else."
  @spec work_agree_reads(String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(work_agree_reads(resident_id, citation, actor),
    do: Work.consent_agree(resident_id, citation, actor)
  )

  @doc "Shares one of her work sessions with her witness (kumbukumbu#28, sunna/work#3): hers alone, by its key."
  @spec work_session_share(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(work_session_share(resident_id, key, note, actor),
    do: Work.consent_share(resident_id, key, note, actor)
  )

  @doc "Whether a witness's account may write to her work session (sunna/work#5): `:ok`, `:not_work` for no task session of hers, or the refusal naming the check."
  @spec work_session_writable(String.t(), String.t(), String.t()) ::
          :ok | :not_work | {:error, atom()}
  defexport(work_session_writable(account_id, resident_id, key),
    do: Work.consent_writable(account_id, resident_id, key)
  )

  @doc "Opens her task session for her witness's first message (sunna/work#5), under the message route's refusals: `{:ok, key}`."
  @spec task_session_open(String.t(), pos_integer(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(task_session_open(household_id, task, account_id, resident_id),
    do: Work.task_session_open(household_id, task, account_id, resident_id)
  )

  @doc "A task's sessions as a witness's account sees them (client#43): `{:ok, %{residents, worker}}`."
  @spec task_sessions(String.t(), pos_integer(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(task_sessions(household_id, task, account_id),
    do: Work.task_sessions(household_id, task, account_id)
  )

  @doc "Her open work session for a task (sunna#188), or nil."
  @spec work_session(String.t(), String.t(), pos_integer()) :: map() | nil
  defexport(work_session(resident_id, space, task),
    do: Work.open_session(resident_id, space, task)
  )

  @doc "Stops a paused work run (sunna#165): it has no turn running to stop, so it ends here, failed and joining the stops resting her line (brain#167); refused when the key is no paused run of hers."
  @spec work_stop_paused(String.t(), String.t(), atom()) :: :ok | {:error, term()}
  defexport(work_stop_paused(resident_id, key, by),
    do: Work.stop_paused(resident_id, key, by)
  )

  @doc "Sets a household's M (sunna#265, #179): the most work runs live at once across its residents, and the ceiling on each one's N while set; a witness of the household's, with a note, a whole number from the larger of `SUNNA_WORK_PARALLEL_RUNS` and its resident count to `SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX`, each bound refused by name; nil clears it. The same value again records nothing."
  @spec work_set_household_runs(String.t(), pos_integer() | nil, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(work_set_household_runs(household_id, runs, note, actor),
    do: Work.set_household_runs(household_id, runs, note, actor)
  )

  @doc "Her work line's places (sunna#265): her N, never above the ceiling in force (her household's M when set, else the platform's default, sunna#179). Her runner runs this many work turns at once beside her chat (brain#171)."
  @spec work_places(String.t()) :: pos_integer()
  defexport(work_places(resident_id), do: Work.places_of(resident_id))

  @doc "A household's M and its bounds (sunna#265, #179): M (nil when unset), the platform's default, its resident count, the most M may be, and its live runs now."
  @spec work_household_parallel(String.t()) :: map()
  defexport(work_household_parallel(household_id), do: Work.household_parallel(household_id))

  @doc "Her line, when a stopped run rests it (sunna#109): the activity, its task and household, who stopped it, when; nil otherwise. With it every stop resting the line and the runs they paused (sunna#165)."
  @spec work_stopped(String.t()) :: map() | nil
  defexport(work_stopped(resident_id), do: Work.stopped(resident_id))

  @doc """
  Her live work runs, oldest first (sunna#169): each a map of `run_id`
  (its conversation key), `key`, `household` (the queue's key), `task`,
  `act`, `space` (`house` or `succession:<slug>-<episode>`), `since` and
  `state` (`:running` or `:paused`).
  """
  @spec work_runs(String.t()) :: [map()]
  defexport(work_runs(resident_id), do: Work.runs(resident_id))

  @doc "Holds a work run's letter to her chat as it is sent (sunna#168): its hold on her schedule, once per number; any other letter is no hold."
  @spec hold_work_letter(String.t(), pos_integer()) :: :ok | {:error, term()}
  defexport(hold_work_letter(resident_id, number), do: Work.letters_hold(resident_id, number))

  @doc "Whether her letter is a work run's to her chat, held for its batch (sunna#168): a session's record says held for it (brain#225)."
  @spec work_letter_held?(String.t(), pos_integer()) :: boolean()
  defexport(work_letter_held?(resident_id, number),
    do:
      case Oneiroi.Kumbukumbu.letter(resident_id, number) do
        %{} = letter -> Work.letters_held?(letter)
        _ -> false
      end
  )

  @doc "The work line: what runs, why it rests, and its runs (sunna#33, #102); both parties' read."
  @spec work_line(String.t()) :: map()
  defexport(work_line(resident_id), do: Work.line(resident_id))

  @doc "Starts one step of a task with no backlog place by who holds it (sunna/work#9)."
  defexport(start_step(household_id, task, act), do: Work.start_step(household_id, task, act))

  @doc "Settlement, then the drop (sunna/queue#37): the task dropped once every settlement has finished."
  defexport(drop_settled(household_id, task, actor, note),
    do: Queue.drop_settled(household_id, task, actor, note)
  )

  @doc "Records a plugin run's turn start under its fence (sunna/work#10): `:ok`, or the fence's refusal."
  defexport(step_run_start(id, run_id, turn, turn_ref),
    do: Work.step_run_start(id, run_id, turn, turn_ref)
  )

  @doc "Records a plugin run's turn end (sunna/work#10)."
  defexport(step_run_end(id, run_id, turn, result),
    do: Work.step_run_end(id, run_id, turn, result)
  )

  @doc "Starts a work run's turn as it begins (sunna/work#13): the holder, the step's lease, the start; `{:ok, lease_seconds}` or the refusal, named."
  defexport(work_turn_start(id, refs, turn_ref), do: Work.work_turn_start(id, refs, turn_ref))

  @doc "The session's own work for a refused work turn's start (sunna/work#13)."
  defexport(work_turn_refused(id, refs, error), do: Work.work_turn_refused(id, refs, error))

  @doc "Releases a work turn's lease by its ref (sunna/work#13)."
  defexport(work_turn_release(resident_id, turn_ref),
    do: Work.work_turn_release(resident_id, turn_ref)
  )

  @doc "Renews a work turn's lease by its ref (sunna/work#13)."
  defexport(work_turn_renew(resident_id, turn_ref),
    do: Work.work_turn_renew(resident_id, turn_ref)
  )

  @doc "Whether a queue write from a work run's turn goes through (sunna/work#13)."
  defexport(work_turn_check(id, refs, turn_ref), do: Work.work_turn_check(id, refs, turn_ref))

  @doc "The live plugin run a conversation of hers holds (sunna/queue#39), or nil."
  defexport(step_run_for_session(resident_id, session_key),
    do: Work.step_run_for_session(resident_id, session_key)
  )

  # ---- the house queue (sunna#80) ----

  @doc "The house queue's starter templates by name (§7): copied into a household by `queue_define_template/4` with `from:`."
  @spec queue_starters() :: map()
  defexport(queue_starters(), do: Queue.templates_starters())

  @doc "The household's members as the queue names them (`resident:<id>`, `witness:<id>`), with the house's name for each."
  @spec queue_members(String.t()) :: [map()]
  defexport(queue_members(household_id), do: Queue.reads_members(household_id))

  @doc """
  A step's binding to her primary coder's conversation (sunna#219):
  `%{state: :live | :ended | :pending, session_key, runtime, resident_id}`,
  or nil when it has none.
  """
  @spec binding(String.t(), pos_integer(), String.t()) :: Bindings.t() | nil
  defexport(binding(household_id, task, act), do: Coder.binding(household_id, task, act))

  @doc "Runs each unfinished primary coder sweep through its recorded completion."
  @spec recover_coder_sweeps(String.t(), (String.t(), String.t() -> :ok | {:error, term()})) ::
          :ok | {:error, term()}
  defexport(recover_coder_sweeps(resident_id, supersede_truss_wakes),
    do: Coder.sweeps_recover(resident_id, supersede_truss_wakes)
  )

  @doc "The step her coder holds bound live to a conversation, in play; nil when none (truss#6)."
  @spec coder_step(String.t(), String.t()) :: map() | nil
  defexport(coder_step(resident_id, session_key),
    do: Coder.step_of(resident_id, session_key)
  )

  @doc "Her steps bound pending, oldest first, each with when it was bound (sunna#219, truss#10)."
  defexport(coder_wake_attempt(resident_id, key, step),
    do: Coder.wake_attempt(resident_id, key, step)
  )

  defexport(coder_attempt_id(household, act, since),
    do: Coder.attempt_id(household, act, since)
  )

  @doc """
  A task's worker under her coder (sunna/coder#3): `%{resident_id,
  session_key, title, state: "working" | "lost" | "released", started_at,
  act, replaced}`, or nil when the task never had one.
  """
  @spec task_worker(String.t(), pos_integer()) :: map() | nil
  defexport(task_worker(household_id, task), do: Coder.task_worker(household_id, task))

  @doc """
  One mention's turn to a task's worker (sunna/coder#3, seshat/turns#3):
  a letter to the conversation holding it, naming the thread and reply
  (`attrs`: `thread`, `reply`, `by`, `note`) and asking it to answer
  there; it moves no step. Refused, naming the check, with no worker,
  another resident's, or one lost or released.
  """
  @spec worker_turn(String.t(), pos_integer(), String.t(), map()) ::
          {:ok, :sent} | {:error, term()}
  defexport(worker_turn(household_id, task, resident_id, attrs),
    do: Coder.worker_turn(household_id, task, resident_id, attrs)
  )

  @spec coder_pending_bindings(String.t()) :: [map()]
  defexport(coder_pending_bindings(resident_id), do: Coder.pending_for(resident_id))

  @doc "Where a letter to her coder about a step (`<task>.<act>`) goes (kumbukumbu#169): the step as letters carry it and its binding's session key, nil while unbound; refused, naming the check, for a step not in that form or a resident in no household."
  @spec coder_letter_route(String.t(), term()) ::
          {:ok, %{step: map(), to_session: String.t() | nil}} | {:error, term()}
  defexport(coder_letter_route(resident_id, step),
    do: Coder.coder_letter_route(resident_id, step)
  )

  @doc "The queue's workspace's members as Gaia names them (sunna#135): a household's for the house, a succession workspace's roster for its own."
  @spec queue_roster(String.t()) :: [map()]
  defexport(queue_roster(key), do: Queue.space_members(key))

  @doc "Whether a queue's key is a succession workspace's rather than a household's (sunna#135)."
  @spec queue_workspace?(String.t()) :: boolean()
  defexport(queue_workspace?(key), do: Queue.space_workspace?(key))

  @doc "Opens a project of the house queue: slug, name, owner."
  @spec queue_open_project(String.t(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_open_project(household_id, attrs, actor),
    do: Queue.open_project(household_id, attrs, actor)
  )

  @doc "Closes a project, with a note."
  @spec queue_close_project(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_close_project(household_id, slug, note, actor),
    do: Queue.close_project(household_id, slug, note, actor)
  )

  @doc "Defines a template (§7): title and layers, or `from:` a starter."
  @spec queue_define_template(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_define_template(household_id, name, attrs, actor),
    do: Queue.define_template(household_id, name, attrs, actor)
  )

  @doc "The triage list (sunna/queue#13): open filings, attached first, and the decided."
  defexport(queue_triage_list(household_id, opts \\ []),
    do: Queue.triage_list(household_id, opts)
  )

  @doc "How many tasks are in triage, and how many hold a step."
  defexport(queue_triage_count(household_id), do: Queue.triage_count(household_id))

  @doc "Accepts a task from triage (sunna/backlog#3); `ctx` the conversation it came from."
  defexport(queue_triage_accept(household_id, n, attrs, actor, ctx),
    do: Queue.triage_accept(household_id, n, attrs, actor, ctx)
  )

  @doc "Accepts several from triage, each checked on its own (sunna/backlog#3)."
  defexport(queue_triage_accept_many(household_id, numbers, attrs, actor, ctx),
    do: Queue.triage_accept_many(household_id, numbers, attrs, actor, ctx)
  )

  @doc "Folds an attached filing back into its source (sunna/queue#9)."
  defexport(queue_triage_fold(household_id, n, attrs, actor, ctx),
    do: Queue.triage_fold(household_id, n, attrs, actor, ctx)
  )

  @doc "Drops a task from triage with its reason (sunna/queue#6)."
  defexport(queue_triage_drop(household_id, n, note, actor, ctx),
    do: Queue.triage_drop(household_id, n, note, actor, ctx)
  )

  @doc "Records a task in triage as accepted where it stands, by the platform (sunna/queue#14)."
  defexport(queue_triage_accept_standing(household_id, n, why),
    do: Queue.triage_accept_standing(household_id, n, why)
  )

  @doc "What the release's sort into triage would do, per house queue, writing nothing (sunna/queue#14)."
  defexport(queue_triage_sort_preview(), do: Queue.triage_sort_preview())

  @doc "Sorts one house queue into triage once (sunna/queue#14); `{:ok, plan}`."
  defexport(queue_triage_sort(household_id), do: Queue.triage_sort(household_id))

  @doc "Completes triage transitions a stop left partway (sunna/queue#7, #9)."
  defexport(queue_triage_reconcile(household_id), do: Queue.triage_reconcile(household_id))

  @doc "Opens a task from a template or layers, answering its number (`Queues.open_task/3`)."
  @spec queue_open_task(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(queue_open_task(household_id, attrs, actor),
    do: Queue.open_task(household_id, attrs, actor)
  )

  @doc "Takes an activity; `head:` the artifact's head read now."
  @spec queue_take(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(queue_take(household_id, task, act, actor, opts \\ []),
    do: Queue.take(household_id, task, act, actor, opts)
  )

  @doc "Finishes an activity: pin, head, result, note, and the copy a promotion made."
  @spec queue_finish(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_finish(household_id, task, act, attrs, actor),
    do: Queue.finish(household_id, task, act, attrs, actor)
  )

  @doc "Skips an activity explicitly, with a note."
  @spec queue_skip(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_skip(household_id, task, act, note, actor),
    do: Queue.skip(household_id, task, act, note, actor)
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
    do: Queue.block(household_id, task, act, reason, waits_on, actor)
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
    do: Queue.service_listen(household_id, task, act, attrs, actor)
  )

  @doc "What a listen waits for, in words (sunna#216): `research #12 or a reply to letter #40`."
  @spec queue_listen_words([map()]) :: String.t()
  defexport(queue_listen_words(events), do: Rules.listen_words(events))

  @doc "Sets a task waiting on another task's completion (sunna#144), with a reason: its owner's or a witness's."
  @spec queue_task_wait(String.t(), pos_integer(), term(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_task_wait(household_id, task, on, reason, actor),
    do: Queue.set_task_wait(household_id, task, on, reason, actor)
  )

  @doc "Removes a task's wait on another task (sunna#144), with a note: its owner's or a witness's."
  @spec queue_task_unwait(String.t(), pos_integer(), term(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_task_unwait(household_id, task, on, note, actor),
    do: Queue.clear_task_wait(household_id, task, on, note, actor)
  )

  @doc "Withdraws a step's close waiting on its filing in triage (sunna/queue#7): the step's holder's, her coder's or a witness's, with a note."
  @spec queue_withdraw_held_close(
          String.t(),
          pos_integer(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(queue_withdraw_held_close(household_id, task, act, note, actor),
    do: Queue.withdraw_held_close(household_id, task, act, note, actor)
  )

  @doc "Moves an activity out of its layer into a new layer of its own, directly after it (sunna#131): the owner's or a witness's, with a note."
  @spec queue_own_layer(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_own_layer(household_id, task, act, note, actor),
    do: Queue.own_layer(household_id, task, act, note, actor)
  )

  @doc "Reopens a blocked or failed activity, or a finished one nothing after has moved past (sunna#116, #132), with a note."
  @spec queue_reopen(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_reopen(household_id, task, act, note, actor),
    do: Queue.reopen(household_id, task, act, note, actor)
  )

  @doc "Hands a resident's Claude Code activity to it (sunna#117), with a note."
  @spec queue_hand_off(String.t(), pos_integer(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_hand_off(household_id, task, act, note, actor),
    do: Queue.hand_off(household_id, task, act, note, actor)
  )

  @doc """
  Reads a write's fields in sunna#217's window: every `claude-code:<id>`
  as `coder:<id>`, answering `{:ok, fields, deprecated?}`; after
  `SUNNA_CLAUDE_CODE_ALIAS_UNTIL`, a write naming one is refused.
  """
  @spec coder_alias(term()) :: {:ok, term(), boolean()} | {:error, term()}
  defexport(coder_alias(fields), do: Events.coder_alias_at_edge(fields))

  @doc "The last day of sunna#217's window, as YYYY-MM-DD."
  @spec coder_alias_until() :: String.t()
  defexport(coder_alias_until(),
    do: Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))
  )

  @doc "The deprecation line a write in sunna#217's window is answered with."
  @spec coder_alias_line() :: String.t()
  defexport(coder_alias_line(), do: Events.coder_alias_deprecation_line())

  @doc "Her coder's bell entries (sunna#218, #219): its limits, its bindings ended and its late runs."
  @spec coder_bells(String.t()) :: [map()]
  defexport(coder_bells(resident_id), do: Coder.bell_entries(resident_id))

  @doc "The kinds of her coder's bell and the screen each opens."
  @spec coder_bell_stages() :: [map()]
  defexport(coder_bell_stages(), do: Coder.bell_stages())

  @doc "Registers a run of her secondary coder for a step (sunna#218), or the refusal naming its check."
  @spec delegation_register(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(delegation_register(resident_id, attrs, actor),
    do: Coder.delegation_register(resident_id, attrs, actor)
  )

  @doc "Records a run's end once (sunna#218): the outcome, her fallback and the late letter's fate."
  @spec delegation_finish(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(delegation_finish(resident_id, delegation_id, attrs, actor),
    do: Coder.delegation_finish(resident_id, delegation_id, attrs, actor)
  )

  @doc "A step's binding to her coder's conversation as its page shows it, with its words (sunna#219); nil when unbound."
  @spec queue_binding_view(map()) :: map() | nil
  defexport(queue_binding_view(row), do: Coder.view(row))

  @doc "A step's runs of her secondary, oldest first (sunna#218); nil for a step no coder holds."
  @spec queue_delegations(String.t(), map()) :: [map()] | nil
  defexport(queue_delegations(household_id, activity),
    do: Coder.delegation_for_step(household_id, activity)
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
    do: Queue.hand_off(household_id, task, act, note, actor, opts)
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
    do: Queue.settle_merge(household_id, task, act, sha, actor, base)
  )

  # ---- the merge pass (sunna#199 to #204) ----

  @doc "The households with a task on doc-to-pr's resolve-conflicts version open (sunna#199)."
  @spec queue_merge_pass_households() :: [String.t()]
  defexport(queue_merge_pass_households(), do: MergePass.pass_households())

  @doc "A household's eligible pull requests, in the house queue's order (sunna#199)."
  @spec queue_merge_pass_eligible(String.t()) :: [map()]
  defexport(queue_merge_pass_eligible(household_id), do: MergePass.pass_eligible(household_id))

  @doc "Whether a task's head has had its one re-run (sunna#201)."
  @spec queue_rerun_spent?(String.t(), pos_integer(), String.t()) :: boolean()
  defexport(queue_rerun_spent?(household_id, task, head),
    do: MergePass.pass_rerun_spent?(household_id, task, head)
  )

  @doc "Sets the household's merge pass's dirty flag (sunna#199)."
  @spec queue_merge_pass_dirty(String.t()) :: :ok
  defexport(queue_merge_pass_dirty(household_id), do: MergePass.pass_mark_dirty(household_id))

  @doc "Claims the household's merge pass (sunna#199): `:ok` or `:busy`."
  @spec queue_merge_pass_claim(String.t()) :: :ok | :busy
  defexport(queue_merge_pass_claim(household_id), do: MergePass.pass_claim(household_id))

  @doc "Ends the household's merge pass (sunna#199): `:again` when a trigger came during it."
  @spec queue_merge_pass_finish(String.t()) :: :again | :done
  defexport(queue_merge_pass_finish(household_id), do: MergePass.pass_finish(household_id))

  @doc "The households whose merge pass must run on its own: flag set, or a dead pass's marker (sunna#199)."
  @spec queue_merge_pass_recover() :: [String.t()]
  defexport(queue_merge_pass_recover(), do: MergePass.pass_recover())

  @doc "Records what the merge pass's watch last saw of a household; `true` when it changed (sunna#199)."
  @spec queue_merge_pass_seen(String.t(), String.t()) :: boolean()
  defexport(queue_merge_pass_seen(household_id, fingerprint),
    do: MergePass.pass_seen(household_id, fingerprint)
  )

  @doc "Returns a task's pull request to resolve-conflicts (sunna#202), the third counted return escalating (sunna#203)."
  @spec queue_return_pr(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_return_pr(household_id, task, act, attrs, actor),
    do: Queue.return_pr(household_id, task, act, attrs, actor)
  )

  @doc "Records a merge-pass refusal that is not a return (sunna#201, #204)."
  @spec queue_hold_merge_pass(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_hold_merge_pass(household_id, task, act, attrs, actor),
    do: Queue.hold_merge_pass(household_id, task, act, attrs, actor)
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
    do: Queue.record_rerun(household_id, task, act, head, runs, actor)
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
    do: Queue.lapse_approvals(household_id, task, act, head, actor)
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
    do: Queue.reset_template(household_id, task, reason, template, actor)
  )

  @doc "Resets a task's documents and rebuilds it as not started (sunna#206), a witness's."
  @spec queue_reset_documents(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_reset_documents(household_id, task, reason, actor),
    do: Queue.reset_documents(household_id, task, reason, actor)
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
  defexport(queue_auto_merge_candidates(), do: MergePass.auto_merge_candidates())

  @doc """
  A merge's review into staging read against sunna#182's gate (a):
  `{:ok, gate}` with the pull request, sign-off and its layer's pins,
  `{:held, kind, line}`, or `:none` when it is not one.
  """
  @spec queue_auto_merge_gate(String.t(), pos_integer(), String.t()) ::
          {:ok, map()} | {:held, String.t(), String.t()} | :none
  defexport(queue_auto_merge_gate(household_id, task, act),
    do: MergePass.auto_merge_gate(household_id, task, act)
  )

  @doc "What each waiting task's wait is doing, its banner's words from the server (client#90)."
  @spec queue_wait_banners(String.t(), [integer()] | nil) :: %{integer() => map()}
  defexport(queue_wait_banners(household_id, numbers \\ nil),
    do: Queue.wait_banners(household_id, numbers)
  )

  @doc """
  The tasks a task waits on now, of either kind, read as a platform act
  reads them just before it acts (sunna/queue#56, sunna/merge_pass#4).
  """
  @spec queue_waits_on(String.t(), pos_integer()) :: [pos_integer()]
  defexport(queue_waits_on(household_id, task), do: Queue.waits_on(household_id, task))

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
    do: Queue.settle_auto_merge(household_id, task, act, sha, gate, actor)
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
    do: Queue.hold_auto_merge(household_id, task, act, kind, line, actor)
  )

  @doc "Reviews awaiting their pull request's merge, across households (sunna#118), for the platform's watch."
  @spec queue_awaiting_merge() :: [map()]
  defexport(queue_awaiting_merge(), do: Queue.awaiting_merge())

  @doc "A task page's lineage in words (sunna#152, #156): the frozen proposal, the successor documents, where it was found."
  @spec queue_lineage(map()) :: [String.t()]
  defexport(queue_lineage(page), do: Queue.lineage(page))

  @doc "Release steps waiting on main, across households (sunna#161), for the platform's watch (brain#164)."
  @spec queue_awaiting_release() :: [map()]
  defexport(queue_awaiting_release(), do: Queue.awaiting_release())

  @doc "Every household with a release step on any task, in any state, for the platform's release pull request (brain#170)."
  @spec queue_release_households() :: [String.t()]
  defexport(queue_release_households(), do: Queue.release_households())

  @doc "The house tasks holding any of these pull requests (full citations), however a step spelled it, each with its number and title alone (apsu#100), for the release pull request's changelog; `pulls_repo` the repository the legacy `github:pr/<n>` names."
  @spec queue_tasks_holding([String.t()], String.t() | nil) :: [
          %{pr: String.t(), task: pos_integer(), title: String.t()}
        ]
  defexport(queue_tasks_holding(pulls, pulls_repo), do: Queue.tasks_holding(pulls, pulls_repo))

  @doc "Settles a release step (sunna#161): main contains `sha`, the commit that merged its pull request into staging."
  @spec queue_settle_release(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_settle_release(household_id, task, act, sha, actor),
    do: Queue.settle_release(household_id, task, act, sha, actor)
  )

  @doc "Asks a question on the step that asks it (sunna#197): attrs asks, answerer, decision, lean (required), subject, discussion, supersedes; answers its citation."
  @spec queue_add_question(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(queue_add_question(household_id, task, attrs, actor),
    do: Queue.add_question(household_id, task, attrs, actor)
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
    do: Queue.answer_question(household_id, task, question, answer, actor)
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
    do: Queue.withdraw_question(household_id, task, question, note, actor)
  )

  @doc "A household's questions by filter (sunna#197, Work → Questions): answerer, task, status (a list)."
  @spec queue_questions(String.t(), map()) :: [map()]
  defexport(queue_questions(household_id, filter \\ %{}),
    do: Queue.questions(household_id, filter)
  )

  @doc "The open questions a member answers (sunna#191, #197), counted once each."
  @spec queue_open_questions(String.t(), String.t()) :: [map()]
  defexport(queue_open_questions(household_id, answerer),
    do: Queue.open_questions(household_id, answerer)
  )

  @doc "One question of a task by its citation or an old alias (sunna#197); nil when it names none."
  @spec queue_question(String.t(), pos_integer(), String.t()) :: map() | nil
  defexport(queue_question(household_id, task, ref),
    do: Queue.question(household_id, task, ref)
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
    do: Queue.route_question(household_id, task, act, assignee, note, actor)
  )

  @doc "A routed question activity's route (sunna#178), off its row, from before sunna#197: who passed it, her note and when; nil otherwise."
  @spec queue_routed(map()) :: map() | nil
  defexport(queue_routed(activity), do: Queue.routed(activity))

  @doc "Waive all my reviews on a task (sunna#184): the caller's standing waiver set from the task."
  @spec queue_stand_waiver(String.t(), pos_integer(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_stand_waiver(household_id, task, note, actor),
    do: Queue.stand_waiver(household_id, task, note, actor)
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
    do: Queue.withdraw_waiver(household_id, task, act, note, actor)
  )

  @doc "A note-only move on a task (sunna#159), its owner's or a witness's."
  @spec queue_note_task(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_note_task(household_id, task, note, actor),
    do: Queue.note_task(household_id, task, note, actor)
  )

  @doc "Marks an activity failed, saying what failed."
  @spec queue_fail(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_fail(household_id, task, act, what, actor),
    do: Queue.fail(household_id, task, act, what, actor)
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
    do: Queue.assign(household_id, task, act, assignee, note, actor)
  )

  @doc "Decides a review: outcome, pin, head, return_to, withhold, note."
  @spec queue_decide(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_decide(household_id, task, act, attrs, actor),
    do: Queue.decide(household_id, task, act, attrs, actor)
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
    do: Queue.fill_slot(household_id, task, slot, artifact, actor, opts)
  )

  @doc "A document's key on the queue (sunna#108): its citation without the pin, `.md` where it names no extension."
  @spec queue_doc_key(String.t()) :: String.t()
  defexport(queue_doc_key(citation), do: Queue.doc_key(citation))

  @doc "The queue's own name for an actor: `resident:<id>`, `witness:<id>` or `coder:<id>`."
  @spec queue_me(Oneiroi.Actor.t()) :: String.t()
  defexport(queue_me(actor), do: Queue.me(actor))

  @doc "The step types the queue's graph gates on another step (sunna#80)."
  @spec queue_gated_types() :: [String.t()]
  defexport(queue_gated_types(), do: Rules.graph_gated_types())

  @doc "Whether an activity is gated: its plugin declares an external action (sunna/queue#27, #28)."
  @spec queue_gated?(map()) :: boolean()
  defexport(queue_gated?(act), do: Rules.plugins_gated?(act))

  @doc "The check-in parts catalog (sunna#28): every part a check-in's note may carry."
  @spec checkin_parts() :: [map()]
  defexport(checkin_parts(), do: Schedules.parts_all())

  @doc "Whether a citation names a pull request in a form the merge watch reads (sunna#139)."
  @spec queue_pr_citation?(term()) :: boolean()
  defexport(queue_pr_citation?(citation), do: Rules.pr_citation?(citation))

  @doc "Every activity holding an artifact or a result, archived tasks' too: `%{task, act, artifact, result}` (sunna#212's respelling)."
  @spec queue_artifacts(String.t()) :: [map()]
  defexport(queue_artifacts(household_id), do: Queue.artifacts(household_id))

  @doc """
  The citation migration's respelling of one task's legacy pull request
  citations to their full form (sunna#212, seshat#150): `changes`, each
  `%{"act", "field", "from", "to"}` (`field` artifact or result); the
  platform's alone, and a value no longer `from` is left as it is.
  """
  @spec queue_respell_artifacts(String.t(), pos_integer(), [map()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_respell_artifacts(household_id, task, changes, actor),
    do: Queue.respell_artifacts(household_id, task, changes, actor)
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
    do: Queue.attach_pr(household_id, task, act, artifact, head, actor, opts)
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
    do: Queue.attach_document(household_id, task, citation, role, actor)
  )

  @doc "Detaches a document attached to a task (sunna#91)."
  @spec queue_detach_document(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_detach_document(household_id, task, citation, actor),
    do: Queue.detach_document(household_id, task, citation, actor)
  )

  @doc "Each task's documents by number (sunna#91): its activities' and those attached."
  @spec queue_documents(String.t(), [pos_integer()]) :: %{pos_integer() => [map()]}
  defexport(queue_documents(household_id, numbers),
    do: Queue.documents(household_id, numbers)
  )

  @doc "The tasks a document belongs to (sunna#91), by its citation."
  @spec queue_tasks_for_document(String.t(), String.t()) :: [map()]
  defexport(queue_tasks_for_document(household_id, citation),
    do: Queue.tasks_for_document(household_id, citation)
  )

  @doc "Edits an open task's layers (sunna#85): existing activities by id, new ones as specs, with a note."
  @spec queue_edit_layers(String.t(), pos_integer(), list(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_edit_layers(household_id, task, layers, note, actor),
    do: Queue.edit_layers(household_id, task, layers, note, actor)
  )

  @doc "The gate act on a task (sunna/queue#29): a review added or dropped, with a note."
  @spec queue_change_gate(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_change_gate(household_id, task, attrs, actor),
    do: Queue.change_gate(household_id, task, attrs, actor)
  )

  @doc "The gate act on a template (sunna/queue#29): a review added or dropped, with a note."
  @spec queue_template_gate(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_template_gate(household_id, name, attrs, actor),
    do: Queue.template_gate(household_id, name, attrs, actor)
  )

  @doc "A template's gate sheet (sunna/queue#29), as the viewer may act on it."
  @spec queue_template_gate_sheet(String.t(), String.t(), Oneiroi.Actor.t()) ::
          map() | nil | {:error, term()}
  defexport(queue_template_gate_sheet(household_id, name, viewer),
    do: Queue.template_gate_sheet(household_id, name, viewer)
  )

  @doc "A task's gate sheet (sunna/queue#29), as the viewer may act on it."
  @spec queue_gate_sheet(String.t(), pos_integer(), Oneiroi.Actor.t()) ::
          map() | nil | {:error, term()}
  defexport(queue_gate_sheet(household_id, task, viewer),
    do: Queue.gate_sheet(household_id, task, viewer)
  )

  @doc "Drops a task, with a note; it counts as complete for what waits on it."
  @spec queue_drop(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_drop(household_id, task, note, actor),
    do: Queue.drop(household_id, task, note, actor)
  )

  @doc "Archives a task made by mistake (sunna#120), with a note: dropped first if open, then out of every list."
  @spec queue_archive(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_archive(household_id, task, note, actor),
    do: Queue.archive(household_id, task, note, actor)
  )

  @doc "The backlog (sunna#264): its entries in priority order, open or closed, and what finished."
  @spec queue_backlog(String.t()) :: map()
  defexport(queue_backlog(household_id), do: Queue.backlog(household_id))

  @doc "A read-only proposal for one batch (sunna#244)."
  @spec queue_sort_preview(String.t(), pos_integer()) :: {:ok, map()} | {:error, term()}
  defexport(queue_sort_preview(household_id, batch), do: Queue.sort_preview(household_id, batch))

  @doc "Apply a witness's preview if its members, order and waits still hold (sunna#247)."
  @spec queue_apply_sort(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_apply_sort(household_id, batch, inputs, actor),
    do: Queue.apply_sort(household_id, batch, inputs, actor)
  )

  @doc "Whether a task's page offers its priority control, and why not (client#59, sunna/queue#46)."
  @spec queue_priority_offer(String.t(), pos_integer(), Oneiroi.Actor.t(), keyword()) ::
          %{offered: boolean(), reason: String.t() | nil} | nil
  defexport(queue_priority_offer(h, n, actor, opts \\ []),
    do: Queue.priority_offer(h, n, actor, opts)
  )

  @doc "Whether a dropped task's page offers Restore, and why not (client#59, sunna/queue#19)."
  @spec queue_restore_offer(String.t(), pos_integer(), Oneiroi.Actor.t()) ::
          %{offered: boolean(), reason: String.t() | nil} | nil
  defexport(queue_restore_offer(h, n, actor), do: Queue.restore_offer(h, n, actor))

  @doc "The workspace's label, mark and batch actions (brain/queue#2)."
  @spec queue_action(String.t(), String.t(), map(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, Error.t()}
  defexport(queue_action(h, action, args, actor, opts \\ []),
    do: Queue.action(h, action, args, actor, opts)
  )

  @doc "Makes a numbered batch of the backlog (sunna#264), a witness's; answers its number."
  @spec queue_make_batch(String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(queue_make_batch(household_id, name, actor),
    do: Queue.make_batch(household_id, name, actor)
  )

  @doc "Arranges the backlog (sunna#264), a witness's: its entries in order, each open or closed."
  @spec queue_arrange(String.t(), [map()], Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_arrange(household_id, entries, actor, revision \\ nil),
    do: Queue.arrange(household_id, entries, actor, revision)
  )

  @doc "`queue_arrange/4`, answering the backlog it wrote: its entries and revision (sunna/backlog#14)."
  @spec queue_arrange_answered(String.t(), [map()], Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, %{entries: [map()], revision: String.t() | nil}} | {:error, term()}
  defexport(queue_arrange_answered(household_id, entries, actor, revision),
    do: Queue.arrange_answered(household_id, entries, actor, revision)
  )

  @doc "`queue_apply_sort/4`, answering the backlog it wrote, as `queue_arrange_answered/4` does."
  @spec queue_apply_sort_answered(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, %{entries: [map()], revision: String.t() | nil}} | {:error, term()}
  defexport(queue_apply_sort_answered(household_id, batch, inputs, actor),
    do: Queue.apply_sort_answered(household_id, batch, inputs, actor)
  )

  @doc "Pauses the house queue for every resident (sunna#94)."
  @spec queue_pause(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_pause(household_id, note, actor), do: Queue.pause(household_id, note, actor))

  @doc "Lets the house queue run again (sunna#94), and takes up each of its residents' lines a stopped run rested, where the actor may (sunna#111)."
  @spec queue_resume(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(queue_resume(household_id, note, actor, revision \\ nil),
    do:
      with(
        :ok <- Queue.resume(household_id, note, actor, revision),
        do: Work.resume_stopped(Queue.reads_members(household_id), note, actor)
      )
  )

  @doc "The house queue's state: whether it is paused (sunna#94)."
  @spec queue_state(String.t()) :: Oneiroi.Sunna.Store.Queue.State.t()
  defexport(queue_state(household_id), do: Queue.state(household_id))

  @doc "The household's projects."
  @spec queue_projects(String.t()) :: [Oneiroi.Sunna.Store.Queue.Project.t()]
  defexport(queue_projects(household_id), do: Queue.projects(household_id))

  @doc "The household's activity plugins (sunna/queue#43, #34, brain/queue#3): each manifest with its enabled and conditional state."
  @spec queue_plugins(String.t()) :: [map()]
  defexport(queue_plugins(household_id), do: Queue.plugins(household_id))

  @doc "Enables an activity plugin's unit in the household (sunna/queue#34): a witness's act, with what its enable asks."
  @spec queue_enable_plugin(String.t(), String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_enable_plugin(household_id, key, asks, note, actor),
    do: Queue.enable_plugin(household_id, key, asks, note, actor)
  )

  @doc "Disables an activity plugin's unit in the household (sunna/queue#34): a witness's act."
  @spec queue_disable_plugin(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_disable_plugin(household_id, key, note, actor),
    do: Queue.disable_plugin(household_id, key, note, actor)
  )

  @doc "The household's activity plugins by enable unit (sunna/queue#34): state, requirements, activities, asks and who enabled each."
  @spec queue_plugin_units(String.t()) :: [map()]
  defexport(queue_plugin_units(household_id), do: Queue.plugin_units(household_id))

  @doc "What an activity's row shows of its plugin (sunna/queue#27, #29, #36) to a viewer, an assignee: its ref, suggested reviews and settings."
  @spec queue_activity_plugin(map(), String.t() | nil) :: map()
  defexport(queue_activity_plugin(act, viewer),
    span: false,
    do: Queue.activity_plugin_view(act, viewer)
  )

  @doc "A task's timing (sunna/queue#36), `%{scheduled_for, time_zone, closes_at}`, or nil."
  @spec queue_task_timing(map()) :: map() | nil
  defexport(queue_task_timing(task), span: false, do: Queue.task_timing(task))

  @doc "The household's templates."
  @spec queue_templates(String.t()) :: [Oneiroi.Sunna.Store.Queue.Template.t()]
  defexport(queue_templates(household_id), do: Queue.templates(household_id))

  @doc "The tasks, open first; `project:` one project's."
  @spec queue_tasks(String.t(), keyword()) :: [Oneiroi.Sunna.Store.Queue.Task.t()]
  defexport(queue_tasks(household_id, opts \\ []), do: Queue.tasks(household_id, opts))

  @doc "One task's page: the task, its layers, its history and what waits on it; nil when none."
  @spec queue_task(String.t(), pos_integer()) :: map() | nil
  defexport(queue_task(household_id, number), do: Queue.task(household_id, number))

  @doc """
  What the caller may do on a task, its steps and its questions
  (sunna/queue#22), from the one check each command runs: `page` the
  task as `queue_task/2` read it, or its number; nil for no list.
  """
  @spec queue_actions(String.t(), map() | pos_integer(), Oneiroi.Actor.t()) :: map() | nil
  defexport(queue_actions(household_id, page, actor),
    do: Queue.actions(household_id, page, actor)
  )

  @doc "A refusal in the words a refused press shows and the action list gives (sunna/queue#22)."
  @spec queue_refusal_words(struct()) :: String.t()
  defexport(queue_refusal_words(error), span: false, do: Queue.refusal_words(error))

  @doc "Words for a reader with each member's id said by her name, as a refusal says it (sunna/queue#22)."
  @spec queue_said(String.t(), String.t()) :: String.t()
  defexport(queue_said(household_id, text), do: Queue.said(household_id, text))

  @doc """
  One review activity read for `me` (sunna/queue#3): `{:ok, read}` when it
  is a review assigned exactly to her and, with `key`, of that document;
  else `{:none, hold}` naming why, never another review instead.
  """
  @spec queue_review_read(String.t(), pos_integer(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:none, map()}
  defexport(queue_review_read(household_id, task, act, me, key \\ nil),
    do: Queue.review_read(household_id, task, act, me, key)
  )

  @doc "The reviews of `me`'s the backlog's cards carry (sunna/queue#52), each read as `queue_review_read/5` reads one."
  @spec queue_review_entries(String.t(), String.t()) :: [map()]
  defexport(queue_review_entries(household_id, me), do: Queue.review_entries(household_id, me))

  @doc "What holds each decision move on a review read, given its revision (sunna/queue#3)."
  @spec queue_review_controls(map(), String.t() | nil) :: map()
  defexport(queue_review_controls(read, revision),
    span: false,
    do: Queue.review_controls(read, revision)
  )

  @doc "What an approval of a review read authorizes (sunna/queue#3, sunna#82, sunna#118)."
  @spec queue_review_authorizes(map()) :: map()
  defexport(queue_review_authorizes(read), span: false, do: Queue.review_authorizes(read))

  @doc "Where a refusal of a review read may go, each earlier activity with the route's hold, and the one named first (sunna/queue#32)."
  @spec queue_review_returns(map()) :: map()
  defexport(queue_review_returns(read), span: false, do: Queue.review_returns(read))

  # ---- delegated sessions (sunna#264 to #268) ----

  @doc "Fires a delegated session (sunna#264, brain#223): `{:ok, task}` at once, or the refusal by name."
  @spec fire_session(String.t(), String.t() | nil, map()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(fire_session(resident_id, session_key, attrs),
    do: Work.sessions_fire(resident_id, session_key, attrs)
  )

  @doc "The session a conversation is running, by its key (brain#225): its household, task, step and fire; nil for any other."
  @spec session_of_key(String.t(), String.t() | nil) :: map() | nil
  defexport(session_of_key(resident_id, key), do: Work.sessions_of_key(resident_id, key))

  @doc "Whether her agreement has delegated sessions on (agathos-daimon#75)."
  @spec sessions_on?(String.t()) :: boolean()
  defexport(sessions_on?(resident_id), do: Work.sessions_on?(resident_id))

  @doc "A session's call recorded on its task, once by its key (brain#225, seshat#194)."
  @spec record_session_call(String.t(), pos_integer(), String.t(), String.t(), map()) ::
          {:ok, list()} | {:error, term()}
  defexport(record_session_call(household_id, task, act, key, entry),
    do: Work.sessions_record_call(household_id, task, act, key, entry)
  )

  @doc "A session's turn ceiling as a fire names it, or the setting's; refused over the bound (sunna#267)."
  @spec session_turns(term()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(session_turns(turns), do: Work.sessions_turns(turns))

  @doc "A session's record counts (seshat#194): changed, no-op, letters, refused."
  @spec session_counts(map()) :: map()
  defexport(session_counts(session), do: Work.sessions_counts(session))

  @doc "The words a session's call is refused in while the switch is off (brain#225)."
  @spec sessions_switched_off_words() :: String.t()
  defexport(sessions_switched_off_words(), do: Work.sessions_switched_off_words())

  @doc """
  The layer edit that removed a task's activity (sunna#85), read from the
  task's own stream: `%{at, actor}`, or nil when no edit removed it (a
  citation's follow says who and when, sunna#223).
  """
  @spec queue_removed_by_edit(String.t(), pos_integer(), String.t()) :: map() | nil
  defexport(queue_removed_by_edit(household_id, task, act_id),
    do: Queue.removed_by_edit(household_id, task, act_id)
  )

  @doc "Activities by filter: who, views, project, type, task; each with its task and its blocker named."
  @spec queue_activities(String.t(), map()) :: [map()]
  defexport(queue_activities(household_id, filter \\ %{}),
    do: Queue.activities(household_id, filter)
  )

  @doc "Waiting on me (§2.2): ready first by what stands behind it, then the later and the owned."
  @spec queue_waiting_on(String.t(), String.t()) :: map()
  defexport(queue_waiting_on(household_id, who), do: Queue.waiting_on(household_id, who))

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
    do: Queue.waiting_now(household_id, who)
  )

  @doc """
  Work's Records (client#35): each task's records grouped by slot, what
  is operative first; `filter` holds `task` (a number) and `who` (a
  member), which combine; `viewer` the actor reading, for each task's
  `may_move` (sunna#91).
  """
  @spec queue_records(String.t(), map(), Oneiroi.Actor.t()) :: [map()]
  defexport(queue_records(household_id, filter, viewer),
    do: Queue.records(household_id, filter, viewer)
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
    do: Queue.working_on(household_id, doc_key)
  )

  @doc "The one order (sunna#265) of the activities a filter gives: `%{scheduled, not_scheduled, waiting}`."
  @spec queue_order(String.t(), map()) :: map()
  defexport(queue_order(household_id, filter), do: Queue.queue_order(household_id, filter))

  @doc "The closed lines of these tasks (sunna#147), by number."
  @spec queue_closed_lines(String.t(), [map()]) :: map()
  defexport(queue_closed_lines(household_id, tasks),
    do: Queue.closed_lines(household_id, tasks)
  )

  @doc "What each open task of these numbers (every open one when nil) waits on from a person (sunna/queue#48), by number."
  @spec queue_waiting_on_input(String.t(), [integer()] | nil) :: %{integer() => [map()]}
  defexport(queue_waiting_on_input(household_id, numbers \\ nil),
    do: Queue.waiting_on_input(household_id, numbers)
  )

  @doc "A task's next action, or nil."
  @spec queue_next_action(String.t(), Oneiroi.Sunna.Store.Queue.Task.t()) :: map() | nil
  defexport(queue_next_action(household_id, task), do: Queue.next_action(household_id, task))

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
        do: Work.schedule_changed(resident_id)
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
        do: Work.schedule_changed(resident_id)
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

  @doc "The latest free-time runs, newest first, each with its day, slot, outcome and the conversation it opened (sunna/free_time#4), misses included."
  @spec free_time_history(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.FreeTimeRun.t()]
  defexport(free_time_history(resident_id, limit),
    do: Scope.resident(resident_id, fn -> Store.free_time_history(limit) end)
  )

  @doc "The last free-time run that ran, misses aside, or nil (sunna/free_time#3): what the free-time heartbeat reads."
  @spec free_time_last_ran(String.t()) :: Oneiroi.Sunna.Store.FreeTimeRun.t() | nil
  defexport(free_time_last_ran(resident_id),
    do: Scope.resident(resident_id, fn -> Store.free_time_last_ran() end)
  )

  @doc "The missed free-time slots whose day is one of the last `days` local days, today included, latest due first (sunna/free_time#3)."
  @spec free_time_missed(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.FreeTimeRun.t()]
  defexport free_time_missed(resident_id, days) do
    from =
      resident_id
      |> Schedules.local_now()
      |> DateTime.to_date()
      |> Date.add(-(days - 1))
      |> Date.to_iso8601()

    Scope.resident(resident_id, fn -> Store.free_time_missed_from(from) end)
  end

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
    do: Wake.part_texts(resident_id, parts)
  )

  @doc "Every firing over the last `days` days in the resident's zone, for the audits."
  @spec firings(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Firing.t()]
  defexport(firings(resident_id, days), do: Schedules.firings(resident_id, days))

  @doc "The journal's day rows, newest first."
  @spec days(String.t(), pos_integer()) :: [Oneiroi.Sunna.Store.Day.t()]
  defexport(days(resident_id, limit), do: Schedules.days(resident_id, limit))

  @doc "A calendar range of her local days (sunna#48): `{:ok, %{from, to, today, zone, days}}`, or `sunna_day_invalid` / `sunna_range_invalid`."
  @spec days_range(String.t(), term(), term()) :: {:ok, map()} | {:error, term()}
  defexport(days_range(resident_id, from, to), do: Checkins.calendar_range(resident_id, from, to))

  @doc "The schedule the rules as they stand would run on each of `days` that is today or later (sunna#48): day to `%{quiet, rounds, entries}`."
  @spec day_schedules(String.t(), [String.t()]) :: %{String.t() => map()}
  defexport(day_schedules(resident_id, days), do: Checkins.calendar_schedules(resident_id, days))

  @doc "One day row, or nil."
  @spec day(String.t(), String.t()) :: Oneiroi.Sunna.Store.Day.t() | nil
  defexport(day(resident_id, day), do: Schedules.day(resident_id, day))

  @doc "Opens a day row the journal reached first (seshat#21); the schedule's row still, minted here."
  @spec open_day(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open_day(resident_id, day, actor),
    do: Schedules.open_day(resident_id, day, actor)
  )

  @doc "Runs one resident's tick now; what the minute job does for each."
  @spec tick(String.t()) :: :ok | :skipped
  defexport(tick(resident_id), do: Tick.tick(resident_id))

  @doc "Wakes a resident's Oneiroi chat for her house (sunna#51): a sheet turn, a digest or a round's turn, with the house's note; `opts` carries `late:`, `answer_by:` (brain#166) and `before_read:` (gaia#73)."
  @spec wake_for_household(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil, keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(wake_for_household(resident_id, note, actor, wake_id \\ nil, opts \\ []),
    do: Wakes.wake_for_household(resident_id, note, actor, wake_id, opts)
  )

  @doc "Wakes a resident's main chat for her turn on a succession workspace's thread, billed as a succession's, her context assembled whole and her words decided for the workspace's audience, quiet hours aside (sunna/wakes#3); answers the captured turn."
  @spec wake_for_succession(
          String.t(),
          String.t(),
          map(),
          Oneiroi.Actor.t(),
          String.t() | nil,
          keyword()
        ) :: {:ok, map()} | {:error, term()}
  defexport(wake_for_succession(resident_id, note, audience, actor, wake_id \\ nil, opts \\ []),
    do: Wakes.wake_for_succession(resident_id, note, audience, actor, wake_id, opts)
  )

  @doc "Settles a woken turn's answer by the one closing-text rule (sunna#137): `:already`, `:passed` (blank), `:posted`, or `{:refused, error}`; each end the caller's."
  @spec settle_closing(term(), map()) :: :already | :passed | :posted | {:refused, term()}
  defexport(settle_closing(answer, handlers),
    do: Wake.closing_settle(answer, handlers)
  )

  @doc "Wakes a resident's chat for a house check-in or a mention, quiet hours aside (sunna#65); `before_read:` as `wake_for_household/5`'s."
  @spec wake_for_house(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil, keyword()) ::
          {:ok, :woken} | {:error, term()}
  defexport(wake_for_house(resident_id, note, actor, wake_id \\ nil, opts \\ []),
    do: Wakes.wake_for_house(resident_id, note, actor, wake_id, opts)
  )

  @doc "Manifests a wake (sunna#71): its channel and what it carried; options `household_id`, `delivered`. Answers its id."
  @spec manifest_wake(String.t(), String.t(), [map()], keyword()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(manifest_wake(resident_id, channel, causes, opts \\ []),
    do: Wake.log_manifest(resident_id, channel, causes, opts)
  )

  @doc "Whether a wake was marked read (sunna#71): its note went into her turn; the stage a failed round turn's wake reads (gaia#78)."
  @spec wake_read?(String.t(), String.t() | nil) :: boolean()
  defexport(wake_read?(resident_id, wake_id), do: Wake.log_read?(resident_id, wake_id))

  @doc "The wake log of these residents (sunna#71), newest first: channel, causes, when manifested and read."
  @spec wakes([String.t()], pos_integer()) :: [map()]
  defexport(wakes(resident_ids, limit \\ 100), do: Wake.log_list(resident_ids, limit))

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
    do: Checkins.backfill_start(resident_id, from, to, lists, actor)
  )

  @doc "Stops the memory backfill (sunna#59)."
  @spec backfill_stop(String.t()) :: :ok
  defexport(backfill_stop(resident_id), do: Checkins.backfill_stop(resident_id))

  @doc "Where the memory backfill is (sunna#59): the day and pass, the last day, the lists; nil when none runs."
  @spec backfill_status(String.t()) :: map() | nil
  defexport(backfill_status(resident_id), do: Checkins.backfill_status(resident_id))
end
