defmodule Oneiroi.Sunna.QuestionWakes do
  @moduledoc """
  A question's wake and its answer's delivery (sunna#157): each
  `QuestionAdded` asks `QuestionWorker` to wake the answerer, and each
  `QuestionAnswered` to carry the answer to the asking step's holder
  (`QuestionRoutes`), once per question and direction. A question its
  resident answerer passed to a witness (`QuestionRouted`, sunna#178)
  wakes him exactly as one asked of him does. A document reset's cancelled
  step tells its holder, and its question closed unanswered its answerer
  (`StepCancelled`, `QuestionClosed`, sunna#206).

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
  def handle(%E.QuestionAdded{} = e, _metadata), do: enqueue("asked", e)
  def handle(%E.QuestionAnswered{} = e, _metadata), do: enqueue("answered", e)
  def handle(%E.QuestionRouted{} = e, _metadata), do: enqueue("routed", e)

  # A document reset's cancelled step and closed question (sunna#206):
  # its holder or answerer told, read off the event, since the reset
  # removes the step from the task.
  def handle(%E.StepCancelled{} = e, _metadata),
    do: enqueue("cancelled", e, %{"holder" => e.holder, "reason" => e.reason})

  def handle(%E.QuestionClosed{} = e, _metadata),
    do: enqueue("closed", e, %{"holder" => e.answerer, "reason" => e.reason, "asks" => e.asks})

  def handle(_event, _metadata), do: :ok

  defp enqueue(direction, e, more \\ %{}) do
    Jobs.enqueue(
      QuestionWorker,
      Map.merge(
        %{"direction" => direction, "household_id" => e.id, "task" => e.task, "act" => e.act},
        more
      ),
      unique: [
        period: :infinity,
        keys: [:direction, :household_id, :act],
        states: [:available, :scheduled, :executing, :retryable, :completed]
      ]
    )

    :ok
  end
end
