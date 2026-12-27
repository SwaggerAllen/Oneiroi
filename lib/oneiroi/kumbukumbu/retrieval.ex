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
      Oneiroi.Kumbukumbu.Domains,
      Oneiroi.Kumbukumbu.Edges,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.RetrievalStore,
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

  defexport(common_recall_admit(arg1, arg2, arg3), do: CommonRecall.admit(arg1, arg2, arg3))
  defexport(common_recall_admits_kind?(arg1), span: false, do: CommonRecall.admits_kind?(arg1))
  defexport(common_recall_chunked_kinds, span: false, do: CommonRecall.chunked_kinds())
  defexport(common_recall_noun_part_kinds, span: false, do: CommonRecall.noun_part_kinds())
  defexport(common_recall_separate_folders, span: false, do: CommonRecall.separate_folders())

  defexport(common_recall_bookmarks(arg1, arg2, arg3, arg4),
    do: CommonRecall.bookmarks(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_bookmark_draw(arg1, arg2, arg3, arg4, arg5),
    do: CommonRecall.bookmark_draw(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(common_recall_admit(arg1, arg2, arg3, arg4),
    do: CommonRecall.admit(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_bounded_passages(arg1, arg2, arg3),
    do: CommonRecall.bounded_passages(arg1, arg2, arg3)
  )

  defexport(common_recall_connect_read(arg1, arg2, arg3, arg4),
    do: CommonRecall.connect_read(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_admission(arg1, arg2, arg3),
    do: CommonRecall.admission(arg1, arg2, arg3)
  )

  defexport(common_recall_admitted(arg1, arg2, arg3, arg4),
    do: CommonRecall.admitted(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4, arg5, arg6),
    do: CommonRecall.passage_page(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(common_recall_turns_query(arg1, arg2, arg3),
    do: CommonRecall.turns_query(arg1, arg2, arg3)
  )

  defexport(common_recall_edge_starts(arg1, arg2, arg3),
    do: CommonRecall.edge_starts(arg1, arg2, arg3)
  )

  defexport(common_recall_edges(arg1, arg2), do: CommonRecall.edges(arg1, arg2))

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

  defexport(common_recall_permitted?(arg1, arg2, arg3),
    span: false,
    do: CommonRecall.permitted?(arg1, arg2, arg3)
  )

  defexport(common_recall_permitted_keys(arg1, arg2, arg3),
    span: false,
    do: CommonRecall.permitted_keys(arg1, arg2, arg3)
  )

  defexport(common_recall_prepare(arg1, arg2, arg3, arg4),
    do: CommonRecall.prepare(arg1, arg2, arg3, arg4)
  )

  defexport(common_recall_route_endpoints(arg1), do: CommonRecall.route_endpoints(arg1))

  defexport(common_recall_routes_allowed?(arg1, arg2, arg3),
    do: CommonRecall.routes_allowed?(arg1, arg2, arg3)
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

  defexport(index_build(arg1, arg2, arg3, arg4),
    span: false,
    do: Index.build(arg1, arg2, arg3, arg4)
  )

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

  defexport(record_chunks_page(arg1, arg2, arg3, arg4),
    do: RecordChunks.page(arg1, arg2, arg3, arg4)
  )

  defexport(record_chunks_texts(arg1, arg2), do: RecordChunks.texts(arg1, arg2))

  defexport(record_chunks_refresh(arg1, arg2, arg3), do: RecordChunks.refresh(arg1, arg2, arg3))

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_recall_batch_unheld,
       "a recall batch read whole could not be held, so the next turn reading it reads it afresh (kumbukumbu#252)",
       remedy: "the platform's; nothing is lost but the saving"},
      {:kumbukumbu_embedding_mismatch,
       "the provider answered vectors that do not fit the texts sent: another count, or another width",
       remedy:
         "the embedding model and KUMBUKUMBU_EMBEDDING_WIDTH disagree; the refresh changed nothing and runs again on the next turn"},
      {:kumbukumbu_recall_batch_failed,
       "one batch of a turn's recall ran past KUMBUKUMBU_RECALL_BATCH_MS or lost its connection, so its paragraphs recalled nothing this turn, said so in the turn's record; every other batch and the turn went on (kumbukumbu#251)",
       remedy:
         "the platform's; the next turn reads the batch afresh. Raise KUMBUKUMBU_RECALL_BATCH_MS if batches are slow for want of an index"}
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
       default: "6",
       usage:
         "K: how many anchors default context's splat places, the most selected lines within the existing index (kumbukumbu/retrieval#11, #12); a guess"},
      {:common_memory_tokens, "KUMBUKUMBU_COMMON_MEMORY_TOKENS",
       cast: :integer,
       tag: :bound,
       default: "1100",
       usage:
         "the anchors' estimated token cap within the existing index (kumbukumbu/retrieval#11, #12); a guess"},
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
         "how long after a recall the same bookmark is not recalled again (P10: non-repeating); a guess"},
      {:index_tokens, "KUMBUKUMBU_INDEX_TOKENS",
       cast: :integer,
       default: "1500",
       tag: :bound,
       usage:
         "the token budget the bookmark index is built under every turn (F7); the plan's guess, never measured against a model's attention"},
      # Ranked memory (kumbukumbu#46, design/memory-weighting.md): every
      # number below is a guess, read against the before
      # (design/memory-weighting-baseline.md) and moved only by the two of
      # them.
      {:index_lines, "KUMBUKUMBU_INDEX_LINES",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many bookmarks the ranked index returns a turn by rank, within its token budget; the exploration's draws are its own (brain#68); a guess"},
      {:explore_lines, "KUMBUKUMBU_EXPLORE_LINES",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many bookmarks the exploration plugin draws at random from outside the ranked set, fresh each turn (F11's share, against character metastasising and for spontaneity; its own slot since brain#68); a guess"},
      {:explore_tokens, "KUMBUKUMBU_EXPLORE_TOKENS",
       cast: :integer,
       default: "300",
       tag: :bound,
       usage:
         "the token budget the exploration's draws are listed under, apart from the index's (brain#68); a guess"},
      {:recency_considered, "KUMBUKUMBU_RECENCY_CONSIDERED",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "how many of the room's bookmarks the index by recency reads, by weight and then newest, to build within its token budget (kumbukumbu/retrieval#7): its near-misses are the ones of them it did not take, the rest only counted; 200 lines of eight tokens, the shortest a line is, outlast the 1,500-token budget"},
      {:index_considered, "KUMBUKUMBU_INDEX_CONSIDERED",
       cast: :integer,
       default: "40",
       tag: :bound,
       usage: "how many bookmarks nearest the turn's words the memory agent weighs (C); a guess"},
      {:passage_overfetch, "KUMBUKUMBU_PASSAGE_OVERFETCH",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "how many of her nearest passages a page of recall's transcript read takes for each one it may answer, before the doors (kumbukumbu#247); a guess"},
      {:passage_pages, "KUMBUKUMBU_PASSAGE_PAGES",
       cast: :integer,
       default: "5",
       tag: :bound,
       usage:
         "the most pages one paragraph's transcript read takes while the doors and the room turn its passages away (kumbukumbu#247); a guess"},
      {:passage_timeout_ms, "KUMBUKUMBU_PASSAGE_TIMEOUT_MS",
       cast: :integer,
       default: "4000",
       tag: :bound,
       usage:
         "the statement timeout of one paragraph's transcript read in milliseconds; past it the turn recalls without transcript passages (kumbukumbu#247)"},
      {:recall_budget_ms, "KUMBUKUMBU_RECALL_BUDGET_MS",
       cast: :integer,
       default: "10000",
       tag: :bound,
       usage:
         "how long one turn's recall reads may take in milliseconds before its remaining paragraphs query nothing further, marked budget exhausted (kumbukumbu#249); a guess"},
      {:recall_chunk_pages, "KUMBUKUMBU_RECALL_CHUNK_PAGES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "the most pages one paragraph's record chunk read and its document chunk read each take while admission turns their chunks away (kumbukumbu/retrieval#6); a page is KUMBUKUMBU_PASSAGE_OVERFETCH times KUMBUKUMBU_INDEX_CONSIDERED chunks; a guess"},
      {:recall_batch_ms, "KUMBUKUMBU_RECALL_BATCH_MS",
       cast: :integer,
       default: "15000",
       tag: :bound,
       usage:
         "how long each transaction of one recall batch (a recall text's part: the task's own words, or one review's round) may hold its connection in milliseconds; past it that batch alone recalls nothing, said so, and the turn goes on (kumbukumbu#251); the pool's own checkout, made the batch's"},
      {:record_chunks_enabled, "KUMBUKUMBU_RECORD_CHUNKS_ENABLED",
       cast: :boolean,
       default: "true",
       usage:
         "whether the record-chunk worker runs at all (kumbukumbu/retrieval#4): true or false. False stops its ten-minute tick from queuing a pass and makes a pass already queued end without reading, for an operator to stop its load without a deploy; the chunks already written still answer"},
      {:embedding_model, "KUMBUKUMBU_EMBEDDING_MODEL",
       default: "openai/text-embedding-3-small",
       usage:
         "the embedding model the madeleine's vectors come from (spec §6.3, P10), pinned platform-wide with the library's and one model with it in every build so far; a change re-embeds every row on the next refresh"},
      {:embedding_width, "KUMBUKUMBU_EMBEDDING_WIDTH",
       cast: :integer,
       default: "1536",
       tag: :bound,
       usage:
         "the width of the madeleine's vectors, the library's 1,536; the column is declared at this width, so a model answering another width fails the refresh rather than the table"}
    ]
  end
end
