---
paths:
  - lib/oneiroi/seshat/kinds.ex
  - lib/oneiroi/seshat/kinds/**
scope: The kinds registry: the built-in document kinds and her own, each kind's folder, writer, citing and approval, as every subsystem reads them.
---

# seshat/kinds

The kinds registry as every part of the library reads it: the built-in kinds and the ones she declares, each one's folder, who writes it, whether it cites and whether it needs approval. Its code is `lib/oneiroi/seshat/kinds.ex` and `lib/oneiroi/seshat/kinds/`; the kinds' stream and projection stay the library's.

## #1 Owns

The registry's reads and its normalizing of a kind's descriptor. Her kinds' events and projection are seshat/library's.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/kinds.ex` declares them: seshat, seshat/tables.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade.
