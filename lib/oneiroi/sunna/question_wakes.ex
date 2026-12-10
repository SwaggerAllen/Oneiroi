defmodule Oneiroi.Sunna.QuestionWakes do
  @moduledoc """
  A question's wake and its answer's delivery (sunna#157, #197): each
  `QuestionAsked` asks `QuestionWorker` to wake the answerer, and each
  `QuestionAnswered` to carry the answer to the asking step's holder
  (`QuestionRoutes`), once per question and direction. A question its
  resident answerer passed to a witness (`QuestionRouted`, sunna#178)
  wakes him exactly as one asked of him does.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; no question
  was asked before it.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_question_wakes",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QuestionWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%E.QuestionAsked{} = e, _metadata), do: enqueue("asked", e, e.question)

  def handle(%E.QuestionAnswered{} = e, _metadata),
    do: enqueue("answered", e, e.question || e.act)

  def handle(%E.QuestionRouted{} = e, _metadata), do: enqueue("routed", e, e.question || e.act)
  def handle(_event, _metadata), do: :ok

  # `act` the question's citation (an old job's, its alias, which reads
  # the same): once per question and direction, so a send-back, which
  # writes no event on it, never wakes or delivers again.
  defp enqueue(direction, e, question) do
    Jobs.enqueue(
      QuestionWorker,
      %{"direction" => direction, "household_id" => e.id, "task" => e.task, "act" => question},
      unique: [
        period: :infinity,
        keys: [:direction, :household_id, :act],
        states: [:available, :scheduled, :executing, :retryable, :completed]
      ]
    )

    :ok
  end
end
