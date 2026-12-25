---
paths:
  - lib/oneiroi/sunna/ports.ex
scope: The ports between subsystems: a lower subsystem calls a higher one through a named port its provider declares, resolved by the system registry.
---

# sunna/ports

Where a lower subsystem must call a higher one, the queue calling the coder's binding or the work line's check, it calls a named port instead, and the subsystem providing it declares so on its facade. The system registry resolves each port to its one provider, so the subsystems' dependencies stay one way.

## #1 Owns

The list of ports and their resolution: an unknown port, a port with no provider or a port with two is a fault, never a silent default.

## Decisions

None of its own: the system-wide rules it carries are the top file's.

## #2 Depends on

Boundary deps, as `Oneiroi.Sunna.Ports` declares them: none.
