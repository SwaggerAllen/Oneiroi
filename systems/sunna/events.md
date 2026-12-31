---
paths:
  - lib/oneiroi/sunna/events.ex
  - lib/oneiroi/sunna/events/**
scope: Every event sunna records: the schedule's, the work line's and the house queue's, with their upcasters.
---

# sunna/events

Every event sunna writes, on the schedule's, the work line's and the house queue's streams, and the upcasters that read old versions. Events are immutable contracts: a change is a new version.

## #1 Owns

Every sunna event and its versions; the coder alias's upcast (the old Claude Code alias read as her coder until its setting's date).

## Decisions

- **#3 A task's project move is recorded as two events on the household's stream, the move and its completion, and nothing else records a project change.** (Carries sunna/queue#100 and #102.) `TaskProjectChanged` names the move's id, the task, the old and new project, the old and new index path, the index's lineage and the note, with its actor and instant; `TaskProjectMoveCompleted` names the move's id and the task's new index path, with the job actor, instant and verification note. A stream from before them holds neither and folds as before. The task's own stream gets no event for a move.

Besides #3, the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Events` declares them: sunna/error.
