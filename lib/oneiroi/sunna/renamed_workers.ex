# The old names of the workers this change moved into Sunna's root
# subsystems (systems/sunna.md). Oban stores a job's worker by module
# name, so a job queued under an old name before the release runs through
# its shim, which calls the renamed worker through its subsystem's facade.
# Remove these after one release.

defmodule Oneiroi.Sunna.TickWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Tick.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_tick, unique: [period: 30]

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Tick.run_worker(args)
end

defmodule Oneiroi.Sunna.WorkWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Work.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work, max_attempts: 1

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Work.run_worker(args)
end

defmodule Oneiroi.Sunna.CoderWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Coder.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Coder.run_worker(args)
end

defmodule Oneiroi.Sunna.FreeTimeWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.FreeTime.Worker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_free_time, max_attempts: 1

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.FreeTime.run_worker(args)
end

defmodule Oneiroi.Sunna.ListenWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.ListenWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Questions.run_listen_worker(args)
end

defmodule Oneiroi.Sunna.QuestionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.QuestionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Questions.run_question_worker(args)
end

defmodule Oneiroi.Sunna.LateAnswerWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Questions.LateAnswerWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Questions.run_late_answer_worker(args)
end

defmodule Oneiroi.Sunna.SessionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Work.SessionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Work.run_session_worker(args)
end

defmodule Oneiroi.Sunna.TaskPostWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Wakes.TaskPostWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Wakes.run_task_post_worker(args)
end

defmodule Oneiroi.Sunna.TaskSessionWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Wakes.TaskSessionWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Wakes.run_task_session_worker(args)
end

defmodule Oneiroi.Sunna.BackfillWorker do
  @moduledoc "The old name of `Oneiroi.Sunna.Checkins.BackfillWorker`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_backfill, max_attempts: 1

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Checkins.run_backfill_worker(args)
end

defmodule Oneiroi.Sunna.BatchMigration do
  @moduledoc "The old name of `Oneiroi.Sunna.Queue.BatchMigration`, for jobs queued before the rename; remove after one release."
  use Oneiroi.Worker, queue: :sunna_work

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Oneiroi.Sunna.Queue.run_batch_migration(args)
end
