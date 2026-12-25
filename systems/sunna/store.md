---
paths:
  - lib/oneiroi/sunna/store.ex
  - lib/oneiroi/sunna/store/**
scope: The projection schemas every subsystem reads and writes: the schedule's, the work line's and the house queue's tables.
---

# sunna/store

The schemas of sunna's projection tables, which every subsystem queries and its projectors write. It holds schemas and queries over them, never a rule.

## #1 Owns

The schemas of every sunna table. Which subsystem projects each is that subsystem's own Owns.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Store` declares them: none.
