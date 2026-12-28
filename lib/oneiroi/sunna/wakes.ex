defmodule Oneiroi.Sunna.Wakes do
  @moduledoc """
  Where a wake goes (systems/sunna/wakes.md): letters, platform answers, sheet turns and task posts waking her chat or free time, and the letter wake's batching. The wake log every wake is manifested in (sunna#71) is the parent's, `Oneiroi.Sunna.Wake.Log`.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Wake,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Coder,
      Oneiroi.Sunna.Work
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :wakes

  alias Oneiroi.Sunna.Wakes.Errors
  alias Oneiroi.Sunna.Wakes.Routes
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Wakes.TaskRounds
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Wakes.TaskWakes

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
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
      {:letter_wake_retries, "SUNNA_LETTER_WAKE_RETRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times a letter whose Oneiroi chat wake crashed or never ran is woken again (sunna/wakes#4), a minute, two and four after each failure, as a question's wake is (sunna/questions#3); one failure more is the last, and the conversation that sent it is then told it never reached her chat"},
      {:work_letter_batch_seconds, "SUNNA_WORK_LETTER_BATCH_SECONDS",
       cast: :integer,
       default: "600",
       tag: :bound,
       usage:
         "how long a work run's held letter to her Oneiroi chat waits, at most, before its batch is due while her runs still have turns running (sunna#168): twice the brain's five-minute turn timeout, so the bound outlasts one turn; a chain of turns longer than it is flushed mid-burst by design"},
      {:task_mention_chain, "SUNNA_TASK_MENTION_CHAIN",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "how many turns task sessions may trade by mentions in one thread before the chain stops (seshat/turns#3): each @T<n>-<resident> or -coder a session writes gives one turn and counts one; at the limit a session's mention wakes nobody and its writer is told so, until a person posts in that thread. Between 2 and 6 by the decision"}
    ]
  end

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      # The task rounds a restart stranded (seshat/turns#2), at boot and
      # each minute after.
      {:sunna_work, "@reboot", Oneiroi.Sunna.Wakes.TaskRoundWorker},
      {:sunna_work, "* * * * *", Oneiroi.Sunna.Wakes.TaskRoundWorker}
    ]

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Wakes.Projector,
      Oneiroi.Sunna.Wakes.TaskSessions
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.TaskPostWorker`, the old name of `TaskPostWorker` (one release)."
  defexport(run_task_post_worker(args), do: TaskPostWorker.run(args))

  @doc "Runs a job queued under `Oneiroi.Sunna.TaskSessionWorker`, the old name of `TaskSessionWorker` (one release)."
  defexport(run_task_session_worker(args), do: TaskSessionWorker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Routes.wake_for_house/3`."
  defexport(wake_for_house(resident_id, note, actor),
    do: Routes.wake_for_house(resident_id, note, actor)
  )

  @doc "See `Routes.wake_for_house/4`."
  defexport(wake_for_house(resident_id, note, actor, wake_id),
    do: Routes.wake_for_house(resident_id, note, actor, wake_id)
  )

  @doc "See `Routes.wake_for_house/5`."
  defexport(wake_for_house(resident_id, note, actor, wake_id, opts),
    do: Routes.wake_for_house(resident_id, note, actor, wake_id, opts)
  )

  @doc "See `Routes.wake_for_household/3`."
  defexport(wake_for_household(resident_id, note, actor),
    do: Routes.wake_for_household(resident_id, note, actor)
  )

  @doc "See `Routes.wake_for_household/4`."
  defexport(wake_for_household(resident_id, note, actor, wake_id),
    do: Routes.wake_for_household(resident_id, note, actor, wake_id)
  )

  @doc "See `Routes.wake_for_household/5`."
  defexport(wake_for_household(resident_id, note, actor, wake_id, opts),
    do: Routes.wake_for_household(resident_id, note, actor, wake_id, opts)
  )

  @doc "See `Routes.wake_for_letters/4`."
  defexport(wake_for_letters(resident_id, local, quiet, actor),
    do: Routes.wake_for_letters(resident_id, local, quiet, actor)
  )

  @doc "See `Routes.wake_for_succession/4`."
  defexport(wake_for_succession(resident_id, note, audience, actor),
    do: Routes.wake_for_succession(resident_id, note, audience, actor)
  )

  @doc "See `Routes.wake_for_succession/5`."
  defexport(wake_for_succession(resident_id, note, audience, actor, wake_id),
    do: Routes.wake_for_succession(resident_id, note, audience, actor, wake_id)
  )

  @doc "See `Routes.wake_for_succession/6`."
  defexport(wake_for_succession(resident_id, note, audience, actor, wake_id, opts),
    do: Routes.wake_for_succession(resident_id, note, audience, actor, wake_id, opts)
  )

  @doc "See `Routes.wake_free_time/4`."
  defexport(wake_free_time(resident_id, local, quiet, actor),
    do: Routes.wake_free_time(resident_id, local, quiet, actor)
  )

  @doc "See `TaskWakes.answer/4`."
  defexport(task_answer(household_id, task, resident_id, answer),
    do: TaskWakes.answer(household_id, task, resident_id, answer)
  )

  @doc "See `TaskWakes.arrival/5`."
  defexport(task_arrival(household_id, task, resident_id, listen_id, about),
    do: TaskWakes.arrival(household_id, task, resident_id, listen_id, about)
  )

  @doc "See `TaskWakes.draft_changed/4`."
  defexport(task_draft_changed(household_id, task, doc, pin),
    do: TaskWakes.draft_changed(household_id, task, doc, pin)
  )

  @doc "See `TaskWakes.first_group/1`."
  defexport(task_first_group(cards), do: TaskWakes.first_group(cards))

  @doc "See `TaskWakes.first_group/2`."
  defexport(task_first_group(household_id, task), do: TaskWakes.first_group(household_id, task))

  @doc "See `TaskWakes.post/3`."
  defexport(task_post(household_id, task, post), do: TaskWakes.post(household_id, task, post))

  @doc "See `TaskWakes.mentions/2`."
  defexport(task_mentions(household_id, post), do: TaskWakes.mentions(household_id, post))

  @doc "See `TaskRounds.stop/3`."
  defexport(task_round_stop(household_id, task, thread),
    do: TaskRounds.stop(household_id, task, thread)
  )

  @doc "See `TaskRounds.rounds/2`."
  defexport(task_rounds(household_id, task), do: TaskRounds.rounds(household_id, task))

  @doc "See `TaskWakes.witness_notices/2`."
  defexport(task_witness_notices(household_id, account_id),
    do: TaskWakes.witness_notices(household_id, account_id)
  )
end
