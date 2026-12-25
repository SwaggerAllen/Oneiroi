---
paths:
  - lib/oneiroi/janus/commands.ex
  - lib/oneiroi/janus/commands/**
scope: The succession's commands, their router and the one sited dispatch every subsystem sends them through.
---

# janus/commands

The succession's commands, one module each, the router on `succession-<resident_id>` and the one dispatch with its store-fault refusal (janus#90). The paths above are its file map.

## #1 Owns

The command modules, the router and the dispatch.

## #2 Decisions

None of its own: the system-wide rules on it are the top file's.

## #3 Depends on

What its code reaches, as its nested boundary declares it; each sibling is reached through its facade, never past it.

Boundary deps, as `Oneiroi.Janus.Commands` declares them: janus/error.
