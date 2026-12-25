---
paths:
  - lib/oneiroi/janus/events.ex
  - lib/oneiroi/janus/events/**
scope: The succession's events, one module each under one namespace, and the stamp each carries.
---

# janus/events

The succession's events, one module each under the system's `Events` namespace, which `events/0` reads, and the stamp they carry. The paths above are its file map.

## #1 Owns

The event modules and their stamp; their stored type strings.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Events` declares them: none.
