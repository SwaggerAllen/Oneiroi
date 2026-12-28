defmodule Oneiroi.Kumbukumbu.RetrievalStore do
  @moduledoc """
  The retrieval tables, their schemas and the queries over them
  (conventions §6): the retrieval uses and counts, the turns' feedback,
  the vectors, passages and record chunks, the recall batches, the
  report acts, the record edges, and the learned and cited edges with
  their generations (kumbukumbu#129, kumbukumbu#162).

  A store at the bottom of the system (`systems/kumbukumbu/retrieval-store.md`):
  every subsystem that reads or writes these tables depends on it, the
  edges' projectors among them, and it depends only on the conversation
  and memory stores, whose messages and bookmarks its reads join.
  """
  # Its schemas are exported, the namespace whole (the 12-25 ruling on
  # struct namespaces): the subsystems that read and write these tables match them by struct and query them by
  # schema in `from`, and no function can stand in for a schema in a
  # query. Its queries and helpers are not: they are the facade's.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.Error,
      Oneiroi.Kumbukumbu.MemoryStore
    ],
    exports: {:all, except: [Admission, Queries, EdgeTables]}

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :retrieval_store

  alias Oneiroi.Kumbukumbu.RetrievalStore.Admission
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Kumbukumbu.RetrievalStore.Queries

  @doc """
  The rows of an owner's query recall admits in the query
  (kumbukumbu/retrieval#5): `Admission.all/3`, bounded, none past its
  timeout (kumbukumbu/retrieval#10).
  """
  defexport(recall_admitted(base, rule, admission),
    do: Queries.admitted_bounded(fn -> Admission.all(base, rule, admission) end, rule)
  )

  defexport(recall_bookmarks_in_room(base, admission, room),
    do: Admission.bookmarks_in_room(base, admission, room)
  )

  defexport(recall_bookmark_doors(base, admission, room),
    do: Admission.bookmark_doors(base, admission, room)
  )

  defexport(bookmark_vectors_in(vector, set, model, limit, size),
    do: Queries.bookmark_vectors_in(vector, set, model, limit, size)
  )

  defexport(recall_admitted_query(base, rule, admission),
    do: Admission.admitted(base, rule, admission)
  )

  defexport(recall_count(query), do: Queries.count(query))
  defexport(recall_top(set, n), do: Queries.top(set, n))

  defexport(recall_bounded(fun, empty, what), do: Queries.bounded(fun, empty, what))
  defexport(bookmarks_of_room(base, room), do: Admission.bookmarks_of_room(base, room))
  defexport(bookmarks_beside_room(base, room), do: Admission.bookmarks_beside_room(base, room))
  defexport(bookmark_vectors_stale(model), do: Queries.bookmark_vectors_stale(model))
  defexport(vectors_gone(keep_limits), do: Queries.vectors_gone(keep_limits))
  defexport(any_bookmark?(), do: Queries.any_bookmark?())
  defexport(vector_key(kind, number), do: Queries.vector_key(kind, number))
  defexport(recall_numbers_in(set, numbers), do: Queries.numbers_in(set, numbers))
  defexport(recall_neighbours_in(set, seeds), do: Queries.neighbours_in(set, seeds))
  defexport(recall_sample(set, seed, n), do: Queries.sample(set, seed, n))

  defexport(admitted(arg1, arg2, arg3, arg4, arg5),
    test: true,
    do: Queries.admitted(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(admitted_vectors(arg1, arg2, arg3, arg4),
    do: Queries.admitted_vectors(arg1, arg2, arg3, arg4)
  )

  defexport(any_vector?(arg1), do: Queries.any_vector?(arg1))

  defexport(canceled(arg1), do: Queries.canceled(arg1))

  defexport(citation_edges_from(arg1), test: true, do: Queries.citation_edges_from(arg1))

  defexport(count_generation_4(arg1), do: Queries.count_generation_4(arg1))

  defexport(count_uses(arg1), do: Queries.count_uses(arg1))

  defexport(delete_record_chunks(arg1, arg2), do: Queries.delete_record_chunks(arg1, arg2))

  defexport(delete_vectors(arg1), do: Queries.delete_vectors(arg1))

  defexport(edge_tables_of(arg1), do: EdgeTables.of(arg1))

  defexport(edge_tables_read, do: EdgeTables.read())

  defexport(edge_tables_read_generation, do: EdgeTables.read_generation())

  defexport(edge_tables_rebuilding?, do: EdgeTables.rebuilding?())

  defexport(edge_tables_refold_swapped?, do: EdgeTables.refold_swapped?())

  defexport(edge_tables_refolding?, do: EdgeTables.refolding?())

  defexport(edges_from(arg1), test: true, do: Queries.edges_from(arg1))

  defexport(feedback_given?(arg1), do: Queries.feedback_given?(arg1))

  defexport(feedback_targets(arg1), do: Queries.feedback_targets(arg1))

  defexport(historical_receipts(arg1, arg2), do: Queries.historical_receipts(arg1, arg2))

  defexport(learned_edges(arg1), do: Queries.learned_edges(arg1))

  defexport(nearest_passages(arg1, arg2, arg3, arg4),
    do: Queries.nearest_passages(arg1, arg2, arg3, arg4)
  )

  defexport(nearest_passages(arg1, arg2, arg3, arg4, arg5),
    do: Queries.nearest_passages(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(nearest_record_chunks(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Queries.nearest_record_chunks(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(nearest_vectors(arg1, arg2, arg3), do: Queries.nearest_vectors(arg1, arg2, arg3))

  defexport(passage_bounded(arg1, arg2, arg3, arg4),
    do: Queries.passage_bounded(arg1, arg2, arg3, arg4)
  )

  defexport(passage_candidates(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Queries.passage_candidates(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(passage_candidates_query(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Queries.passage_candidates_query(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(passage_doors_statement(arg1, arg2, arg3),
    do: Queries.passage_doors_statement(arg1, arg2, arg3)
  )

  defexport(passage_edge(arg1, arg2), do: Queries.passage_edge(arg1, arg2))

  defexport(passage_index?, do: Queries.passage_index?())

  defexport(passage_index_status, do: Queries.passage_index_status())

  defexport(passage_page(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Queries.passage_page(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(passage_page(arg1, arg2, arg3, arg4, arg5, arg6, arg7),
    do: Queries.passage_page(arg1, arg2, arg3, arg4, arg5, arg6, arg7)
  )

  defexport(passaged(arg1, arg2), do: Queries.passaged(arg1, arg2))

  defexport(put_passages(arg1), do: Queries.put_passages(arg1))

  defexport(put_vectors(arg1), do: Queries.put_vectors(arg1))

  defexport(recall_inventory, do: Queries.recall_inventory())

  defexport(record_chunk_versions(arg1), do: Queries.record_chunk_versions(arg1))

  defexport(record_chunk_page(arg1, arg2, arg3, arg4, arg5),
    do: Queries.record_chunk_page(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_chunk_texts(arg1, arg2, arg3),
    do: Queries.record_chunk_texts(arg1, arg2, arg3)
  )

  defexport(record_chunks(arg1, arg2, arg3, arg4, arg5, arg6),
    test: true,
    do: Queries.record_chunks(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(record_edges(arg1), do: Queries.record_edges(arg1))
  defexport(record_edges_into(arg1), do: Queries.record_edges_into(arg1))

  defexport(replace_passages(arg1, arg2, arg3), do: Queries.replace_passages(arg1, arg2, arg3))

  defexport(replace_record_chunks(arg1, arg2, arg3),
    do: Queries.replace_record_chunks(arg1, arg2, arg3)
  )

  defexport(report_acts(arg1, arg2), do: Queries.report_acts(arg1, arg2))

  defexport(retrieval_counts, do: Queries.retrieval_counts())

  defexport(retrieval_counts(arg1), do: Queries.retrieval_counts(arg1))

  defexport(retrieval_evidence(arg1, arg2), do: Queries.retrieval_evidence(arg1, arg2))

  defexport(retrieval_residents, do: Queries.retrieval_residents())

  defexport(search_candidates(arg1, arg2, arg3), do: Queries.search_candidates(arg1, arg2, arg3))

  defexport(settled_feedback(arg1), do: Queries.settled_feedback(arg1))

  defexport(settled_feedback(arg1, arg2), do: Queries.settled_feedback(arg1, arg2))

  defexport(settled_feedbacks(arg1, arg2), do: Queries.settled_feedbacks(arg1, arg2))

  defexport(turn_learning(arg1), do: Queries.turn_learning(arg1))

  defexport(turn_learnings, do: Queries.turn_learnings())

  defexport(use_citations(arg1, arg2), do: Queries.use_citations(arg1, arg2))

  defexport(vector(arg1, arg2), do: Queries.vector(arg1, arg2))

  defexport(vector_keys, do: Queries.vector_keys())

  defexport(vectors, do: Queries.vectors())

  defexport(vectors(arg1, arg2, arg3, arg4),
    test: true,
    do: Queries.vectors(arg1, arg2, arg3, arg4)
  )

  @doc false
  # The edge projectors' pace, named by atom in their `use` (the macro modules are leaves).
  defexport(edge_tables_pace_ms, do: EdgeTables.pace_ms())

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_bookmarks_timed_out,
       "a turn's read of her bookmarks (the room's count, the index by recency, the draw, the named or the neighbours) ran past its statement timeout, so that part answered without it; the turn went on (kumbukumbu/retrieval#9)",
       remedy:
         "the platform's; read the statement's plan at her bookmarks' count, or raise APSU_NEAREST_TIMEOUT_MS if the read is slow for want of an index"},
      {:kumbukumbu_recall_admission_timed_out,
       "recall's admitted read of one kind of her records (journal rows, scenes, positions, letters, transcript turns or documents) ran past its statement timeout, so the turn recalled none of that kind; the turn went on (kumbukumbu/retrieval#10)",
       remedy:
         "the platform's; read the statement's plan for that kind at her records' count, or raise APSU_NEAREST_TIMEOUT_MS"},
      {:kumbukumbu_passages_timed_out,
       "recall's transcript read ran past its statement timeout, so the paragraph recalled without transcript passages; the turn went on (kumbukumbu#247)",
       remedy:
         "the platform's; build the passage index, or raise KUMBUKUMBU_PASSAGE_TIMEOUT_MS if the read is slow for want of it"}
    ]
  end
end
