---
paths:
  - lib/oneiroi/janus/brain_port.ex
scope: The typed port the brain implements for a succession's turns, and the one reader of the setting that names it.
---

# janus/brain-port

The port through which janus reaches the brain for a turn (janus#91): the behaviour the brain implements and the facade call that names the implementation. The paths above are its file map.

## #1 Owns

The brain port's behaviour and the reading of `JANUS_BRAIN`.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.BrainPort` declares them: none.
