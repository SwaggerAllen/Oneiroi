---
paths:
  - lib/oneiroi/kumbukumbu/sessions.ex
scope: What a session is called: its kinds, an adapter's kind, its stream, its title and whether the witness may write in it.
---

# kumbukumbu/sessions

The vocabulary every part reads to name a conversation: pure, apart from the conversation stream so the store, the events' upcaster and every subsystem can read it without reading the aggregate. Its code is the sessions module, as the file map lists.

## #1 Owns

The session kinds and the one rule for an adapter's (kumbukumbu#40), a session's stream name, the title a person reads it by, a runtime's name, and whether the witness may write in a session of a kind.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/sessions.ex` declares them: none.
