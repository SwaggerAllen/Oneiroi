---
paths:
  - lib/oneiroi/kumbukumbu/events.ex
  - lib/oneiroi/kumbukumbu/events/memory.ex
scope: The conversation and memory streams' events, their upcasters and the append hooks they write through.
---

# kumbukumbu/events

Both streams' event contracts: what other systems subscribe to and match, with names that are the stored types. Its code is the two event files, as the file map lists.

## #1 Owns

Every event of the conversation stream and the memory stream, each version's upcaster, and the hooks that store a context's words beside its event.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/events.ex` declares them: kumbukumbu/conversation-store, kumbukumbu/sessions.
