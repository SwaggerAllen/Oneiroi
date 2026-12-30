defmodule Oneiroi.Sunna.Questions do
  @moduledoc """
  Questions on a step (systems/sunna/questions.md): their routing, answers and rests, listens and late answers.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Wake,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.Coder,
      Oneiroi.Sunna.Wakes,
      Oneiroi.Sunna.Work
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :questions

  alias Oneiroi.Sunna.Questions.Errors
  alias Oneiroi.Sunna.Questions.LateAnswerWorker
  alias Oneiroi.Sunna.Questions.Listens
  alias Oneiroi.Sunna.Questions.ListenWorker
  alias Oneiroi.Sunna.Questions.QuestionWorker

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): a listen
  # recorded by the queue's service.
  def provides, do: [listens: __MODULE__]

  @doc "Records a listen on a step (sunna#216)."
  defexport(listen(household_id, task, act, attrs, actor, on_task),
    do: Listens.listen(household_id, task, act, attrs, actor, on_task)
  )

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:listen_hours, "SUNNA_LISTEN_HOURS",
       cast: &__MODULE__.cast_listen_hours/1,
       default: "24",
       tag: :bound,
       usage:
         "how long a listen waits when it names no deadline (sunna#216): a step of hers listening for named arrivals blocks at its deadline, saying what never came. A day by default; a listen may name an hour to a week, and this setting is held to the same bounds"},
      {:question_wake_retries, "SUNNA_QUESTION_WAKE_RETRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times a question's wake, or its answer's delivery, is tried again after its turn crashed or never ran (sunna/questions#3), a minute, two and four apart: three, as a work run's (sunna#172); one failure more is the last, and a question's wake then tells the asking step's holder it never reached its answerer"}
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
  # The subscriptions this subsystem runs, gathered by `Oneiroi.Sunna.children/0` (apsu#93).
  def children,
    do: [
      Oneiroi.Sunna.Questions.QuestionWakes,
      Oneiroi.Sunna.Questions.LateAnswerWakes,
      Oneiroi.Sunna.Questions.ListenWakes
    ]

  @doc false
  # This subsystem's cron, `{queue, schedule, worker}`, gathered by `Oneiroi.Sunna.oban_queues/0` (apsu#93).
  def cron,
    do: [
      # At boot, every open listen past its deadline decided (sunna#216).
      {:sunna_work, "@reboot", Oneiroi.Sunna.Questions.ListenWorker}
    ]

  @doc "Runs a job queued under `Oneiroi.Sunna.ListenWorker`, the old name of `ListenWorker` (one release)."
  defexport(run_listen_worker(args), do: ListenWorker.run(args))

  @doc "Runs a job queued under `Oneiroi.Sunna.QuestionWorker`, the old name of `QuestionWorker` (one release)."
  defexport(run_question_worker(args, job), do: QuestionWorker.run(args, job))

  @doc "Runs a job queued under `Oneiroi.Sunna.LateAnswerWorker`, the old name of `LateAnswerWorker` (one release)."
  defexport(run_late_answer_worker(args), do: LateAnswerWorker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Listens.sweep/0`."
  defexport(sweep(), do: Listens.sweep())
end
