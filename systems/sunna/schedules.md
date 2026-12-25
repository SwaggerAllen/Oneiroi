---
paths:
  - lib/oneiroi/sunna/schedules.ex
  - lib/oneiroi/sunna/schedules/**
scope: Her schedule as a stream: check-ins, quiet hours, free-time slots, rounds and dates, its aggregate, service and projection.
---

# sunna/schedules

Her schedule's stream: the aggregate that holds her check-ins, quiet hours (sunna#4), free-time slots, rounds and dates, the service every change goes through, the projection the others read, and the catalog of parts a check-in's note may carry.

## #1 Owns

The schedule aggregate, its service and projector, and the check-in parts catalog.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Schedules` declares them: sunna/clock, sunna/commands, sunna/error, sunna/events, sunna/store.
