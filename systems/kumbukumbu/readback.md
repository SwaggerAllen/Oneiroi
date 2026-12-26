---
paths:
  - lib/oneiroi/kumbukumbu/readback.ex
  - lib/oneiroi/kumbukumbu/readback/service.ex
scope: Readback of traversal runs and a turn's inputs for the witness and the brain.
---

# kumbukumbu/readback

What the witness and the brain read back of a turn: its traversal runs and its inputs. Its code is the readback facade and its service, as the file map lists.

## #1 Owns

The witness's view of a turn's runs (kumbukumbu#152, kumbukumbu#155) and a turn's inputs and document as the brain reads them back.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/readback.ex` declares them: kumbukumbu/conversation-store, kumbukumbu/conversations, kumbukumbu/domains, kumbukumbu/error, kumbukumbu/memory, kumbukumbu/memory-store, kumbukumbu/traversal.
