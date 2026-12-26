---
paths:
  - lib/oneiroi/kumbukumbu.ex
  - lib/oneiroi_web/routes/kumbukumbu.ex
legacy: 258
---

# kumbukumbu

**Memory.** Swahili, koom-boo-KOOM-boo.

> "1 remembrance, memory, mind, anniversary; souvenir. 2 records, minutes (of a meeting/conference): ~ za kihistoria annals" — TUKI Swahili–English Dictionary (Univ. of Dar es Salaam), entry kumbukumbu

In Swahili, *kumbukumbu* names the act of keeping: remembrance, commemoration, the anniversary — and "minutes," the written record of what a meeting said.

The memory subsystem is named for what it does rather than what it stores: it remembers, commemorates, and keeps the minutes. Remembering is something you do for someone; storage is something you do to something. That difference is the design.

Kumbukumbu keeps a resident's memory (spec §6.3): her conversations as they were said, what she marks, tags and corrects in them, the letters between her conversations and her housemates, what each turn recalls of all of it and learns from what it used, and the audience every word may be shown to. Retrieval is this system's and choice is the brain's (#11). Its code is `lib/oneiroi/kumbukumbu.ex`, the system's boundary, and `lib/oneiroi/kumbukumbu/`, with its web surface under `lib/oneiroi_web/`; each subsystem below holds its own part, its file map saying where that part's code is, and is a nested Boundary under the system's, `lib/oneiroi/kumbukumbu/<subsystem>.ex`, entered through that module, its facade (#259). The traversal log's aggregate keeps its name in the system's own namespace, since its snapshots carry it, and is listed in the traversal subsystem's file map. It has no prompts of its own.

## Subsystems

<!-- oneiroi:subsystems -->
- **coders**: A coder's conversation: its runtime binding, turn leases, delegations, usage limits, the primary slot and its wakes. (`systems/kumbukumbu/coders.md`)
- **conversation**: The conversation stream: its aggregate, commands, router, snapshot and the limit rule its capture applies. (`systems/kumbukumbu/conversation.md`)
- **conversation-store**: The conversation tables' schemas and queries, at the bottom of the system. (`systems/kumbukumbu/conversation-store.md`)
- **conversations**: Sessions, turns and their transcripts: capture, visibility, session kinds, paging, and each turn's recorded context and tool calls. (`systems/kumbukumbu/conversations.md`)
- **domains**: Domains, labels and the one write decision every composition and delivery past the dyad passes, with the disclosure judge. (`systems/kumbukumbu/domains.md`)
- **edges**: The learned connections and citation edges: what a turn used, what it teaches, and their rebuilds. (`systems/kumbukumbu/edges.md`)
- **error**: The system's failure struct and its builders, one vocabulary for every subsystem. (`systems/kumbukumbu/error.md`)
- **events**: The conversation and memory streams' events, their upcasters and the append hooks they write through. (`systems/kumbukumbu/events.md`)
- **letters**: House letters between her conversations and her housemates, platform letters, reacts, sealed mail, and letters to work runs. (`systems/kumbukumbu/letters.md`)
- **memory**: Her bookmarks, tags and taggings, revisions, the record kinds and her noun documents. (`systems/kumbukumbu/memory.md`)
- **memory-store**: The memory tables' schemas and queries, at the bottom of the system. (`systems/kumbukumbu/memory-store.md`)
- **memory-stream**: The memory stream: its aggregate, commands and router. (`systems/kumbukumbu/memory-stream.md`)
- **readback**: Readback of traversal runs and a turn's inputs for the witness and the brain. (`systems/kumbukumbu/readback.md`)
- **retrieval**: What default context recalls each turn: the index, pins, the madeleine, cross-kind and house recall, and the retrieval record. (`systems/kumbukumbu/retrieval.md`)
- **retrieval-store**: The retrieval and edge tables' schemas and queries, and the edge tables' generations, at the bottom of the system. (`systems/kumbukumbu/retrieval-store.md`)
- **search**: Search across transcripts and records, by words and by meaning, and the passage index it reads. (`systems/kumbukumbu/search.md`)
- **sessions**: What a session is called: its kinds, an adapter's kind, its stream, its title and whether the witness may write in it. (`systems/kumbukumbu/sessions.md`)
- **traversal**: The expression language that follows connections in her memory, its runs and their record. (`systems/kumbukumbu/traversal.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

The system's boundary module and its route mount, and nothing else: what each part owns is in its subsystem's own `#1 Owns`, and its file map says where its code is. Every error kind and every setting is a subsystem's, declared on its facade beside the code that builds or reads it.

## #2 Standing decisions

Carried from spec §6.3; the reason for each is there.

- **#3 Capture is full and idempotent and loud on failure; bookmarks are the resident's words and the witness never edits them; pins are the stable prefix's, never the room's index's (kumbukumbu#45); tags are a closed set the witness decides; the index says how many were left out.**
- **#11 Retrieval is this system's and choice is the brain's.** Context assembly matches a closed set of situation tags against triggers with no model call and injects the matching behaviours with their enacting turns cited; whether to enact is the brain's thinking.
- **#259 The system's code is its subsystems', each entered through its facade.** Every module of the system is in one subsystem, a nested boundary whose own module is its facade; a subsystem calls a sibling's facade and never its own, and the system's boundary module calls only facades. What every subsystem declares, its projectors and processes, error kinds, settings, queues and telemetry, the system gathers from them at run time (apsu#93) and names none of their modules. What leaves a subsystem unwrapped is what no function can stand in for (apsu#94): the streams' command structs and every event struct, each exported as its namespace, the store's schemas, the error struct, the recall candidate, the scene deriver and the behaviours other systems implement. A pure helper on a hot path is a facade export without a span (daedalus#15).
- **#134 Nothing writes unclassified.** Every letter is written with labels: a witness's or the platform's the common room; a resident's its writing turn's (#112), else, with no turn to label from, its sending conversation's current domain, else the common room. A letter wake's automatic reply (sunna#74), to her own conversation or to a housemate, carries her wake turn's written labels, and its delivery check reads that turn's ledger, its reads included; the letter that returns a refused reply to her chat carries the same labels, since it holds her words. A journal row the witness adds and a research question the witness asks are the common room. A journal row, a letter, a letter to her next self or a document her tool writes with no turn to label from (over MCP with none open) takes its conversation's current domain, else the common room; no actor writes a journal row unlabelled, and a row an import brings is the common room. A document version no turn of hers wrote is the common room: one the witness or the platform writes with no ledger (his write, a paste, an import's report, an imported book, a fetched external, a plugin's files, the reactions file), and one only adopted (a file found in her repository, an import's files, a source's originals), the adoption read so at the check, so adoptions made before this are covered with no rewrite. A journal day file is its rows' labels: the union of each row's labels as they stand (her classification, else the labels pass's, else as kept), read at the check, a row with none unclassified and an empty day the common room; so a row reclassified reclassifies its day, and her classification of the file (seshat#102) stands over it. A letter read whole into her turn, by the inbox or by its number in the list, notes its read into the turn's ledger under #133. Each of these she can classify after (#110, seshat#102) and her witness can propose a classification of (#135, seshat#103). Unclassified keeps its meaning (#79) for what her turn wrote before labels were kept. A file rendered from other rows (a scene day, a book's reading history, a digest) is not yet labelled from its rows, and a moved document's version has no provenance: open. Read with kumbukumbu#85 (its third step is a version her turn wrote before births were kept) and seshat#100 (an adopted version and a journal day answer labels, never none).
## #8 Initial vs target

Initial (P1, slice 2): #1, with the brain's turns and an adapter's
captures landing in it. Target: the whole of spec §6.3: bookmarks with
spans and pins, the closed tag set and taggings across kinds, the index
under its budget with the left-out count, weighting, revision,
compaction, and the conversation streams in the records export. The
behaviours (#10 to #13 of the function doc) were built here in P1 and
moved to the character layer in v0.2 (ethos).

## #9 Depends on

Boundary deps, as `lib/oneiroi/kumbukumbu.ex` declares them: agathos-daimon, gaia, nisaba.

## #13 Ethos, behaviours

Greek, EE-thos.

> "moral virtue comes about as a result of habit, whence also its name (ethike) is one that is formed by a slight variation from the word ethos (habit)." — Aristotle, Nicomachean Ethics II.1, 1103a, trans. W. D. Ross (Oxford, 1925)

Ethos is character, and Aristotle hears habit inside it: the two words differ by one vowel, and he takes that as the lesson. Character is not stated; it is what repeated action leaves behind.

The behaviours part was built here in P1 slice 4 (`Oneiroi.Kumbukumbu.Ethos`) and the name went with it when it became a system of its own in v0.2: the character layer, `systems/ethos.md`, where the story now lives. What stayed here is the moments a habit cites.
