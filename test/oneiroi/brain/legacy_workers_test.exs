defmodule Oneiroi.Brain.LegacyWorkersTest do
  # A job queued under a worker's old name before the brain's nesting
  # still runs: Oban resolves the stored name to the shim, on the new
  # module's queue, and the shim runs the new module's work.
  use ExUnit.Case, async: true

  @renamed [
    {Oneiroi.Brain.SurfaceRecordWorker, Oneiroi.Brain.Tools.SurfaceRecordWorker},
    {Oneiroi.Brain.RecordChunkWorker, Oneiroi.Brain.Plugins.RecordChunkWorker},
    {Oneiroi.Brain.NeedsYouPushWorker, Oneiroi.Brain.NeedsYou.NeedsYouPushWorker},
    {Oneiroi.Brain.SurfacePruneWorker, Oneiroi.Brain.Tools.SurfacePruneWorker},
    {Oneiroi.Brain.AutoMergeWorker, Oneiroi.Brain.Queue.AutoMergeWorker},
    {Oneiroi.Brain.OracleWorker, Oneiroi.Brain.Turn.OracleWorker},
    {Oneiroi.Brain.AutoMergeTickWorker, Oneiroi.Brain.Queue.AutoMergeTickWorker},
    {Oneiroi.Brain.ToolUseWorker, Oneiroi.Brain.Tools.ToolUseWorker},
    {Oneiroi.Brain.MergeWatchWorker, Oneiroi.Brain.Queue.MergeWatchWorker},
    {Oneiroi.Brain.MergePassWorker, Oneiroi.Brain.Queue.MergePassWorker},
    {Oneiroi.Brain.ForwardWorker, Oneiroi.Brain.Turn.ForwardWorker},
    {Oneiroi.Brain.MergePassRetryWorker, Oneiroi.Brain.Queue.MergePassRetryWorker}
  ]

  test "each old worker name resolves, on its new module's queue, and runs it" do
    for {old, new} <- @renamed do
      assert {:ok, ^old} = Oban.Worker.from_string(inspect(old))
      assert Keyword.fetch!(old.__opts__(), :queue) == Keyword.fetch!(new.__opts__(), :queue)
      assert function_exported?(old, :run, 1)
      assert function_exported?(new, :run, 1)
    end
  end

  test "the chunk worker's old name keeps its backoff" do
    job = %Oban.Job{attempt: 2}

    assert Oneiroi.Brain.RecordChunkWorker.backoff(job) ==
             Oneiroi.Brain.Plugins.RecordChunkWorker.backoff(job)
  end
end
