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

- **#3 A task's project move is one command to the household's aggregate and its completion another, each checked there under the household's queue lock.** (Proposed by task #205's decision transfer, not built. Carries sunna/queue#100 to #104.) The move's command runs every check sunna/queue#101 lists in the aggregate and writes the move's event, opening the unfinished move; the completion's command is accepted only for that task's unfinished move, by its id, and writes the completion event, closing it. Asking for the same move again while it is unfinished writes nothing.

Besides #3, the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Commands` declares them: sunna/error.
