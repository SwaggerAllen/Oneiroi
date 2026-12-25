defmodule Oneiroi.Kumbukumbu.Retrieval do
  @moduledoc """
  The retrieval subsystem's boundary (`systems/kumbukumbu/retrieval.md`):
  the index, ranking, the madeleine, common and protected recall and
  the reach records.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu,
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba,
      Oneiroi.Kumbukumbu.Audience,
      Oneiroi.Kumbukumbu.Edges
    ],
    exports: [
      CommonRecall,
      CommonRecall.Candidate,
      Index,
      Madeleine,
      Paragraphs,
      ProtectedRecall,
      Ranking,
      ReachRecords,
      RecallBatches,
      RecallHistory,
      RecallReceipts,
      RecordChunks
    ]
end
