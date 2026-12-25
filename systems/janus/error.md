---
paths:
  - lib/oneiroi/janus/error.ex
  - lib/oneiroi/janus/error/**
scope: The system's error kinds, one vocabulary, and the error module every subsystem builds its refusals with.
---

# janus/error

The error kinds every janus refusal carries, one vocabulary for the whole system, and the error module that builds them at a named site. The paths above are its file map.

## #1 Owns

The error kinds and their words.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Error` declares them: none.
