---
paths:
  - lib/oneiroi/sunna/commands.ex
  - lib/oneiroi/sunna/commands/**
scope: Every command sunna dispatches and the routers that send each to its aggregate.
---

# sunna/commands

Every command sunna dispatches, to the schedule, the work line, a household's queue and a task, and the routers that send each to its aggregate. The schedule's and work line's commands are under it, the queue's under its queue namespace.

## #1 Owns

Every sunna command and the four routers.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Commands` declares them: sunna/error.
