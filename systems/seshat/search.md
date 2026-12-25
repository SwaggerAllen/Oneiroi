---
paths:
  - lib/oneiroi/seshat/search.ex
  - lib/oneiroi/seshat/search/**
scope: The house's search over its threads, documents and charter.
---

# seshat/search

What the house's search reads: its threads, documents and charter, by scope, unscored. Its code is `lib/oneiroi/seshat/search.ex` and `lib/oneiroi/seshat/search/`; the rules are seshat/household's (seshat#80, seshat#161).

## #1 Owns

The search's read. Matching stays the caller's.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/search.ex` declares them: agathos-daimon, kumbukumbu, seshat, seshat/journal, seshat/library.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade.
