# The old names of the workers this change moved into Seshat's nested
# boundaries (plan 3.7, PR #438) and into its root subsystems (apsu#93).
# Oban stores a job's worker by module name, so a job queued under an old
# name before the release runs through its shim. Remove these after one
# release.

defmodule Oneiroi.Seshat.ReviewThreadWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.ReviewThreadWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Household.review_thread_worker_run(args)
end

defmodule Oneiroi.Seshat.QueueIndexWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.QueueIndexWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Household.queue_index_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseIndexWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.HouseIndexWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_house_index

  alias Oneiroi.Seshat.Household

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Household.house_index_worker_run(args)
end

defmodule Oneiroi.Seshat.TaskThreadWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.TaskThreadWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Household.task_thread_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseholdBallotWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.HouseholdBallotWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Household.household_ballot_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseRenderWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.HouseRenderWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Workspace

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Workspace.house_render_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseCommitWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.HouseCommitWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Workspace

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Workspace.house_commit_worker_run(args)
end

defmodule Oneiroi.Seshat.Household.ModelImportWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.ModelImportWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_house_model

  alias Oneiroi.Seshat.Workspace

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Workspace.model_import_worker_run(args)
end

defmodule Oneiroi.Seshat.AnnotationRefreshWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_nightly

  alias Oneiroi.Seshat.MemoryReports

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: MemoryReports.annotation_refresh_worker_run(args)
end

defmodule Oneiroi.Seshat.MemoryReportSweepWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_memory_reports

  alias Oneiroi.Seshat.MemoryReports

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: MemoryReports.memory_report_sweep_worker_run(args)
end

defmodule Oneiroi.Seshat.BookHistoryWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Sources.BookHistoryWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_books

  alias Oneiroi.Seshat.Sources

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Sources.book_history_worker_run(args)
end

defmodule Oneiroi.Seshat.IndexWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Sources.IndexWorker`, for jobs queued before the rename (apsu#93); remove after one release."
  use Oneiroi.Worker,
    queue: :seshat_nightly,
    unique: [period: 300, keys: [:resident_id], states: [:available, :scheduled]]

  alias Oneiroi.Seshat.Sources

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Sources.index_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseholdBeatWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Sheet.BeatWorker`, for jobs queued before the rename (apsu#93); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household_beats, unique: [period: 30]

  alias Oneiroi.Seshat.Sheet

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Sheet.beat_worker_run(args)
end

defmodule Oneiroi.Seshat.HouseholdTurnWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Sheet.TurnWorker`, for jobs queued before the rename (apsu#93); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household_turns, max_attempts: 1

  alias Oneiroi.Seshat.Sheet

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Sheet.turn_worker_run(args)
end
