defmodule Oneiroi.Seshat.RenamedWorkersTest do
  @moduledoc """
  A job queued under a worker's old name before the nested-boundary
  renames (plan 3.7) runs: each old name is an Oban worker on the renamed
  one's queue, running the job as it does. Remove with the shims.
  """
  use ExUnit.Case, async: true

  @renamed [
    {Oneiroi.Seshat.ReviewThreadWorker, Oneiroi.Seshat.Household.ReviewThreadWorker},
    {Oneiroi.Seshat.QueueIndexWorker, Oneiroi.Seshat.Household.QueueIndexWorker},
    {Oneiroi.Seshat.HouseIndexWorker, Oneiroi.Seshat.Household.HouseIndexWorker},
    {Oneiroi.Seshat.TaskThreadWorker, Oneiroi.Seshat.Household.TaskThreadWorker},
    {Oneiroi.Seshat.HouseholdBallotWorker, Oneiroi.Seshat.Household.HouseholdBallotWorker},
    {Oneiroi.Seshat.HouseRenderWorker, Oneiroi.Seshat.Workspace.HouseRenderWorker},
    {Oneiroi.Seshat.HouseCommitWorker, Oneiroi.Seshat.Workspace.HouseCommitWorker},
    {Oneiroi.Seshat.Household.ModelImportWorker, Oneiroi.Seshat.Workspace.ModelImportWorker},
    {Oneiroi.Seshat.AnnotationRefreshWorker,
     Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker},
    {Oneiroi.Seshat.MemoryReportSweepWorker,
     Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker},
    {Oneiroi.Seshat.BookHistoryWorker, Oneiroi.Seshat.Sources.BookHistoryWorker}
  ]

  test "each old name is a worker on the renamed worker's queue" do
    for {old, new} <- @renamed do
      assert Code.ensure_loaded?(old), inspect(old)
      assert function_exported?(old, :perform, 1), inspect(old)
      assert function_exported?(old, :run, 1), inspect(old)
      assert old.__opts__()[:queue] == new.__opts__()[:queue], inspect(old)
    end
  end
end
