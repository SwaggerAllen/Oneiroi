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

- **#3 A wake whose turn failed is recorded failed on the wake log, and never reads as delivered.** (Adds to sunna#71.) A manifested wake whose turn then answered with an error other than outlasting the wait (brain#97) is recorded failed, once: when, and the error's kind and meaning, never what the turn said. Its read mark stays as it was, since read says only that its note went into her turn (gaia#78), so a wake can be read and failed; every read of the log (the house's activity, `wake_log_read`) says a failed wake failed and was not delivered. It holds for every wake the house's, the household's, a succession's and the letters' routes run. A failure whose turn crashed or never ran (its process stopped, the provider failed it, its session was busy or could not start, or the port or the log failed under it) is one a caller may try again; a decline, a wait outlasted and a spent budget are not, since another try would only repeat them. Whether a channel tries again is that channel's rule (sunna/questions#3).
- **#4 A free-time slot's first turn that fails is recorded failed on its wake.** (Adds to #3.) The slot's wake keeps the id the log gave it, and its first turn's result passes through the log as a letter wake's does: a turn that failed is recorded failed on it, so a slot cut off with its record lost reads as such (sunna/free_time#3); a turn that outlasted its wait is no failure, and still isn't. A log that fails under the slot gives no id, and the slot still opens.

Its other rules are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Wake` declares them: sunna/clock, sunna/commands, sunna/error, sunna/schedules, sunna/store.
