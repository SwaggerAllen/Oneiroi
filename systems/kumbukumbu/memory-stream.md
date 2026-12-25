---
paths:
  - lib/oneiroi/kumbukumbu/memory_stream.ex
  - lib/oneiroi/kumbukumbu/memory_stream/commands.ex
  - lib/oneiroi/kumbukumbu/memory_stream/router.ex
scope: The memory stream: its aggregate, commands and router.
---

# kumbukumbu/memory-stream

One memory stream per resident, `memory-<resident_id>`, deciding on bookmarks, tags, revisions, letters, wakes and coder slots. Its code is the aggregate, its commands and its router, as the file map lists.

## #1 Owns

The memory aggregate and its state, and the commands its siblings dispatch through its facade.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/memory_stream.ex` declares them: kumbukumbu/edges, kumbukumbu/error, kumbukumbu/events.
