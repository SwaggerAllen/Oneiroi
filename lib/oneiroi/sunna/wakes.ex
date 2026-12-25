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
      Oneiroi.Sunna.Work
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :wakes

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Wakes.Errors.all()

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
      {:work_letter_batch_seconds, "SUNNA_WORK_LETTER_BATCH_SECONDS",
       cast: :integer,
       default: "600",
       tag: :bound,
       usage:
         "how long a work run's held letter to her Oneiroi chat waits, at most, before its batch is due while her runs still have turns running (sunna#168): twice the brain's five-minute turn timeout, so the bound outlasts one turn; a chain of turns longer than it is flushed mid-burst by design"}
    ]
  end

  @doc false
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Wakes.Projector,
      Oneiroi.Sunna.Wakes.TaskSessions
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.TaskPostWorker`, the old name of `TaskPostWorker` (one release)."
  defexport(run_task_post_worker(args), do: Oneiroi.Sunna.Wakes.TaskPostWorker.run(args))

  @doc "Runs a job queued under `Oneiroi.Sunna.TaskSessionWorker`, the old name of `TaskSessionWorker` (one release)."
  defexport(run_task_session_worker(args), do: Oneiroi.Sunna.Wakes.TaskSessionWorker.run(args))
end
