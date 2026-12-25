---
paths:
  - lib/oneiroi/sunna/error.ex
scope: The error struct every subsystem builds its refusals with, its kinds gathered from the subsystems' facades.
---

# sunna/error

The error struct sunna's refusals are built with. It holds no kinds of its own: each subsystem's facade declares the kinds it builds, and the system gathers them into one catalog that the struct resolves a kind's meaning and remedy through.

## #1 Owns

The error struct and its construction. The kinds belong to the subsystems that build them, one catalog per subsystem.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Error` declares them: none.
