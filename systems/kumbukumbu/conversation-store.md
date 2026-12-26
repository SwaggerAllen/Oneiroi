---
paths:
  - lib/oneiroi/kumbukumbu/conversation_store.ex
  - lib/oneiroi/kumbukumbu/conversation_store/queries.ex
  - lib/oneiroi/kumbukumbu/conversation_store/conversation.ex
  - lib/oneiroi/kumbukumbu/conversation_store/tool_call.ex
  - lib/oneiroi/kumbukumbu/conversation_store/coder_slot.ex
  - lib/oneiroi/kumbukumbu/conversation_store/context_record.ex
  - lib/oneiroi/kumbukumbu/conversation_store/context_texts.ex
scope: The conversation tables' schemas and queries, at the bottom of the system.
---

# kumbukumbu/conversation-store

The schemas of the conversation tables and the queries over them, entered through the store's facade, so every subsystem that reads a session, a message, a turn or a coder's records depends on this store and not on the subsystem whose behaviour writes them. Its code is the store's facade, its queries, the conversation, tool-call and coder-slot schemas, and the context records and texts, as the file map lists.

## #1 Owns

The tables of kumbukumbu/conversations (the sessions, messages, turns, capture failures, context injections and texts, turn surfaces, reach evidence, thread replies and tool calls) and of kumbukumbu/coders (the delegations, attempts, settlements, wakes and the coder slot): their schemas, exported to the subsystems, which query and project into them, and the queries over them, scoped as the tables are; a context record's shape and the context texts it stores once per resident by digest (kumbukumbu#174, kumbukumbu#177). What the tables record and when is the behaviour of the subsystem named for each; this store holds no rule of its own beyond their scoping. It depends on no subsystem that reads its tables.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/conversation_store.ex` declares them: kumbukumbu/sessions.
