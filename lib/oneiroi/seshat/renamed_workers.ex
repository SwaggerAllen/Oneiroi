# The old names of the workers this change moved into Seshat's nested
# boundaries (plan 3.7, PR #438).
# Oban stores a job's worker by module name, so a job queued under an old
# name before the release runs through its shim. Remove these after one
# release.

defmodule Oneiroi.Seshat.ReviewThreadWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.ReviewThreadWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.ReviewThreadWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.QueueIndexWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.QueueIndexWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.QueueIndexWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.HouseIndexWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.HouseIndexWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_house_index

  alias Oneiroi.Seshat.Household.HouseIndexWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.TaskThreadWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.TaskThreadWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.TaskThreadWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.HouseholdBallotWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Household.HouseholdBallotWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.HouseholdBallotWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.HouseRenderWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.HouseRenderWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Workspace.HouseRenderWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.HouseCommitWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.HouseCommitWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Workspace.HouseCommitWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.Household.ModelImportWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Workspace.ModelImportWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_house_model

  alias Oneiroi.Seshat.Workspace.ModelImportWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.AnnotationRefreshWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_nightly

  alias Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.MemoryReportSweepWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_memory_reports

  alias Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end

defmodule Oneiroi.Seshat.BookHistoryWorker do
  @moduledoc "The old name of `Oneiroi.Seshat.Sources.BookHistoryWorker`, for jobs queued before the rename (PR #438); remove after one release."
  use Oneiroi.Worker, queue: :seshat_books

  alias Oneiroi.Seshat.Sources.BookHistoryWorker, as: Renamed

  @doc "Runs the job as the renamed worker does."
  @spec run(map()) :: term()
  def run(args), do: Renamed.run(args)
end
