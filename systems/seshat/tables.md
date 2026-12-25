---
paths:
  - lib/oneiroi/seshat/tables.ex
  - lib/oneiroi/seshat/tables/**
scope: The queries over the library's rows that more than one subsystem reads: documents, versions, chunks, journal rows and scenes, by resident and by path.
---

# seshat/tables

The library's tables as more than one subsystem reads them: the shared queries over the rows the subsystems' projectors write, behind one facade. Its code is `lib/oneiroi/seshat/tables.ex` and `lib/oneiroi/seshat/tables/`; the rows' schemas are the parent's (`Oneiroi.Seshat.Store`).

## #1 Owns

No rows of its own: each table it reads is the projector's that writes it. It owns the shared reads over them.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/tables.ex` declares them: seshat.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade.
