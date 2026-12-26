defmodule Oneiroi.Kumbukumbu.Store do
  @moduledoc """
  Memory's projections and the queries over them (conventions §6): the
  sessions, the messages, the capture failures and the context
  injections. Sessions and messages are scoped both ways (spec §6.3):
  `resident_id` is the resident's and `account_id` the account party to
  the session, which for a solo session is the witness's, so the resident
  reads everything and an account reads what it was party to. After a
  custody transfer the new witness is party to nothing that came before,
  which is the export wall (spec §6.12).
  """
  # The schemas are what its siblings query and project into (apsu#94):
  # every module of the store but its queries and their helpers, which
  # are reached through this facade.
  # oneiroi:allow unwrapped_export schemas siblings name in queries; no function stands in for one
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.Error,
      Oneiroi.Kumbukumbu.Sessions
    ],
    exports: {:all, except: [Queries, EdgeTables, ContextRecord, ContextTexts]}

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :store

  alias Oneiroi.Kumbukumbu.Store.ContextRecord
  alias Oneiroi.Kumbukumbu.Store.ContextTexts
  alias Oneiroi.Kumbukumbu.Store.EdgeTables
  alias Oneiroi.Kumbukumbu.Store.Queries

  defexport(admitted(arg1, arg2, arg3, arg4, arg5),
    test: true,
    do: Queries.admitted(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(admitted_vectors(arg1, arg2, arg3, arg4),
    do: Queries.admitted_vectors(arg1, arg2, arg3, arg4)
  )

  defexport(anchor_message(arg1, arg2), do: Queries.anchor_message(arg1, arg2))
  defexport(any_vector?(arg1), do: Queries.any_vector?(arg1))
  defexport(bookmark(arg1), do: Queries.bookmark(arg1))
  defexport(bookmark_anchors(arg1), do: Queries.bookmark_anchors(arg1))
  defexport(bookmark_days(arg1, arg2, arg3), do: Queries.bookmark_days(arg1, arg2, arg3))
  defexport(bookmark_identities(arg1), do: Queries.bookmark_identities(arg1))
  defexport(bookmarks, do: Queries.bookmarks())

  defexport(bookmarks_page(arg1, arg2, arg3, arg4),
    do: Queries.bookmarks_page(arg1, arg2, arg3, arg4)
  )

  defexport(canceled(arg1), do: Queries.canceled(arg1))

  defexport(canonical_tool_uses(arg1, arg2, arg3),
    do: Queries.canonical_tool_uses(arg1, arg2, arg3)
  )

  defexport(citation_edges_from(arg1), test: true, do: Queries.citation_edges_from(arg1))
  defexport(classified_labels(arg1, arg2), do: Queries.classified_labels(arg1, arg2))
  defexport(context_record_field(arg1, arg2), span: false, do: ContextRecord.field(arg1, arg2))
  defexport(context_record_hash(arg1), span: false, do: ContextRecord.hash(arg1))
  defexport(context_record_injection(arg1), span: false, do: ContextRecord.injection(arg1))
  defexport(context_record_run_digests(arg1), span: false, do: ContextRecord.run_digests(arg1))
  defexport(context_record_strip(arg1), span: false, do: ContextRecord.strip(arg1))
  defexport(context_record_texts(arg1), span: false, do: ContextRecord.texts(arg1))
  defexport(context_record_upcast(arg1), span: false, do: ContextRecord.upcast(arg1))
  defexport(context_session(arg1), do: Queries.context_session(arg1))
  defexport(context_texts_export(arg1, arg2), do: ContextTexts.export(arg1, arg2))
  defexport(context_texts_fetch(arg1, arg2, arg3), do: ContextTexts.fetch(arg1, arg2, arg3))

  defexport(context_texts_insert(arg1, arg2, arg3, arg4),
    do: ContextTexts.insert(arg1, arg2, arg3, arg4)
  )

  defexport(context_texts_retrieval_run(arg1, arg2, arg3),
    do: ContextTexts.retrieval_run(arg1, arg2, arg3)
  )

  defexport(context_texts_verify(arg1, arg2), do: ContextTexts.verify(arg1, arg2))

  defexport(context_texts_write_before_append(arg1, arg2, arg3, arg4),
    do: ContextTexts.write_before_append(arg1, arg2, arg3, arg4)
  )

  defexport(count_before(arg1, arg2), do: Queries.count_before(arg1, arg2))
  defexport(count_generation_4(arg1), do: Queries.count_generation_4(arg1))
  defexport(count_uses(arg1), do: Queries.count_uses(arg1))
  defexport(covered_terms(arg1, arg2), do: Queries.covered_terms(arg1, arg2))
  defexport(day_sessions(arg1, arg2), do: Queries.day_sessions(arg1, arg2))
  defexport(day_tag_points(arg1, arg2), do: Queries.day_tag_points(arg1, arg2))
  defexport(delete_record_chunks(arg1, arg2), do: Queries.delete_record_chunks(arg1, arg2))
  defexport(delete_vectors(arg1), do: Queries.delete_vectors(arg1))

  defexport(delivered_feedback_outputs(arg1, arg2),
    do: Queries.delivered_feedback_outputs(arg1, arg2)
  )

  defexport(derived_labels(arg1, arg2), do: Queries.derived_labels(arg1, arg2))
  defexport(domain_pairs, do: Queries.domain_pairs())
  defexport(drew_on(arg1), do: Queries.drew_on(arg1))
  defexport(drew_on(arg1, arg2), do: Queries.drew_on(arg1, arg2))
  defexport(edge_tables_of(arg1), do: EdgeTables.of(arg1))
  defexport(edge_tables_read, do: EdgeTables.read())
  defexport(edge_tables_read_generation, do: EdgeTables.read_generation())
  defexport(edge_tables_rebuilding?, do: EdgeTables.rebuilding?())
  defexport(edge_tables_refold_swapped?, do: EdgeTables.refold_swapped?())
  defexport(edge_tables_refolding?, do: EdgeTables.refolding?())
  defexport(edges_from(arg1), test: true, do: Queries.edges_from(arg1))
  defexport(failure(arg1, arg2), do: Queries.failure(arg1, arg2))
  defexport(failure_sealed?(arg1), do: Queries.failure_sealed?(arg1))
  defexport(feedback_given?(arg1), do: Queries.feedback_given?(arg1))
  defexport(feedback_targets(arg1), do: Queries.feedback_targets(arg1))
  defexport(fingerprints(arg1), do: Queries.fingerprints(arg1))
  defexport(first_main(arg1), do: Queries.first_main(arg1))
  defexport(historical_receipts(arg1, arg2), do: Queries.historical_receipts(arg1, arg2))
  defexport(house_letter(arg1, arg2), do: Queries.house_letter(arg1, arg2))
  defexport(house_letter_turns(arg1, arg2), do: Queries.house_letter_turns(arg1, arg2))
  defexport(house_letters(arg1), do: Queries.house_letters(arg1))
  defexport(house_letters_numbered(arg1, arg2), do: Queries.house_letters_numbered(arg1, arg2))
  defexport(house_letters_to(arg1), test: true, do: Queries.house_letters_to(arg1))
  defexport(injections(arg1), do: Queries.injections(arg1))
  defexport(latest_messages(arg1, arg2), do: Queries.latest_messages(arg1, arg2))
  defexport(learned_edges(arg1), do: Queries.learned_edges(arg1))
  defexport(letter?(arg1), do: Queries.letter?(arg1))
  defexport(letter_envelopes(arg1), do: Queries.letter_envelopes(arg1))
  defexport(locked_keys, do: Queries.locked_keys())
  defexport(mark_embedded(arg1, arg2, arg3), do: Queries.mark_embedded(arg1, arg2, arg3))
  defexport(max_bookmark_number(arg1), do: Queries.max_bookmark_number(arg1))
  defexport(message?(arg1, arg2, arg3), do: Queries.message?(arg1, arg2, arg3))
  defexport(message_count(arg1), do: Queries.message_count(arg1))

  defexport(message_days(arg1, arg2, arg3, arg4, arg5),
    do: Queries.message_days(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(messages(arg1), do: Queries.messages(arg1))
  defexport(messages_after(arg1, arg2), do: Queries.messages_after(arg1, arg2))
  defexport(messages_after(arg1, arg2, arg3), do: Queries.messages_after(arg1, arg2, arg3))

  defexport(messages_after(arg1, arg2, arg3, arg4),
    do: Queries.messages_after(arg1, arg2, arg3, arg4)
  )

  defexport(messages_between(arg1, arg2), do: Queries.messages_between(arg1, arg2))
  defexport(messages_page(arg1, arg2, arg3), do: Queries.messages_page(arg1, arg2, arg3))
  defexport(messages_range(arg1, arg2, arg3), do: Queries.messages_range(arg1, arg2, arg3))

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
  defexport(open_failures, do: Queries.open_failures())
  defexport(open_proposals, do: Queries.open_proposals())
  defexport(open_since(arg1, arg2, arg3), do: Queries.open_since(arg1, arg2, arg3))
  defexport(open_turn(arg1), do: Queries.open_turn(arg1))
  defexport(open_turns(arg1), do: Queries.open_turns(arg1))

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

  defexport(passaged(arg1, arg2), do: Queries.passaged(arg1, arg2))
  defexport(pinned_bookmarks, do: Queries.pinned_bookmarks())
  defexport(proposals_in(arg1), do: Queries.proposals_in(arg1))
  defexport(put_passages(arg1), do: Queries.put_passages(arg1))
  defexport(put_vectors(arg1), do: Queries.put_vectors(arg1))
  defexport(reach_turn_identities(arg1), do: Queries.reach_turn_identities(arg1))
  defexport(reacts, do: Queries.reacts())
  defexport(reacts(arg1), do: Queries.reacts(arg1))

  defexport(readable_citation_bookmarks(arg1, arg2),
    do: Queries.readable_citation_bookmarks(arg1, arg2)
  )

  defexport(recall_inventory, do: Queries.recall_inventory())
  defexport(recall_labels(arg1), do: Queries.recall_labels(arg1))
  defexport(recent_domains(arg1, arg2), do: Queries.recent_domains(arg1, arg2))
  defexport(recent_messages(arg1, arg2), do: Queries.recent_messages(arg1, arg2))
  defexport(record_chunk_versions(arg1), do: Queries.record_chunk_versions(arg1))

  defexport(record_chunks(arg1, arg2, arg3, arg4, arg5, arg6),
    test: true,
    do: Queries.record_chunks(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(record_edges(arg1), do: Queries.record_edges(arg1))
  defexport(record_proposals, do: Queries.record_proposals())
  defexport(replace_passages(arg1, arg2, arg3), do: Queries.replace_passages(arg1, arg2, arg3))

  defexport(replace_record_chunks(arg1, arg2, arg3),
    do: Queries.replace_record_chunks(arg1, arg2, arg3)
  )

  defexport(report_acts(arg1, arg2), do: Queries.report_acts(arg1, arg2))
  defexport(retrieval_counts, do: Queries.retrieval_counts())
  defexport(retrieval_counts(arg1), do: Queries.retrieval_counts(arg1))
  defexport(retrieval_evidence(arg1, arg2), do: Queries.retrieval_evidence(arg1, arg2))
  defexport(retrieval_residents, do: Queries.retrieval_residents())
  defexport(retrieval_run(arg1, arg2), do: Queries.retrieval_run(arg1, arg2))
  defexport(revisions, do: Queries.revisions())
  defexport(revisions_of(arg1, arg2), do: Queries.revisions_of(arg1, arg2))
  defexport(runtime_attached?(arg1, arg2), do: Queries.runtime_attached?(arg1, arg2))
  defexport(said_after(arg1, arg2), do: Queries.said_after(arg1, arg2))
  defexport(scene_bounds(arg1, arg2), do: Queries.scene_bounds(arg1, arg2))
  defexport(scene_labels(arg1, arg2), do: Queries.scene_labels(arg1, arg2))
  defexport(sealed_context_refs(arg1, arg2), do: Queries.sealed_context_refs(arg1, arg2))
  defexport(search(arg1, arg2), do: Queries.search(arg1, arg2))
  defexport(search(arg1, arg2, arg3), do: Queries.search(arg1, arg2, arg3))
  defexport(search_candidates(arg1, arg2, arg3), do: Queries.search_candidates(arg1, arg2, arg3))
  defexport(search_page(arg1, arg2, arg3), do: Queries.search_page(arg1, arg2, arg3))
  defexport(search_unsealed(arg1, arg2), do: Queries.search_unsealed(arg1, arg2))
  defexport(search_words(arg1, arg2, arg3), do: Queries.search_words(arg1, arg2, arg3))
  defexport(session(arg1), do: Queries.session(arg1))

  defexport(session_days(arg1, arg2, arg3, arg4),
    do: Queries.session_days(arg1, arg2, arg3, arg4)
  )

  defexport(sessions, do: Queries.sessions())
  defexport(settled_feedback(arg1), do: Queries.settled_feedback(arg1))
  defexport(settled_feedback(arg1, arg2), do: Queries.settled_feedback(arg1, arg2))
  defexport(settled_feedbacks(arg1, arg2), do: Queries.settled_feedbacks(arg1, arg2))
  defexport(shown(arg1), do: Queries.shown(arg1))
  defexport(surface_injections(arg1, arg2), do: Queries.surface_injections(arg1, arg2))
  defexport(tag_points_of(arg1, arg2, arg3), do: Queries.tag_points_of(arg1, arg2, arg3))
  defexport(tagged(arg1), do: Queries.tagged(arg1))
  defexport(taggings(arg1, arg2), do: Queries.taggings(arg1, arg2))
  defexport(tags, do: Queries.tags())
  defexport(target_turns(arg1, arg2), do: Queries.target_turns(arg1, arg2))
  defexport(target_turns_query(arg1, arg2), do: Queries.target_turns_query(arg1, arg2))
  defexport(thread_replies(arg1, arg2), do: Queries.thread_replies(arg1, arg2))
  defexport(timeline_anchors, do: Queries.timeline_anchors())

  defexport(timeline_bookmarks(arg1, arg2, arg3),
    do: Queries.timeline_bookmarks(arg1, arg2, arg3)
  )

  defexport(tool_call_counts(arg1, arg2, arg3), do: Queries.tool_call_counts(arg1, arg2, arg3))
  defexport(tool_calls_after(arg1, arg2, arg3), do: Queries.tool_calls_after(arg1, arg2, arg3))
  defexport(tool_rows(arg1, arg2), do: Queries.tool_rows(arg1, arg2))
  defexport(tool_uses(arg1, arg2, arg3), do: Queries.tool_uses(arg1, arg2, arg3))
  defexport(turn_exists?(arg1, arg2), do: Queries.turn_exists?(arg1, arg2))
  defexport(turn_learning(arg1), do: Queries.turn_learning(arg1))
  defexport(turn_learnings, do: Queries.turn_learnings())
  defexport(turn_messages(arg1), do: Queries.turn_messages(arg1))
  defexport(turn_of_sequence(arg1, arg2), do: Queries.turn_of_sequence(arg1, arg2))
  defexport(turn_place(arg1, arg2), do: Queries.turn_place(arg1, arg2))
  defexport(turn_sealed?(arg1), do: Queries.turn_sealed?(arg1))
  defexport(turn_sealed?(arg1, arg2), do: Queries.turn_sealed?(arg1, arg2))
  defexport(turns_since(arg1, arg2), do: Queries.turns_since(arg1, arg2))
  defexport(unembedded_messages(arg1, arg2), do: Queries.unembedded_messages(arg1, arg2))
  defexport(use_citations(arg1, arg2), do: Queries.use_citations(arg1, arg2))
  defexport(vector(arg1, arg2), do: Queries.vector(arg1, arg2))
  defexport(vector_keys, do: Queries.vector_keys())
  defexport(vectors, do: Queries.vectors())

  defexport(vectors(arg1, arg2, arg3, arg4),
    test: true,
    do: Queries.vectors(arg1, arg2, arg3, arg4)
  )

  defexport(within(arg1, arg2), do: Queries.within(arg1, arg2))

  @doc false
  # The edge projectors' pace, named by atom in their `use` (the macro modules are leaves).
  defexport(edge_tables_pace_ms, do: EdgeTables.pace_ms())

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_passages_timed_out,
       "recall's transcript read ran past its statement timeout, so the paragraph recalled without transcript passages; the turn went on (kumbukumbu#247)",
       remedy:
         "the platform's; build the passage index, or raise KUMBUKUMBU_PASSAGE_TIMEOUT_MS if the read is slow for want of it"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:edges_rebuild, "KUMBUKUMBU_EDGES_REBUILD",
       cast: &__MODULE__.cast_edges_rebuild/1,
       default: "off",
       usage:
         "the edges' rebuild from the log's first event (kumbukumbu#129): off starts no subscription (the default, so a deploy does nothing); on runs kumbukumbu_edges_3 into its own tables while the readers keep kumbukumbu_edges_2's; swapped keeps it running and moves the readers to its tables, set once GET /v1/ops/subscriptions shows it caught up, and set back to on to undo"},
      {:edges_rebuild_pace_ms, "KUMBUKUMBU_EDGES_REBUILD_PACE_MS",
       cast: :integer,
       default: "10",
       tag: :bound,
       usage:
         "how long the edges' rebuild pauses after each event it folds, in milliseconds (kumbukumbu#129), so its replay from the origin does not take the database from the live platform; 0 for none once it has caught up; a guess"},
      # The cutover refold (kumbukumbu#162): off until the operator starts
      # it, as the rebuild above.
      {:edges_refold, "KUMBUKUMBU_EDGES_REFOLD",
       cast: &__MODULE__.cast_edges_rebuild/1,
       default: "off",
       usage:
         "the cutover refold of the learned connections from the recorded feedback (kumbukumbu#162): off starts no subscription (the default, so a deploy does nothing); on runs kumbukumbu_edges_4 from the log's first event into its own tables while the ranking keeps reading the stored weights it read before; swapped keeps it running and moves the ranking's learned weights to its table, set once GET /v1/ops/subscriptions shows it caught up, and set back to on to undo"}
    ]
  end

  @doc false
  def cast_edges_rebuild("off"), do: {:ok, :off}
  def cast_edges_rebuild("on"), do: {:ok, :on}
  def cast_edges_rebuild("swapped"), do: {:ok, :swapped}

  def cast_edges_rebuild(other) do
    # oneiroi:allow error_site: a config cast's contract is {:error, report_line}, printed at boot (Oneiroi.Config)
    {:error, "is #{inspect(other)}, expected off, on or swapped"}
  end
end
