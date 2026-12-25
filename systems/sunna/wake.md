---
paths:
  - lib/oneiroi/sunna/wake.ex
  - lib/oneiroi/sunna/wake/**
  - test/oneiroi/sunna/wake_sited_test.exs
scope: The wake port and its call: every wake to a resident, its manifest in the wake log, the closing-text rule and an answer's kind names.
---

# sunna/wake

The port a scheduled wake goes through (sunna#12), its call into the implementation named in its setting, the wake log every wake is manifested and read in (sunna#71), the one closing-text rule for a woken turn (sunna#137), and the names of an answer's kinds.

## #1 Owns

The wake port's behaviour and its call, the wake log, the closing-text rule and the answer kinds.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Wake` declares them: sunna/clock, sunna/commands, sunna/error, sunna/schedules, sunna/store.
