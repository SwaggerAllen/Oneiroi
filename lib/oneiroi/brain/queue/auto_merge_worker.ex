defmodule Oneiroi.Brain.Queue.AutoMergeWorker do
  @moduledoc """
  One task's merge into staging evaluated (sunna#182, brain#169): asked
  after a decision or waiver on a review of the task, and by the tick.
  Unique per task while one waits, so a burst of decisions is one read
  of GitHub. Replay-safe: a merged review is no longer live, and a held
  line the same as the last records nothing.
  """
  use Oneiroi.Worker, queue: :brain_auto_merge, unique: [period: 30]

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Queue.AutoMerge
  alias Oneiroi.Sunna

  @doc """
  Asks for the task's merge into staging to be checked (sunna#182): one
  evaluation queued per task at a time; nothing when the switch is off.
  """
  @spec ask(String.t(), pos_integer()) :: :ok
  def ask(household_id, task) do
    if Sunna.queue_auto_merge?() do
      _ =
        Jobs.enqueue(__MODULE__, %{"household_id" => household_id, "task" => task},
          unique: [
            period: :infinity,
            keys: [:household_id, :task],
            states: [:available, :scheduled]
          ]
        )
    end

    :ok
  end

  def run(%{"household_id" => household_id, "task" => task}) do
    _ = AutoMerge.evaluate(household_id, task)
    :ok
  end
end
