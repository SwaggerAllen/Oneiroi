# The old names of the workers this change moved into Sunna's root
# subsystems (systems/sunna.md). Oban stores a job's worker by module
# name, so a job queued under an old name before the release runs through
# its shim, which calls the renamed worker through its subsystem's facade.
# Remove these after one release.

defmodule Oneiroi.Sunna.TickWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Tick.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_tick, unique: [period: 30]

  alias Oneiroi.Sunna.Tick

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Tick.run_worker(args)
end

defmodule Oneiroi.Sunna.WorkWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Work.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work, max_attempts: 1

  alias Oneiroi.Sunna.Work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Work.run_worker(args)
end

defmodule Oneiroi.Sunna.CoderWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Coder.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Coder

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Coder.run_worker(args)
end

defmodule Oneiroi.Sunna.FreeTimeWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.FreeTime.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_free_time, max_attempts: 1

  alias Oneiroi.Sunna.FreeTime

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: FreeTime.run_worker(args)
end

defmodule Oneiroi.Sunna.ListenWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.ListenWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Questions

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Questions.run_listen_worker(args)
end

defmodule Oneiroi.Sunna.QuestionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.QuestionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Questions

  @doc "Runs the job as the renamed worker does, its attempt read the same (sunna/questions#3)."
  @spec run(map(), Oban.Job.t()) :: term()
  def run(args, job), do: Questions.run_question_worker(args, job)
end

defmodule Oneiroi.Sunna.LateAnswerWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.LateAnswerWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Questions

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Questions.run_late_answer_worker(args)
end

defmodule Oneiroi.Sunna.SessionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Work.SessionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Work.run_session_worker(args)
end

defmodule Oneiroi.Sunna.TaskPostWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Wakes.TaskPostWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Wakes

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Wakes.run_task_post_worker(args)
end

defmodule Oneiroi.Sunna.TaskSessionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Wakes.TaskSessionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Wakes

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Wakes.run_task_session_worker(args)
end

defmodule Oneiroi.Sunna.BackfillWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Checkins.BackfillWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_backfill, max_attempts: 1

  alias Oneiroi.Sunna.Checkins

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Checkins.run_backfill_worker(args)
end

defmodule Oneiroi.Sunna.BatchMigration do
  @moduledoc "The old name of `Oneiroi.Sunna.Queue.BatchMigration`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Queue

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Queue.run_batch_migration(args)
end
