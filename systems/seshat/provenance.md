---
paths:
  - lib/oneiroi/seshat/provenance.ex
  - lib/oneiroi/seshat/provenance/**
scope: Where a record came from: a cited record's provenance, read for a copy and for her memory reports.
---

# seshat/provenance

Where a record came from, read for a copy by reference and a memory report. Its code is `lib/oneiroi/seshat/provenance.ex` and `lib/oneiroi/seshat/provenance/`. It implements citations' `ProvenancePort`.

## #1 Owns

The provenance read. Nothing it reads is its own.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/provenance.ex` declares them: kumbukumbu, sima-qian, seshat, seshat/citations, seshat/journal, seshat/kinds, seshat/library, seshat/tables.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade.
