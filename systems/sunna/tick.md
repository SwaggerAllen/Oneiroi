---
paths:
  - lib/oneiroi/sunna/tick.ex
  - lib/oneiroi/sunna/tick/**
scope: The minute tick: the cross-tenant job that marks the hour and fires each resident's check-ins, free time, rounds and work.
---

# sunna/tick

The job that runs every minute (sunna#11): it reads the roster under the platform scope, marks each active resident's local hour (sunna#20), and fires what is due for each schedulable resident (sunna#64) through the subsystems that own it.

## #1 Owns

The tick's job and its order of firings.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Tick` declares them: sunna/checkins, sunna/clock, sunna/free_time, sunna/questions, sunna/schedules, sunna/store, sunna/wakes, sunna/work.
