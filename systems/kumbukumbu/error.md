---
paths:
  - lib/oneiroi/kumbukumbu/error.ex
scope: The system's failure struct and its builders, one vocabulary for every subsystem.
---

# kumbukumbu/error

The failure every part of the system returns: one struct, built against the error kinds the system gathers from its subsystems (conventions §8). Its code is the error module, as the file map lists.

## #1 Owns

The system's error struct, its builders and its kinds as the system declares them; other systems match the struct by name.

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/error.ex` declares them: none.
