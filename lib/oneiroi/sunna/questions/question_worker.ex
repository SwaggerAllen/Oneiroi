defmodule Oneiroi.Sunna.Questions.QuestionWorker do
  @moduledoc """
  Wakes a question's answerer, or carries its answer to the asking step's
  holder (sunna#157, `Routes`), or its withdrawal (sunna#225); a question passed to a witness
  (sunna#178) wakes him as one asked of him does; a document reset tells
  a cancelled step's holder and a withdrawn question's answerer (sunna#206). A wake declined (she is not
  active, or not yet open to the house) is logged and not tried again:
  the question stays on the queue and her bell, and its answer on the
  step's record.

  A wake whose turn crashed or never ran (`Oneiroi.Sunna.Wake.retry?/1`)
  is tried again (sunna/questions#3): the job fails, so Oban runs it
  again after `backoff/1`, up to `SUNNA_QUESTION_WAKE_RETRIES` times;
  each attempt manifests a wake of its own, and the failed one is
  recorded failed on the log (sunna/wake#3). The attempt after the last
  retry that fails too ends the job: a question's wake tells the asking
  step's holder it never reached its answerer, naming the question and
  the failure (`Routes.undelivered/5`).
  """
  use Oneiroi.Worker, queue: :sunna_work

  require Logger

  alias Oneiroi.Config
  alias Oneiroi.Sunna.Questions.Routes
  alias Oneiroi.Sunna.Wake

  def run(args, %Oban.Job{attempt: attempt}) do
    %{"direction" => direction, "act" => act} = args

    case route(args) do
      {:ok, _how} ->
        :ok

      # A turn running in her task session is waited for (sunna/questions#6).
      {:snooze, _seconds} = wait ->
        wait

      {:error, reason} ->
        retries = Config.fetch!(:sunna, :question_wake_retries)

        cond do
          not Wake.retry?(reason) ->
            Logger.warning("question #{act} not delivered (#{direction}): #{inspect(reason)}")
            :ok

          attempt <= retries ->
            Logger.warning(
              "question #{act} not delivered (#{direction}), attempt #{attempt} of #{retries + 1}, tried again: #{inspect(reason)}"
            )

            {:error, reason}

          true ->
            Logger.error(
              "question #{act} not delivered (#{direction}) after #{attempt} attempts: #{inspect(reason)}"
            )

            _ = Routes.undelivered(args["household_id"], args["task"], act, direction, reason)
            :ok
        end
    end
  end

  # A minute, then two, then four, as a letter's wake waits (sunna/wakes#4).
  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: Wake.retry_seconds(attempt)

  defp route(
         %{"direction" => direction, "household_id" => h, "task" => task, "act" => act} = args
       ) do
    case direction do
      how when how in ["outcome_cancelled", "outcome_closed", "mark_closed", "mark_referred"] ->
        Routes.changed(h, task, act, args["holder"], how, args["reason"])

      "cancelled" ->
        Routes.cancelled(h, task, act, args["holder"], args["reason"])

      "closed" ->
        Routes.closed(h, task, act, args["holder"], args["reason"])

      how when how in ["asked", "routed"] ->
        Routes.asked(h, task, act)

      "answered" ->
        Routes.answered(h, task, act)

      "withdrawn" ->
        Routes.withdrawn(h, task, act, args["holder"])
    end
  end
end
