---
paths:
  - lib/oneiroi/sunna/clock.ex
  - lib/oneiroi/sunna/clock/**
scope: The schedule's arithmetic: local days and times, quiet hours, when a check-in is due and the round times, pure and with no store.
---

# sunna/clock

The arithmetic every subsystem reads time by: a local day and time of day in the resident's zone (sunna#10), whether an instant falls inside her quiet hours and when they end (sunna#4), the hour the tick marks (sunna#20), when a check-in is due and which is next, and the times of a day's rounds. Pure functions of their arguments: it reads no store and no clock of its own.

## #1 Owns

Local day, time-of-day, quiet-hour, hour-mark, due-check-in and round-time arithmetic.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Clock` declares them: none.
