defmodule Oneiroi.Sunna.Questions.LateAnswerWorker do
  @moduledoc """
  One trigger of a late answer's notice (sunna#183): a run's end, or an
  answer landing at a work run's key (`LateAnswers`). Each writes at most
  one notice an answer, by the memory stream's key, so a retry writes
  nothing more.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Questions.LateAnswers

  @doc "The job for a run's end (sunna#183): the ended run as its end recorded it, its key from its claim."
  def ended_args(%{session_key: key} = e) when is_binary(key),
    do: %{
      "trigger" => "ended",
      "resident_id" => e.id,
      "key" => key,
      "run_id" => e.run_id,
      "household" => e.household,
      "task" => e.task,
      "act" => e.act,
      "ended_at" => DateTime.to_iso8601(e.at)
    }

  @doc "The job for a task session's release (sunna#188)."
  def released_args(e),
    do: %{"trigger" => "released", "resident_id" => e.id, "key" => e.session_key}

  @doc "The job for an answer of the four kinds landing at a conversation (sunna#183)."
  def landed_args(e), do: %{"trigger" => "landed", "resident_id" => e.id, "number" => e.number}

  def run(%{"trigger" => "ended", "resident_id" => id} = args) do
    {:ok, at, _offset} = DateTime.from_iso8601(args["ended_at"])

    LateAnswers.ended(id, %{
      key: args["key"],
      run_id: args["run_id"],
      household: args["household"],
      task: args["task"],
      act: args["act"],
      ended_at: at
    })
  end

  def run(%{"trigger" => "released", "resident_id" => id, "key" => key}),
    do: LateAnswers.released(id, key)

  def run(%{"trigger" => "landed", "resident_id" => id, "number" => n}),
    do: LateAnswers.landed(id, n)
end
