# Oban stores a job's worker by module name, so each worker the brain's
# nesting renamed (PR #PRNUM) keeps its old name here for one release: a job
# queued under it before the deploy still runs, through the new module.
# Remove this file in the release after the one that carries PR #PRNUM.

defmodule Oneiroi.Brain.SurfaceRecordWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Tools.SurfaceRecordWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_surface

  alias Oneiroi.Brain.Tools.SurfaceRecordWorker

  def run(args), do: SurfaceRecordWorker.run(args)
end

defmodule Oneiroi.Brain.RecordChunkWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Plugins.RecordChunkWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_record_chunks

  alias Oneiroi.Brain.Plugins.RecordChunkWorker

  @impl Oban.Worker
  def backoff(job), do: RecordChunkWorker.backoff(job)

  def run(args), do: RecordChunkWorker.run(args)
end

defmodule Oneiroi.Brain.NeedsYouPushWorker do
  @moduledoc "The old name of `Oneiroi.Brain.NeedsYou.NeedsYouPushWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_needs_you

  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker

  def run(args), do: NeedsYouPushWorker.run(args)
end

defmodule Oneiroi.Brain.SurfacePruneWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Tools.SurfacePruneWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_surface

  alias Oneiroi.Brain.Tools.SurfacePruneWorker

  def run(args), do: SurfacePruneWorker.run(args)
end

defmodule Oneiroi.Brain.AutoMergeWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Queue.AutoMergeWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_auto_merge

  alias Oneiroi.Brain.Queue.AutoMergeWorker

  def run(args), do: AutoMergeWorker.run(args)
end

defmodule Oneiroi.Brain.OracleWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Turn.OracleWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_oracle

  alias Oneiroi.Brain.Turn.OracleWorker

  def run(args), do: OracleWorker.run(args)
end

defmodule Oneiroi.Brain.AutoMergeTickWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Queue.AutoMergeTickWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_auto_merge_tick

  alias Oneiroi.Brain.Queue.AutoMergeTickWorker

  def run(args), do: AutoMergeTickWorker.run(args)
end

defmodule Oneiroi.Brain.ToolUseWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Tools.ToolUseWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_tool_use

  alias Oneiroi.Brain.Tools.ToolUseWorker

  def run(args), do: ToolUseWorker.run(args)
end

defmodule Oneiroi.Brain.MergeWatchWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Queue.MergeWatchWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_merge_watch

  alias Oneiroi.Brain.Queue.MergeWatchWorker

  def run(args), do: MergeWatchWorker.run(args)
end

defmodule Oneiroi.Brain.MergePassWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Queue.MergePassWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_merge_pass

  alias Oneiroi.Brain.Queue.MergePassWorker

  def run(args), do: MergePassWorker.run(args)
end

defmodule Oneiroi.Brain.ForwardWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Turn.ForwardWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_forward

  alias Oneiroi.Brain.Turn.ForwardWorker

  def run(args), do: ForwardWorker.run(args)
end

defmodule Oneiroi.Brain.MergePassRetryWorker do
  @moduledoc "The old name of `Oneiroi.Brain.Queue.MergePassRetryWorker`, for jobs queued before PR #PRNUM; removed after one release."
  use Oneiroi.Worker, queue: :brain_merge_pass

  alias Oneiroi.Brain.Queue.MergePassRetryWorker

  def run(args), do: MergePassRetryWorker.run(args)
end
