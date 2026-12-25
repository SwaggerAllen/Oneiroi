---
paths:
  - lib/oneiroi/seshat.ex
  - lib/oneiroi/seshat/error.ex
  - lib/oneiroi/seshat/errors.ex
  - lib/oneiroi_web/routes/seshat.ex
legacy: 199
---

# seshat

**The library.** Egyptian, SESH-aht.

> "As goddess of writing, Seshat was the keeper of royal annals and genealogies. She was shown recording the booty gained by kings in battle, perhaps as a reminder that a share was due to the gods." — Geraldine Pinch, Handbook of Egyptian Mythology (Oxford UP, 2002), p. 190

Seshat is the Egyptian goddess of writing and record-keeping, keeper of the House of Life, where the culture's texts lived. Her epithets make her the librarian — "Lady of Books," "Mistress of the House of Books" — and her monuments show her doing the work: the record-keeper beside the king, writing down what happened and what was owed.

The library subsystem — search, shelves, and the whole of everything written — is named for the figure whose job it was. Thoth gave writing to humanity; Seshat managed what writing produced. The library was her domain.

Document kinds, the vector index over every folder of the resident's
repository, citations both ways, writing's review and publish, the
adoption of files made outside the flow, external doc sources, the
journal. Spec §6.5. Built in P3 under `Oneiroi.Seshat` (the system's
name, where the spec's file map said `library/` and `journal/`), slice
by slice: the library first, the journal next.

Its code is `lib/oneiroi/seshat.ex` and `lib/oneiroi/seshat/`, with its web surface (`lib/oneiroi_web/routes/seshat.ex` and the controllers the file map lists) under `lib/oneiroi_web/` and the scenes backfill and identity rebuild tasks under `lib/mix/tasks/`; it has no prompt files.
## Subsystems

<!-- oneiroi:subsystems -->
- **citations**: Citations both ways: targets and their resolution, identity (lineages, path history, binding by time), the refusal at write, copies by reference and the one migration. (`systems/seshat/citations.md`)
- **household**: The household's shelf: threads, documents and ballots in the household's repository, who reads and writes them, reacts, task threads and index documents, promotion, and house retrieval. (`systems/seshat/household.md`)
- **journal**: The journal and the day's scenes: rows on their own streams, each day's file rendered from them. (`systems/seshat/journal.md`)
- **library**: Her library: document kinds and the shelf, the write and adoption flow, the vector index and search, versions and leases, writing and publishing, the theme, nouns and plugins. (`systems/seshat/library.md`)
- **memory_reports**: The one door for what went wrong with her memory: corrections, not-founds and noun reports, their notices, and the effects a filing has on her retrieval. (`systems/seshat/memory_reports.md`)
- **sources**: What comes from outside or is asked of the reader: the oracle, research, digests, external copies, PDFs, the reader itself and her reading library. (`systems/seshat/sources.md`)
- **turns**: When members act in a house: the sign-up sheet and its turns, the gate and quota, round-robin rounds, check-ins, mentions' wakes and who is working now. (`systems/seshat/turns.md`)
- **workspace**: A space as the house's code reads it, a succession's workspace on it, and every space's files recorded as events and read from their projection. (`systems/seshat/workspace.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

`lib/oneiroi/seshat/**`, grouped as the household's files are: the
library aggregate's skeleton at the top (`library.ex`, `commands.ex`,
`events.ex`, `router.ex`, `store.ex` with its schemas a file an
aggregate under `store/`, `projectors/`, `handlers/`), and beside it
`library/` (documents, citations, the index, versions, leases, the
search, the records port, the rows-to-files write), `journal/`,
`scenes/`, `kinds/`, `theme/` and `pieces/` (each aggregate with its
commands, events and router), `sources/` (oracles, research, external
copies, digests, books, and the book history's `BookHistoryWorker` on
the `seshat_books` queue, #142) and `household/` (the house's shelf, sign-up sheet,
rounds, threads and the succession workspace, its rounds' port
`SuccessionPort`, #123); module names did not
move. The library and journal controllers, its
migrations and tests. The library aggregate on `library-<resident_id>`
and its events (`DocumentWritten` (version 4), `DocumentAdopted` (version 3),
`DocumentRemoved` (version 2), `DocumentMoved` (version 2),
`DocumentArchived` (version 2), each carrying its lineage (#144), `PiecePublished`, `DiscussionOpened`,
`KeepsakeNoted`, `OracleDispatched`, `OracleAnswered`,
`OracleFailed`, `ExternalCommissioned`, `ExternalFetchAsked`,
`ExternalFetched`, `ExternalFetchFailed`); the journal aggregate on `journal-<resident_id>` and
its events (`JournalEntryAdded` (version 3), `JournalTodoDone`); the
`seshat_document`, `seshat_chunk`, `seshat_reference`,
`seshat_path_history`, `seshat_index_run`, `seshat_discussion`, `seshat_oracle`, `seshat_external` and
`seshat_journal_entry` projections under the resident's scope, folded
by `Projectors.Library` and `Projectors.Journal`; identity (#143,
#144): a resident's lineages as one fold (`Oneiroi.Seshat.Lineages`,
the aggregate's and the identity rebuild's), every scope's path history
read (`Oneiroi.Seshat.PathHistory`), a citation's occurrence
(`Oneiroi.Seshat.Occurrences`), the grammar's kinds table for this node
(`Oneiroi.Seshat.CitationTable`) and what a house's commit records of
identity (`Oneiroi.Seshat.HouseIdentity`), with the platform tables
`seshat_house_path_history`, `seshat_lineage_copy` and
`seshat_house_reference`; binding by time (`Oneiroi.Seshat.Binding`,
#145), the reasons' words (`Oneiroi.Seshat.Reasons`, #152's list), and
the identity rebuild (`Oneiroi.Seshat.IdentityRebuild`, its mark
`Oneiroi.Seshat.RebuildMark` and `mix oneiroi.seshat.identity_rebuild`)
with the rewrite maps (`Oneiroi.Seshat.RewriteMaps`), #149, with the
platform tables `seshat_identity_rebuild` and `seshat_rewrite_map`; the
citations' one respelling (`Oneiroi.Seshat.Canonical`), the refusal at
write (`Oneiroi.Seshat.AtWrite`, #148), records as citers
(`Oneiroi.Seshat.RecordCiters`, #145, #148, the resident's table
`seshat_record_reference`) and the citation migration
(`Oneiroi.Seshat.CitationMigration` and `mix
oneiroi.seshat.citation_migration`, #150, the platform table
`seshat_citation_migration`); the kinds registry
and the shelf (`Oneiroi.Seshat.Kinds`, the `oracle` kind among them,
#34, #35); the index run (`Oneiroi.Seshat.Index`, and `IndexWorker` on
the `seshat_nightly` queue at 03:15 UTC); citations
(`Oneiroi.Seshat.Citations`), the following of each for its reader
(`Oneiroi.Seshat.Resolution`, seshat#146, #147), the figures port and
the code port (`Oneiroi.Seshat.Code`, #147); memory's records
port, answered (`Oneiroi.Seshat.RecordTargets`, kumbukumbu#127); the
one search's orchestration over the library's and memory's halves
(`Oneiroi.Seshat.Search`, export `search_across/4`, kumbukumbu#59),
which the search route parses for and renders; the oracle's records
(`Oneiroi.Seshat.Oracles`); the shared write of the files it renders
from rows (`Oneiroi.Seshat.RowsFiles`, the core write in order), which
the journal's days, the scenes' days, a digest and a book's history are
each a renderer for (`Oneiroi.SimaQian.RowsFile`: `path/1`,
`render/2`, `files/2` for a day split in parts), held byte for byte by
`test/oneiroi/seshat/rendered_golden_test.exs`; the `/v1/residents/:id/library` and
`/v1/residents/:id/journal` routes. The kinds ledger on
`kinds-<resident_id>` (`KindsLedger`, `KindsRouter`) and its events
(`KindDefined`, `KindChanged`, `KindGateProposed`, `KindGateAnswered`,
`KindGateMoved`); the `seshat_user_kind`, `seshat_kind_gate` and
`seshat_kind_gate_proposal` projections, folded by `Projectors.Kinds`;
`Oneiroi.Seshat.UserKinds`; the `/v1/residents/:id/kinds` routes
(`KindController`), #51. The theme (`Oneiroi.Seshat.Theme`, the
derivation's checks ported as `Oneiroi.Seshat.Palette`), `THEME.md` at
her root; the theme ledger on `theme-<resident_id>` (`ThemeLedger`,
`ThemeRouter`) and its events (`ThemeProposed`, `ThemeAnswered`); the
`seshat_theme_proposal` projection, folded by `Projectors.Theme`; the
`/v1/residents/:id/theme` routes (`ThemeController`), #56. The witness's paste into her `human-correspondence/` (`Oneiroi.Seshat.Pastes`, `POST /v1/residents/:id/library/paste`), #65, #66. A document's versions (`Oneiroi.Seshat.Versions`,
the `seshat_document_version` projection folded by `Projectors.Versions`),
#54; the witness's edit leases (`Oneiroi.Seshat.Leases`, the plain
`seshat_lease` table, on the db-only list), #55. The scenes aggregate on `scenes-<resident_id>`
(`Scene`, `SceneRouter`, `Scenes`) and its events (`SceneWritten`
(version 2, #57), `SceneCorrected`, `SceneSummaryCorrected`, `ScenesClosed`); the
`seshat_scene` and `seshat_scene_day` projections, folded by
`Projectors.Scenes`; the `scenes` kind; `GET /v1/residents/:id/scenes`
(`SceneController`) and `mix oneiroi.seshat.scene_backfill`, #52. The
household's shelf (`Oneiroi.Seshat.Household`, a front that hands
each public function to the modules under `household/*.ex`, its
moduledoc mapping which holds what), the `thread` kind, the
`HouseholdBallotWorker` on the `seshat_household` queue, and the
`/v1/household` routes (`HouseholdController`), #58 to #64; its files
live in the household's repository (sima-qian#51). The workspace the house's code reads it through, `Oneiroi.Seshat.Workspace` (#113). The house's sign-up
sheet run (`Oneiroi.Seshat.HouseholdSheet`, with the sheet's part of the
gate and its record in `household/sheet_turns.ex`, the index, change sets
and reads for the changes in `household/changes.ex`, and the members'
writes read from the files in `household/writes.ex`), the minute's
`HouseholdBeatWorker` on `seshat_household_beats` (its name kept from the
beats) and the turns' `HouseholdTurnWorker` on `seshat_household_turns`,
a turn's window and limits and the post quota at every household write,
`SHEET.md`, and `/v1/household/turns`, `/v1/household/turns/profile`,
`/v1/household/posts` and `/v1/household/replies`, #67, #68 and #153 to
#159. The house's reacts: their ledger, a household's and outside every resident's stream, `POST /v1/household/reacts` and each thread's `reacts.md` (#160, #161). The house's read model (#162 to #165): each space's files recorded as events on its own stream, `house-files-<space_kind>-<space_id>` (`HouseFileWritten`, `HouseFileRemoved`, `HouseCommitRecorded`, `HouseImported`, `HouseSpaceRemoved`), decided by the `HouseFiles` aggregate through `HouseFilesRouter` and recorded after each commit by `Household.HouseCommits` (a failed record retried by `HouseCommitWorker`), folded by `Projectors.HouseModel` into the platform-scoped `seshat_house_space`, `seshat_house_commit`, `seshat_house_thread`, `seshat_house_post`, `seshat_house_file` and `seshat_house_reacts_rev`, read through `Household.Model` (front matter parsed by `Household.FrontMatter`); each space's one-time import (`Household.ModelImport`, `ModelImportWorker` on the `seshat_house_model` queue, one job at a time, its sweep every five minutes); the root renders' handler (`Handlers.HouseRenders`, `HouseRenderWorker`) and a removed workspace's rows' handler (`Handlers.HouseSpaceRemoval`). House
check-ins (`Oneiroi.Seshat.HouseCheckins`, run by the same minute's
worker) and `/v1/household/checkins` and `/v1/household/clock`, #75. The memory door (`Oneiroi.Seshat.MemoryReports`, `MemorySubjects`, `MemoryReportCheck`, `MemoryAnnotations`, `MemoryNotices`) on `memory-reports-<resident_id>` (`MemoryReportLedger`, `MemoryReportsRouter`), its `seshat_memory_filing`, `seshat_memory_proposal` and `seshat_memory_notice` projections folded by `Projectors.MemoryReports`, the recovery sweep's `MemoryReportSweepWorker` on `seshat_memory_reports`, and the `/v1/residents/:id/memory-reports` routes (`MemoryReportController`), #134 to #141. The files themselves live in the
resident's repository on disk, which is records' (sima-qian#14): this
system writes there and the backup commits by class.

Its tables besides those: `seshat_research` (#38), `seshat_document_move` (#39), `seshat_path_history`, `seshat_house_path_history` and `seshat_lineage_copy` (#144), `seshat_house_reference` (#143), `seshat_identity_rebuild` and `seshat_rewrite_map` (#149), `seshat_record_reference` (#145, #148), `seshat_citation_migration` (#150), `seshat_digest` (#40), `seshat_piece_review` (#42), `seshat_book` and `seshat_book_read` (#98).

Its settings besides those its decisions name: `SESHAT_EMBEDDING_MODEL`, the embedding model pinned platform-wide (spec §6.5).

The canonical retrieval aliases and revision contract are
owned here under seshat#181.

House retrieval: the house's units, their house-domain
classification, its search by meaning, the source and snapshot pair and
the derived unit, passage and vector projection (#189 to #192, and #199).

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

Boundary deps, as `lib/oneiroi/seshat.ex` declares them: agathos-daimon, ethos, eunomia, gaia, kumbukumbu, nisaba, sima-qian, sunna.

The ledger for the embeddings; records for the repository on disk;
the resident system for the slug and the roster; memory, judgement
and the schedule for what a citation resolves against, and the
schedule for the day rows the journal opens and reads; the audits only
through the figures port, since the audits read this system; the brain's
pull requests' repository only through the code port, since the brain
reads this system.
