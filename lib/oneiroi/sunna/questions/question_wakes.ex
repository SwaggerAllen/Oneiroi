defmodule Oneiroi.Sunna.Questions.QuestionWakes do
  @moduledoc """
  A question's wake and its answer's delivery (sunna#157, #197): each
  `QuestionAsked` asks `QuestionWorker` to wake the answerer, and each
  `QuestionAnswered` to carry the answer to the asking step's holder
  (`QuestionRoutes`), and each member's `QuestionWithdrawn` the
  withdrawal (sunna#225), once per question and direction. A question its
  resident answerer passed to a witness (`QuestionRouted`, sunna#178)
  wakes him exactly as one asked of him does. A document reset's cancelled
  step tells its holder, and its question withdrawn its answerer
  (`StepCancelled`, the reset's `TaskReset`, sunna#206).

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
  alias Oneiroi.Sunna.Questions.QuestionWorker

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

  # A withdrawal by a member reaches the asking step's holder as an
  # answer does (sunna#225); the platform's, at a drop, an archive or a
  # reset, closes the task's work and tells nobody more.
  def handle(%E.QuestionWithdrawn{by: by} = e, _metadata) when by != "platform",
    do: told("withdrawn", e, e.question, by, nil)

  # A document reset's cancelled step and its questions withdrawn
  # (sunna#206): the holder and each answerer told, read off the events,
  # since the reset removes the step from the task.
  def handle(%E.StepCancelled{reason: "Outcome changed at " <> _} = e, _metadata),
    do: told("outcome_cancelled", e, e.act, e.holder, e.reason)

  def handle(%E.OutcomeChanged{} = e, _metadata) do
    for q <- e.closed, do: told("outcome_closed", e, get(q, :question), get(q, :answerer), e.note)
    :ok
  end

  def handle(%E.MarkChanged{what: "mark referred"} = e, _),
    do: told("mark_referred", e, "#{e.task}/mark", e.answerer, e.note)

  def handle(%E.MarkChanged{question: nil, answerer: a} = e, _) when is_binary(a),
    do: told("mark_closed", e, "#{e.task}/mark", a, e.what)

  def handle(%E.StepCancelled{} = e, _metadata),
    do: told("cancelled", e, e.act, e.holder, e.reason)

  def handle(%E.TaskReset{kind: "documents"} = e, _metadata) do
    for %{} = q <- List.wrap(e.closed) do
      told("closed", e, get(q, :question), get(q, :answerer), e.reason)
    end

    :ok
  end

  def handle(_event, _metadata), do: :ok

  defp get(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))

  defp told(direction, e, act, holder, reason) do
    keys = [:direction, :household_id, :act]

    unique =
      if direction in ["mark_referred", "outcome_cancelled"], do: keys ++ [:move_at], else: keys

    Jobs.enqueue(
      QuestionWorker,
      %{
        "direction" => direction,
        "move_at" => DateTime.to_iso8601(e.at),
        "household_id" => e.id,
        "task" => e.task,
        "act" => act,
        "holder" => holder,
        "reason" => reason
      },
      unique: [
        period: :infinity,
        keys: unique,
        states: [:available, :scheduled, :executing, :retryable, :completed]
      ]
    )

    :ok
  end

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
