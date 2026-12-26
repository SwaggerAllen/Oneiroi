---
paths:
  - lib/oneiroi/janus/succession.ex
  - lib/oneiroi/janus/succession/errors.ex
scope: The succession aggregate: what it takes from each phase, and the stream it folds.
---

# janus/succession

The aggregate on `succession-<resident_id>`: each phase's commands and events listed once (janus#93), each phase's rules executed and applied through that phase's facade. The paths above are its file map.

## #1 Owns

The aggregate and its state; the list of what it takes from each phase.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Succession` declares them: janus/commands, janus/error, janus/events, janus/preparation, janus/rites, janus/screening, janus/workspace.
