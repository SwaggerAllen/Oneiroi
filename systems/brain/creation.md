---
paths:
  - lib/oneiroi/brain/creation.ex
  - lib/oneiroi/brain/creation/**
  - test/oneiroi/brain/creation_test.exs
  - priv/prompts/draft.md
scope: The model calls of making a resident and her files: drafting with the witness, the creation flow's drafts and reads, and its trial suggestions.
---

# brain/creation

The brain's model calls for making a resident and writing her files (spec §6.2). Its code is `lib/oneiroi/brain/creation.ex`, the subsystem's boundary, and under `lib/oneiroi/brain/creation/` drafting and the creation flow's calls, as the file map lists; the creation flow's own rules, prompts and templates are agathos-daimon's (`systems/agathos-daimon.md`).

## #1 Owns

"Write it with me" under the drafting purpose, and the creation flow's model calls: its drafts, its reads and its suggested trials, each through the provider port and the ledger, each returning what the model wrote and writing nothing.

## Decisions

- **brain#14 Drafting lives here.** "Write it with me" (spec §6.2) is a call under the drafting purpose with the files written so far; it returns the content with its model and prompt and writes nothing, so the seed the witness saves names where it came from. It is the brain's because the ledger reaches the resident system for the key, and a system cannot depend on one that depends on it.

## Depends on

Boundary deps, as `lib/oneiroi/brain/creation.ex` declares them: brain/error, agathos-daimon, nisaba.
