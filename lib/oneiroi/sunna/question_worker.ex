defmodule Oneiroi.Sunna.QuestionWorker do
  @moduledoc """
  Wakes a question's answerer, or carries its answer to the asking step's
  holder (sunna#157, `QuestionRoutes`), or its withdrawal (sunna#225); a question passed to a witness
  (sunna#178) wakes him as one asked of him does; a document reset tells
  a cancelled step's holder and a withdrawn question's answerer (sunna#206). A wake declined (she is not
  active, or not yet open to the house) is logged and not tried again:
  the question stays on the queue and her bell, and its answer on the
  step's record.
  """
  use Oneiroi.Worker, queue: :sunna_work

  require Logger

  alias Oneiroi.Sunna.QuestionRoutes

  def run(%{"direction" => direction, "household_id" => h, "task" => task, "act" => act} = args) do
    result =
      case direction do
        how when how in ["outcome_cancelled", "outcome_closed", "mark_closed", "mark_referred"] ->
          QuestionRoutes.changed(h, task, act, args["holder"], how, args["reason"])

        "cancelled" ->
          QuestionRoutes.cancelled(h, task, act, args["holder"], args["reason"])

        "closed" ->
          QuestionRoutes.closed(h, task, act, args["holder"], args["reason"])

        how when how in ["asked", "routed"] ->
          QuestionRoutes.asked(h, task, act)

        "answered" ->
          QuestionRoutes.answered(h, task, act)

        "withdrawn" ->
          QuestionRoutes.withdrawn(h, task, act, args["holder"])
      end

    case result do
      {:ok, _how} ->
        :ok

      {:error, reason} ->
        Logger.warning("question #{act} not delivered (#{direction}): #{inspect(reason)}")
        :ok
    end
  end
end
