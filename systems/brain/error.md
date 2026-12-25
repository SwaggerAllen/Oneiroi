---
paths:
  - lib/oneiroi/brain/error.ex
scope: The brain's error component: the one module every subsystem's errors are built with, each subsystem declaring its own kinds.
---

# brain/error

The brain's error component. Its code is `lib/oneiroi/brain/error.ex`, the subsystem's boundary and its only module.

## #1 Owns

The component every brain error is built with and named by; the kinds themselves are each subsystem's own, declared beside the code that raises them and gathered through the system's registry (apsu#93), so a kind lives with its site and two subsystems cannot claim one name.

## Decisions

None of its own.

## Depends on

Boundary deps, as `lib/oneiroi/brain/error.ex` declares them: none.
