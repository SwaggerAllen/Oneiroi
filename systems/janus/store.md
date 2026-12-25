---
paths:
  - lib/oneiroi/janus/store.ex
  - lib/oneiroi/janus/store/**
  - priv/repo/migrations/*_janus.exs
  - priv/repo/migrations/*_janus_*.exs
scope: The succession projection: its tables and schemas under the resident's scope, its projector and the queries every subsystem reads it by.
---

# janus/store

The succession projection on `janus_succession` and its sibling tables, under the resident's scope: the schemas, the projector that writes them and the queries its siblings read them by. The paths above are its file map.

## #1 Owns

The projection's tables, its schemas, its projector and its queries.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Store` declares them: gaia, janus/error, janus/events.
