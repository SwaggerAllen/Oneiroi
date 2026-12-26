---
paths:
  - lib/oneiroi/janus/error.ex
scope: The error struct every subsystem builds its refusals with, its kinds gathered from the subsystems' facades.
---

# janus/error

The error struct janus's refusals are built with, at a named site. It holds no kinds of its own: each subsystem's facade declares the kinds it builds, and the system gathers them into one catalog that the struct resolves a kind's meaning and remedy through (apsu#93). The paths above are its file map.

## #1 Owns

The error struct and its construction. The kinds belong to the subsystems that build them, one catalog per subsystem.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Error` declares them: none.
