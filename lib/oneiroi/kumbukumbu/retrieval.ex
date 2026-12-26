defmodule Oneiroi.Kumbukumbu.Retrieval do
  @moduledoc """
  The retrieval subsystem's boundary (`systems/kumbukumbu/retrieval.md`):
  the index, ranking, the madeleine, common and protected recall and
  the reach records.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba,
      Oneiroi.Kumbukumbu.Audience,
      Oneiroi.Kumbukumbu.Edges,
      Oneiroi.Kumbukumbu.Store,
      Oneiroi.Kumbukumbu.Error
    ],
    exports: [
      # oneiroi:allow unwrapped_export a struct the brain and the library build and pass to recall
      CommonRecall.Candidate
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :retrieval

  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.Retrieval.Madeleine
  alias Oneiroi.Kumbukumbu.Retrieval.Paragraphs
  alias Oneiroi.Kumbukumbu.Retrieval.ProtectedRecall
  alias Oneiroi.Kumbukumbu.Retrieval.Ranking
  alias Oneiroi.Kumbukumbu.Retrieval.ReachRecords
  alias Oneiroi.Kumbukumbu.Retrieval.RecallBatches
  alias Oneiroi.Kumbukumbu.Retrieval.RecallHistory
  alias Oneiroi.Kumbukumbu.Retrieval.RecallReceipts
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks

  defexport(common_recall_admit(arg1, arg2, arg3, arg4),
    do: CommonRecall.admit(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_admit(arg1, arg2, arg3, arg4, arg5),
    do: CommonRecall.admit(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(common_recall_bounded_passages(arg1, arg2, arg3),
    do: CommonRecall.bounded_passages(arg1, arg2, arg3)
  )

  defexport(common_recall_connect(arg1, arg2, arg3, arg4),
    do: CommonRecall.connect(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_display(arg1, arg2), do: CommonRecall.display(arg1, arg2))
  defexport(common_recall_embeddable?(arg1), do: CommonRecall.embeddable?(arg1))

  defexport(common_recall_in_room?(arg1, arg2),
    span: false,
    do: CommonRecall.in_room?(arg1, arg2)
  )

  defexport(common_recall_inventory(arg1), do: CommonRecall.inventory(arg1))
  defexport(common_recall_labels(arg1, arg2), span: false, do: CommonRecall.labels(arg1, arg2))
  defexport(common_recall_limits, span: false, do: CommonRecall.limits())
  defexport(common_recall_line(arg1), do: CommonRecall.line(arg1))
  defexport(common_recall_metadata(arg1, arg2), do: CommonRecall.metadata(arg1, arg2))
  defexport(common_recall_metadata_many(arg1, arg2), do: CommonRecall.metadata_many(arg1, arg2))

  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4),
    do: CommonRecall.passage_page(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4, arg5),
    do: CommonRecall.passage_page(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(common_recall_permitted?(arg1, arg2, arg3, arg4),
    span: false,
    do: CommonRecall.permitted?(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_permitted_keys(arg1, arg2, arg3, arg4),
    span: false,
    do: CommonRecall.permitted_keys(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_prepare(arg1, arg2, arg3, arg4),
    do: CommonRecall.prepare(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_route_endpoints(arg1), do: CommonRecall.route_endpoints(arg1))

  defexport(common_recall_routes_allowed?(arg1, arg2, arg3, arg4),
    do: CommonRecall.routes_allowed?(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_scene_labels(arg1, arg2),
    span: false,
    do: CommonRecall.scene_labels(arg1, arg2)
  )

  defexport(common_recall_select(arg1, arg2, arg3, arg4, arg5),
    do: CommonRecall.select(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(common_recall_select_many(arg1, arg2, arg3, arg4),
    do: CommonRecall.select_many(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_supplied(arg1, arg2), do: CommonRecall.supplied(arg1, arg2))
  defexport(common_recall_target_turns(arg1, arg2), do: CommonRecall.target_turns(arg1, arg2))
  defexport(common_recall_visible(arg1, arg2, arg3), do: CommonRecall.visible(arg1, arg2, arg3))

  defexport(common_recall_with_chunks(arg1, arg2, arg3),
    do: CommonRecall.with_chunks(arg1, arg2, arg3)
  )

  defexport(index_build(arg1, arg2), span: false, do: Index.build(arg1, arg2))
  defexport(index_build(arg1, arg2, arg3), span: false, do: Index.build(arg1, arg2, arg3))
  defexport(index_footer(arg1, arg2), span: false, do: Index.footer(arg1, arg2))
  defexport(index_line(arg1), span: false, do: Index.line(arg1))
  defexport(index_line(arg1, arg2), span: false, do: Index.line(arg1, arg2))
  defexport(index_tokens(arg1), span: false, do: Index.tokens(arg1))
  defexport(madeleine_cosine_distance(arg1, arg2), do: Madeleine.cosine_distance(arg1, arg2))

  defexport(madeleine_opening(arg1, arg2, arg3, arg4, arg5),
    do: Madeleine.opening(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(madeleine_query(arg1, arg2, arg3), do: Madeleine.query(arg1, arg2, arg3))
  defexport(madeleine_query(arg1, arg2, arg3, arg4), do: Madeleine.query(arg1, arg2, arg3, arg4))

  defexport(madeleine_query(arg1, arg2, arg3, arg4, arg5),
    do: Madeleine.query(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(madeleine_query(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Madeleine.query(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(madeleine_recall(arg1, arg2, arg3), do: Madeleine.recall(arg1, arg2, arg3))

  defexport(madeleine_recall(arg1, arg2, arg3, arg4),
    do: Madeleine.recall(arg1, arg2, arg3, arg4)
  )

  defexport(madeleine_recall(arg1, arg2, arg3, arg4, arg5),
    do: Madeleine.recall(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(madeleine_recall_near(arg1, arg2, arg3), do: Madeleine.recall_near(arg1, arg2, arg3))

  defexport(madeleine_recall_near(arg1, arg2, arg3, arg4),
    do: Madeleine.recall_near(arg1, arg2, arg3, arg4)
  )

  defexport(madeleine_recall_near(arg1, arg2, arg3, arg4, arg5),
    do: Madeleine.recall_near(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(madeleine_refresh(arg1, arg2), do: Madeleine.refresh(arg1, arg2))
  defexport(paragraphs_chunks(arg1, arg2), span: false, do: Paragraphs.chunks(arg1, arg2))
  defexport(paragraphs_split(arg1), span: false, do: Paragraphs.split(arg1))
  defexport(protected_recall_archive(arg1), do: ProtectedRecall.archive(arg1))

  defexport(protected_recall_local(arg1, arg2, arg3, arg4, arg5),
    do: ProtectedRecall.local(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(protected_recall_restore(arg1, arg2), do: ProtectedRecall.restore(arg1, arg2))
  defexport(ranking_pull(arg1, arg2, arg3), span: false, do: Ranking.pull(arg1, arg2, arg3))
  defexport(ranking_rank(arg1, arg2, arg3), span: false, do: Ranking.rank(arg1, arg2, arg3))

  defexport(reach_records_counts(arg1, arg2, arg3, arg4),
    do: ReachRecords.counts(arg1, arg2, arg3, arg4)
  )

  defexport(reach_records_record(arg1, arg2, arg3, arg4, arg5),
    do: ReachRecords.record(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(recall_batches_fetch(arg1, arg2), do: RecallBatches.fetch(arg1, arg2))
  defexport(recall_batches_put(arg1, arg2, arg3), do: RecallBatches.put(arg1, arg2, arg3))

  defexport(recall_history_counts(arg1, arg2, arg3, arg4),
    do: RecallHistory.counts(arg1, arg2, arg3, arg4)
  )

  defexport(recall_history_facts(arg1, arg2), do: RecallHistory.facts(arg1, arg2))

  defexport(recall_receipts_custody(arg1, arg2, arg3, arg4),
    do: RecallReceipts.custody(arg1, arg2, arg3, arg4)
  )

  defexport(record_chunks_digest(arg1), do: RecordChunks.digest(arg1))

  defexport(record_chunks_nearest(arg1, arg2, arg3, arg4),
    do: RecordChunks.nearest(arg1, arg2, arg3, arg4)
  )

  defexport(record_chunks_refresh(arg1, arg2, arg3), do: RecordChunks.refresh(arg1, arg2, arg3))

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_recall_batch_unheld,
       "a recall batch read whole could not be held, so the next turn reading it reads it afresh (kumbukumbu#252)",
       remedy: "the platform's; nothing is lost but the saving"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:common_memory_lines, "KUMBUKUMBU_COMMON_MEMORY_LINES",
       cast: :integer,
       tag: :bound,
       default: "8",
       usage: "maximum selected lines within the existing index"},
      {:common_memory_tokens, "KUMBUKUMBU_COMMON_MEMORY_TOKENS",
       cast: :integer,
       tag: :bound,
       default: "1500",
       usage: "estimated token cap within the existing index"},
      {:common_memory_relevance_threshold, "KUMBUKUMBU_COMMON_MEMORY_RELEVANCE_THRESHOLD",
       cast: :integer,
       tag: :bound,
       default: "35",
       usage: "minimum relevance as an integer percent"},
      {:record_chunk_parts, "KUMBUKUMBU_RECORD_CHUNK_PARTS",
       cast: :integer,
       default: "400",
       tag: :bound,
       usage:
         "how many chunks one record-chunk refresh embeds for a resident (kumbukumbu/retrieval#4): journal rows, scenes, positions, open letters and noun parts are taken while their chunks fit, the first always, so a backlog is worked through over several runs rather than one long one; a guess, matching the passage runs' bound"},
      {:madeleine_distance_percent, "KUMBUKUMBU_MADELEINE_DISTANCE_PERCENT",
       cast: :integer,
       default: "80",
       tag: :bound,
       usage:
         "the cosine distance, as a percentage, within which a bookmark is adjacent to a turn's words, and within which of the limits it is limit-adjacent and left alone (P2, P10); a guess, never measured on an embedding model"},
      {:madeleine_unheard_days, "KUMBUKUMBU_MADELEINE_UNHEARD_DAYS",
       cast: :integer,
       default: "14",
       tag: :bound,
       usage:
         "how long a bookmark must have been out of the index before the madeleine may surface it (P10: adjacent but unheard); a guess at when a memory has gone quiet"},
      {:madeleine_repeat_days, "KUMBUKUMBU_MADELEINE_REPEAT_DAYS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long after a recall the same bookmark is not recalled again (P10: non-repeating); a guess"}
    ]
  end
end
