defmodule Oneiroi.Kumbukumbu.ConversationStore do
  @moduledoc """
  The conversation tables, their schemas and the queries over them
  (conventions §6): the sessions, the messages, the turns, the capture
  failures, the context injections and texts, the tool calls, and the
  coders' delegations, attempts, settlements, wakes and slots. Sessions
  and messages are scoped both ways (spec §6.3): `resident_id` is the
  resident's and `account_id` the account party to the session, which
  for a solo session is the witness's, so the resident reads everything
  and an account reads what it was party to. After a custody transfer the
  new witness is party to nothing that came before, which is the export
  wall (spec §6.12).

  A store at the bottom of the system (`systems/kumbukumbu/conversation-store.md`):
  every subsystem that reads these tables depends on it, and it depends
  on no subsystem that reads them.
  """
  # Its schemas are exported, the namespace whole (the 12-25 ruling on
  # struct namespaces): the subsystems that read these tables match them by struct and query them by
  # schema in `from`, and no function can stand in for a schema in a
  # query. Its queries and helpers are not: they are the facade's.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary,
    deps: [Oneiroi.Kumbukumbu.Sessions],
    exports: {:all, except: [Queries, ContextRecord, ContextTexts]}

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :conversation_store

  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextTexts
  alias Oneiroi.Kumbukumbu.ConversationStore.Queries

  defexport(anchor_message(arg1, arg2), do: Queries.anchor_message(arg1, arg2))

  defexport(canonical_tool_uses(arg1, arg2, arg3),
    do: Queries.canonical_tool_uses(arg1, arg2, arg3)
  )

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

  defexport(covered_terms(arg1, arg2), do: Queries.covered_terms(arg1, arg2))

  defexport(day_sessions(arg1, arg2), do: Queries.day_sessions(arg1, arg2))

  defexport(day_tag_points(arg1, arg2), do: Queries.day_tag_points(arg1, arg2))

  defexport(domain_pairs, do: Queries.domain_pairs())

  defexport(drew_on(arg1), do: Queries.drew_on(arg1))

  defexport(drew_on(arg1, arg2), do: Queries.drew_on(arg1, arg2))

  defexport(failure(arg1, arg2), do: Queries.failure(arg1, arg2))

  defexport(failure_sealed?(arg1), do: Queries.failure_sealed?(arg1))

  defexport(fingerprints(arg1), do: Queries.fingerprints(arg1))

  defexport(first_main(arg1), do: Queries.first_main(arg1))

  defexport(injections(arg1), do: Queries.injections(arg1))

  defexport(latest_messages(arg1, arg2), do: Queries.latest_messages(arg1, arg2))

  defexport(locked_keys, do: Queries.locked_keys())

  defexport(mark_embedded(arg1, arg2, arg3), do: Queries.mark_embedded(arg1, arg2, arg3))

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

  defexport(open_failures, do: Queries.open_failures())

  defexport(open_since(arg1, arg2, arg3), do: Queries.open_since(arg1, arg2, arg3))

  defexport(open_turn(arg1), do: Queries.open_turn(arg1))

  defexport(open_turns(arg1), do: Queries.open_turns(arg1))

  defexport(reach_turn_identities(arg1), do: Queries.reach_turn_identities(arg1))

  defexport(recall_labels(arg1), do: Queries.recall_labels(arg1))

  defexport(recent_domains(arg1, arg2), do: Queries.recent_domains(arg1, arg2))

  defexport(recent_messages(arg1, arg2), do: Queries.recent_messages(arg1, arg2))

  defexport(retrieval_run(arg1, arg2), do: Queries.retrieval_run(arg1, arg2))

  defexport(runtime_attached?(arg1, arg2), do: Queries.runtime_attached?(arg1, arg2))

  defexport(said_after(arg1, arg2), do: Queries.said_after(arg1, arg2))

  defexport(scene_bounds(arg1, arg2), do: Queries.scene_bounds(arg1, arg2))

  defexport(scene_labels(arg1, arg2), do: Queries.scene_labels(arg1, arg2))

  defexport(sealed_context_refs(arg1, arg2), do: Queries.sealed_context_refs(arg1, arg2))

  defexport(search(arg1, arg2), do: Queries.search(arg1, arg2))

  defexport(search(arg1, arg2, arg3), do: Queries.search(arg1, arg2, arg3))

  defexport(search_page(arg1, arg2, arg3), do: Queries.search_page(arg1, arg2, arg3))

  defexport(search_unsealed(arg1, arg2), do: Queries.search_unsealed(arg1, arg2))

  defexport(search_words(arg1, arg2, arg3), do: Queries.search_words(arg1, arg2, arg3))

  defexport(session(arg1), do: Queries.session(arg1))

  defexport(session_days(arg1, arg2, arg3, arg4),
    do: Queries.session_days(arg1, arg2, arg3, arg4)
  )

  defexport(sessions, do: Queries.sessions())

  defexport(shown(arg1), do: Queries.shown(arg1))

  defexport(surface_injections(arg1, arg2), do: Queries.surface_injections(arg1, arg2))

  defexport(tag_points_of(arg1, arg2, arg3), do: Queries.tag_points_of(arg1, arg2, arg3))

  defexport(target_turns(arg1, arg2), do: Queries.target_turns(arg1, arg2))

  defexport(target_turns_query(arg1, arg2), do: Queries.target_turns_query(arg1, arg2))

  defexport(recall_turns(arg1, arg2, arg3), do: Queries.recall_turns(arg1, arg2, arg3))

  defexport(thread_replies(arg1, arg2), do: Queries.thread_replies(arg1, arg2))

  defexport(tool_call_counts(arg1, arg2, arg3), do: Queries.tool_call_counts(arg1, arg2, arg3))

  defexport(tool_calls_after(arg1, arg2, arg3), do: Queries.tool_calls_after(arg1, arg2, arg3))

  defexport(tool_rows(arg1, arg2), do: Queries.tool_rows(arg1, arg2))

  defexport(tool_uses(arg1, arg2, arg3), do: Queries.tool_uses(arg1, arg2, arg3))

  defexport(turn_exists?(arg1, arg2), do: Queries.turn_exists?(arg1, arg2))

  defexport(turn_messages(arg1), do: Queries.turn_messages(arg1))

  defexport(turn_of_sequence(arg1, arg2), do: Queries.turn_of_sequence(arg1, arg2))

  defexport(turn_place(arg1, arg2), do: Queries.turn_place(arg1, arg2))

  defexport(turn_sealed?(arg1), do: Queries.turn_sealed?(arg1))

  defexport(turn_sealed?(arg1, arg2), do: Queries.turn_sealed?(arg1, arg2))

  defexport(turns_since(arg1, arg2), do: Queries.turns_since(arg1, arg2))

  defexport(unembedded_messages(arg1, arg2), do: Queries.unembedded_messages(arg1, arg2))

  defexport(within(arg1, arg2), do: Queries.within(arg1, arg2))
end
