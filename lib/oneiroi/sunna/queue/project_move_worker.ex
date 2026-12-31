defmodule Oneiroi.Sunna.Queue.ProjectMoveWorker do
  @moduledoc "Finish a task's index move. A retry reads the same move's progress again (sunna/queue#104)."
  use Oneiroi.Worker, queue: :sunna_work
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Sunna.Queue.ProjectMoves

  def enqueue(h, id, mode) do
    # The last attempt may still be returning to Oban when a caller
    # resumes under the queue lock. It cannot do any more work.
    waiting = [:available, :scheduled, :retryable]

    states =
      if mode == :resume, do: waiting, else: waiting ++ [:executing, :completed, :discarded]

    Jobs.enqueue(__MODULE__, %{"household_id" => h, "move_id" => id},
      max_attempts: max(1, Config.fetch!(:sunna, :task_move_retries)),
      unique: [period: :infinity, keys: [:move_id], states: states]
    )
  end

  def run(args),
    do: run(args, %Oban.Job{attempt: 1, max_attempts: Config.fetch!(:sunna, :task_move_retries)})

  def run(%{"household_id" => h, "move_id" => id}, job),
    do: ProjectMoves.recover(h, id, job.attempt >= job.max_attempts)

  @impl Oban.Worker
  def backoff(job), do: min(300, Integer.pow(2, min(job.attempt, 9)))
end
