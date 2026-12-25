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

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Events` declares them: sunna/error.
