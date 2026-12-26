---
paths:
  - lib/oneiroi/seshat.ex
  - lib/oneiroi/seshat/error.ex
  - lib/oneiroi/seshat/renamed_workers.ex
  - lib/oneiroi_web/routes/seshat.ex
  - test/oneiroi/seshat/renamed_workers_test.exs
legacy: 199
---

# seshat

**The library.** Egyptian, SESH-aht.

> "As goddess of writing, Seshat was the keeper of royal annals and genealogies. She was shown recording the booty gained by kings in battle, perhaps as a reminder that a share was due to the gods." — Geraldine Pinch, Handbook of Egyptian Mythology (Oxford UP, 2002), p. 190

Seshat is the Egyptian goddess of writing and record-keeping, keeper of the House of Life, where the culture's texts lived. Her epithets make her the librarian — "Lady of Books," "Mistress of the House of Books" — and her monuments show her doing the work: the record-keeper beside the king, writing down what happened and what was owed.

The library subsystem — search, shelves, and the whole of everything written — is named for the figure whose job it was. Thoth gave writing to humanity; Seshat managed what writing produced. The library was her domain.

The library: everything she writes and keeps, and what the household writes together. Seshat holds her documents and the kinds they are filed under, the index and search over them, citations both ways, the journal and the day's scenes, what comes in from outside, the household's shelf and its turns, the spaces the house's code reads, and the one door for what went wrong with her memory. Spec §6.5. Each part is a subsystem below, with its own file map, Owns and decisions; this file holds the rule that binds them all. Its own code is the boundary, `lib/oneiroi/seshat.ex`, its error struct, the old names of the workers its subsystems renamed (`lib/oneiroi/seshat/renamed_workers.ex`, for one release) and the route mount, `lib/oneiroi_web/routes/seshat.ex`; it has no prompt files. Each subsystem but citations is a nested Boundary inside the system's, with a facade of exports the others call it through (apsu#94); what they share and no one owns, the events, the commands and the store's schemas, stays in the parent, and what each declares for the parent (its children, queues, settings, error kinds and ports) the parent reads from their facades (apsu#93).

## Subsystems

<!-- oneiroi:subsystems -->
- **annotations**: Memory annotations beside her records and each filing's effect, as retrieval and the day renders read them. (`systems/seshat/annotations.md`)
- **citations**: Citations both ways: targets and their resolution, identity (lineages, path history, binding by time), the refusal at write, copies by reference and the one migration. (`systems/seshat/citations.md`)
- **household**: The household's shelf: threads, documents and ballots in the household's repository, who reads and writes them, reacts, task threads and index documents, promotion, and house retrieval. (`systems/seshat/household.md`)
- **journal**: The journal and the day's scenes: rows on their own streams, each day's file rendered from them. (`systems/seshat/journal.md`)
- **kinds**: The kinds registry: the built-in document kinds and her own, each kind's folder, writer, citing and approval, as every subsystem reads them. (`systems/seshat/kinds.md`)
- **library**: Her library: document kinds and the shelf, the write and adoption flow, the vector index and search, versions and leases, writing and publishing, the theme, nouns and plugins. (`systems/seshat/library.md`)
- **memory_reports**: The one door for what went wrong with her memory: corrections, not-founds and noun reports, their notices, and the effects a filing has on her retrieval. (`systems/seshat/memory_reports.md`)
- **provenance**: Where a record came from: a cited record's provenance, read for a copy and for her memory reports. (`systems/seshat/provenance.md`)
- **search**: The house's search over its threads, documents and charter. (`systems/seshat/search.md`)
- **sheet**: The household's sign-up sheet: SHEET.md, its minute and its turns' jobs, and house check-ins. (`systems/seshat/sheet.md`)
- **sources**: What comes from outside or is asked of the reader: the oracle, research, digests, external copies, PDFs, the reader itself and her reading library. (`systems/seshat/sources.md`)
- **tables**: The queries over the library's rows that more than one subsystem reads: documents, versions, chunks, journal rows and scenes, by resident and by path. (`systems/seshat/tables.md`)
- **turns**: When members act in a house: a turn's gate and quota, round-robin rounds and single turns, mentions' wakes and who is working now; the sheet's own code is seshat/sheet's. (`systems/seshat/turns.md`)
- **words**: The house files' words as pure functions: front matter read and written, its values, the checks on a title and a text, a house repository's paths, and a loaded thread's kind, posters and text. (`systems/seshat/words.md`)
- **workspace**: A space as the house's code reads it, a succession's workspace on it, and every space's files recorded as events and read from their projection. (`systems/seshat/workspace.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

What Seshat owns is its subsystems': each subsystem file's `#1 Owns` says its part. This file owns the boundary module, the error struct and the route mount; the error kinds are each subsystem's, declared on its facade beside the code that builds them.

## #2 Standing decisions

Carried from spec §6.5; the reason for each is there.

- **#12 The file is the record and the event is its provenance.** A document is a file in the resident's repository, where the backup already commits every kind's folder by class; the library stream records who wrote or adopted it and what it hashed to, never what it says. A write whose hash is the current one is no event. The document rows are the stream's for identity and provenance and the index's for everything it reads (hash, title, status, the model embedded with): the stream's fold writes only what the stream knows.

## #7 Initial vs target

Initial (P3, slices 1 and 2, then P4 slice 3 for #25): #12 to #25 over the API and the brain's
library and journal tools (brain#22, #23); the citation drift and
journal delta audits read #23 and #24 (huginn-muninn#15). Target:
external doc sources with their heading index and resolved-at commit
(F30, with inbound), research tasks' adoption by directory, the Library
screen (`screens/library.md`) and the journal on the Schedule screen.

## #8 Depends on

The union of its subsystems' Depends on, which the audit checks against `lib/oneiroi/seshat.ex`'s `use Boundary` deps.
