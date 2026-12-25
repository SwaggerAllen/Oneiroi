defmodule Oneiroi.Brain.Queue do
  @moduledoc """
  The house queue from her side (`systems/brain/queue.md`): the queue
  tools, the merge watch and merge pass, the pull-requests port and
  delegated sessions. This module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      AutoMergeTickWorker,
      AutoMergeWorker,
      HouseCopy,
      HouseQueue,
      MergePassRetryWorker,
      MergePassWorker,
      MergeWatchWorker,
      Pulls,
      Pulls.Fake,
      Pulls.GitHub,
      QueueDocs,
      QueueHeads
    ]
end
