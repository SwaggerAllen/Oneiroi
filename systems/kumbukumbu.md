---
paths:
  - lib/oneiroi/kumbukumbu.ex
  - lib/oneiroi/kumbukumbu/error.ex
  - lib/oneiroi/kumbukumbu/errors.ex
  - lib/oneiroi_web/routes/kumbukumbu.ex
legacy: 258
---

# kumbukumbu

**Memory.** Swahili, koom-boo-KOOM-boo.

> "1 remembrance, memory, mind, anniversary; souvenir. 2 records, minutes (of a meeting/conference): ~ za kihistoria annals" — TUKI Swahili–English Dictionary (Univ. of Dar es Salaam), entry kumbukumbu

In Swahili, *kumbukumbu* names the act of keeping: remembrance, commemoration, the anniversary — and "minutes," the written record of what a meeting said.

The memory subsystem is named for what it does rather than what it stores: it remembers, commemorates, and keeps the minutes. Remembering is something you do for someone; storage is something you do to something. That difference is the design.

Transcripts, bookmarks, tags, search, weighting, the memory agent's
record. Spec §6.3. Transcripts (P1, slice 2), then bookmarks, tags,
taggings, the index and compaction (slice 3), then the behaviours
(slice 4, #13) are built; weighting and revision are this doc's file map
and the standing decisions the spec records, so a pass reaching for
them finds a record rather than a gap.

Its code is `lib/oneiroi/kumbukumbu.ex` and `lib/oneiroi/kumbukumbu/`, with its web surface (the routes, the controllers and the MCP server) under `lib/oneiroi_web/` as the file map lists; it has no prompts of its own.
## Subsystems

<!-- oneiroi:subsystems -->
- **audience**: Domains, labels and the one audience decision every composition and delivery passes, with the disclosure judge. (`systems/kumbukumbu/audience.md`)
- **coders**: A coder's conversation: its runtime binding, turn leases, delegations, usage limits, the primary slot and its wakes. (`systems/kumbukumbu/coders.md`)
- **conversations**: Sessions, turns and their transcripts: capture, visibility, session kinds, paging, and each turn's recorded context and tool calls. (`systems/kumbukumbu/conversations.md`)
- **edges**: The learned connections and citation edges: what a turn used, what it teaches, and their rebuilds. (`systems/kumbukumbu/edges.md`)
- **letters**: House letters between her conversations and her housemates, platform letters, reacts, sealed mail, and letters to work runs. (`systems/kumbukumbu/letters.md`)
- **memory**: Her bookmarks, tags and taggings, revisions, the record kinds and her noun documents. (`systems/kumbukumbu/memory.md`)
- **retrieval**: What default context recalls each turn: the index, pins, the madeleine, cross-kind and house recall, and the retrieval record. (`systems/kumbukumbu/retrieval.md`)
- **search**: Search across transcripts and records, by words and by meaning, and the passage index it reads. (`systems/kumbukumbu/search.md`)
- **traversal**: The expression language that follows connections in her memory, its runs and their record. (`systems/kumbukumbu/traversal.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

The conversation aggregate on `conversation-<resident_id>-<session_key>`
and its events (`SessionOpened` (version 3), `SessionMadePrivate`,
`TurnStarted`, `TurnClaimed`, `TurnCaptured`, `ContextAssembled` (version 3, #174 and #194),
`RetrievalRecorded` (version 5), `Compacted`, `CaptureFailed` (version 4, #258),
`CaptureFailureResolved`, `SessionShared`, `MessageThreaded` (#146); and
for a coder's conversation, #169-#171: `TurnStarted` (version 2),
`TurnCaptured` (version 4), `TurnClosed`, `SessionEnded`,
`SessionResumed`, `DelegationStarted`, `Delegated`, `AttemptRecorded`,
`AttemptsTerminated`, `LimitReported`); the memory aggregate on
`memory-<resident_id>` and its events (`BookmarkAdded` (version 2),
`BookmarkExtended`, `BookmarkPinned` (version 2), `BookmarkWeighed`, `BookmarkUnpinned`,
`BookmarkProposed`, `BookmarkProposalDeclined`, `RevisionProposed`,
`RevisionApplied`, `RevisionDeclined`, `HouseLetterSent`,
`HouseLettersRead`, `TagProposed`, `TagApproved`, `TagRejected`,
`TagCreated`, `TagRetired`, `TagApplied`, `TaggingRemoved`, and, #169,
`HouseLetterSent` version 9, `LetterRouted`, `WakeIssued`,
`WakeAnswered`); the
`kumbukumbu_session`, `kumbukumbu_message`,
`kumbukumbu_capture_failure`, `kumbukumbu_context_injection`,
`kumbukumbu_turn_surface` (the opening choices and captured tool presentations of a resident turn),
`kumbukumbu_retrieval_use`, `kumbukumbu_retrieval_count` and `kumbukumbu_thread_reply` (#146) projections, scoped by the resident and by
the account party to the session, and the `kumbukumbu_report_act` (seshat#187),
`kumbukumbu_bookmark`,
`kumbukumbu_bookmark_proposal`, `kumbukumbu_revision`,
`kumbukumbu_house_letter`, `kumbukumbu_tag`, `kumbukumbu_tagging`,
`kumbukumbu_edge`, `kumbukumbu_edge_turn`, `kumbukumbu_edge_source`,
`kumbukumbu_citation_edge`, a coder's `kumbukumbu_turn`,
`kumbukumbu_delegation`, `kumbukumbu_attempt`, `kumbukumbu_settlement`
and `kumbukumbu_wake` (#169-#171, #179), `kumbukumbu_coder_slot` (#178), their rebuild's generation 3
(`kumbukumbu_edge_3`, `kumbukumbu_edge_turn_3`, `kumbukumbu_edge_source_3`
and `kumbukumbu_citation_edge_3`, #129) and `kumbukumbu_vector`
(the embeddings) projections under the resident's scope, folded by
`Projectors.Conversations`, `Projectors.Memory`, `Projectors.Edges` and
`Projectors.EdgesRebuild` (the edges' fold shared as
`Projectors.EdgeFold`, its tables by generation `EdgeTables`)
(their schemas a file an aggregate under `store/`: `conversation.ex`,
`memory.ex`, `reacts.ex`, `retrieval.ex`; the queries in `store.ex`);
the conversation's snapshot (`Oneiroi.Kumbukumbu.ConversationSnapshot`, #172); the tree port and the records port (`Oneiroi.Kumbukumbu.Records`, #127, which also checks a bookmark's and a letter's citations at write and keeps them as the record's, seshat#148, #145);
the re-fold of one resident's house letters from her memory stream
(`Oneiroi.Kumbukumbu.LetterRepair`, #130); a coder's turns, leases,
delegations, settlements, wakes and step letters
(`Oneiroi.Kumbukumbu.Coders`, #169-#171) and the limit matcher with its
recorded fixtures (`Oneiroi.Kumbukumbu.LimitMatcher`,
`priv/fixtures/limits/`, #171);
the index builder (`Oneiroi.Kumbukumbu.Index`), the ranking
(`Oneiroi.Kumbukumbu.Ranking`) and the learned edges' arithmetic
(`Oneiroi.Kumbukumbu.Edges`), the madeleine
(`Oneiroi.Kumbukumbu.Madeleine`), the tree port's behaviour
(`Oneiroi.Kumbukumbu.Tree`) and the session-kind rule
(`Oneiroi.Kumbukumbu.Kinds`); the session, turn, transcript, search,
capture-failure, injection, context and adapter capture routes, and the
bookmark, pin, proposal, index, retrieval, letter, revision, tag and
tagging routes, under `/v1/residents/:id`; the MCP server at `/mcp`.

The react and waiting controllers (`ReactController`, #56; `WaitingController`, #48).

Its settings besides those its decisions name: the learned edges' pull and floor, `KUMBUKUMBU_EDGE_LAMBDA_PERCENT` (λ, #46) and `KUMBUKUMBU_EDGE_FLOOR_PERMILLE` (ε, #160).

The react rules every surface shares, the glyph's validation and normalization, a react's rendering and the told-line's shape (#167): `react_rules.ex`.

Its tables besides those: `kumbukumbu_passage` (#49), `kumbukumbu_record_chunk` (#239), `kumbukumbu_recall_batch` (#252), `kumbukumbu_scene_facts` (#240), `kumbukumbu_react` (#56), `kumbukumbu_derived_label` (#101), `kumbukumbu_record_proposal` (#135), and `kumbukumbu_tool_call` and `kumbukumbu_tool_call_missing` (each call's record, and the turns whose records could not be kept, #257); the turn context's text store, `kumbukumbu_context_text`, one row per resident and digest (#174), and its one reader (#176).

The resident-only projections `kumbukumbu_record_edge` and `kumbukumbu_protected_recall` hold typed edges and local protected fixtures respectively.
The resident-only projection `kumbukumbu_recall_receipts` holds contentless protected delivery and custody checks. Even the existence of a receipt is resident-only. The simulated amendment exercises this projection in tests. Agreement v6 produces no protected delivery or custody receipt.

The cross-kind retrieval and ledger contract is kumbukumbu#217
through kumbukumbu#223, including the capture and replay audience.

## #2 Standing decisions

Carried from spec §6.3; the reason for each is there.

- **#3 Capture is full and idempotent and loud on failure; bookmarks are the resident's words and the witness never edits them; pins are the stable prefix's, never the room's index's (kumbukumbu#45); tags are a closed set the witness decides; the index says how many were left out.**
- **#11 Retrieval is this system's and choice is the brain's.** Context assembly matches a closed set of situation tags against triggers with no model call and injects the matching behaviours with their enacting turns cited; whether to enact is the brain's thinking.
- **#134 Nothing writes unclassified.** Every letter is written with labels: a witness's or the platform's the common room; a resident's its writing turn's (#112), else, with no turn to label from, its sending conversation's current domain, else the common room. A letter wake's automatic reply (sunna#74), to her own conversation or to a housemate, carries her wake turn's written labels, and its delivery check reads that turn's ledger, its reads included; the letter that returns a refused reply to her chat carries the same labels, since it holds her words. A journal row the witness adds and a research question the witness asks are the common room. A journal row, a letter, a letter to her next self or a document her tool writes with no turn to label from (over MCP with none open) takes its conversation's current domain, else the common room; no actor writes a journal row unlabelled, and a row an import brings is the common room. A document version no turn of hers wrote is the common room: one the witness or the platform writes with no ledger (his write, a paste, an import's report, an imported book, a fetched external, a plugin's files, the reactions file), and one only adopted (a file found in her repository, an import's files, a source's originals), the adoption read so at the check, so adoptions made before this are covered with no rewrite. A journal day file is its rows' labels: the union of each row's labels as they stand (her classification, else the labels pass's, else as kept), read at the check, a row with none unclassified and an empty day the common room; so a row reclassified reclassifies its day, and her classification of the file (seshat#102) stands over it. A letter read whole into her turn, by the inbox or by its number in the list, notes its read into the turn's ledger under #133. Each of these she can classify after (#110, seshat#102) and her witness can propose a classification of (#135, seshat#103). Unclassified keeps its meaning (#79) for what her turn wrote before labels were kept. A file rendered from other rows (a scene day, a book's reading history, a digest) is not yet labelled from its rows, and a moved document's version has no provenance: open. Read with kumbukumbu#85 (its third step is a version her turn wrote before births were kept) and seshat#100 (an adopted version and a journal day answer labels, never none).
### Whole-record acceptance criteria and fixture scope

Use deterministic local fixtures for these cases and the corresponding
brain, audience and export cases. A test runtime can stand in for the
resident. Keep live providers and production private records out of the
fixtures. Measure deltas after the turn settles and preserve canonical
words and authored citations except where a case explicitly edits them.

- **1. Positive.** In a garden fixture, each of a bookmark, prior journal row, scene, current position, ordinary turn, open letter and document can return with its own type, one returned fact and an existing canonical reader.
- **2. Positive.** A relevant pinned bookmark appears only as its landmark, has no common slot or learning effect, and remains directly readable.
- **3. Positive.** A hit in one row of a rendered journal day maps to that row. Delivered words record its read alone. Today's carried copy neither competes for rank nor appears as an unused miss.
- **4. Positive.** A scene links its turn range. Opening it reads the scene alone, and opening one covered turn reads that turn. A correction appends and preserves summary history.
- **5. Positive.** Two returned turns in one session and one in another count as three turn targets. Paged reads count only delivered turns, and replay adds no extra read or use.
- **6. Positive.** After P1 is replaced by P2, only P2 can appear as current. P1 remains reachable in its chain and a requested pin is labeled historical.
- **7. Positive.** Moving a document follows its existing identity; archive leaves ordinary recall and preserves authorized archival reads. Scratch removal drops only its derived candidate.
- **8. Positive.** An allowed open letter body returns once, opens canonically and discloses no words through any earlier waiting notice.
- **9. Positive.** Current state and open promises emit carried counts without ranked duplicates. Refresh or clear changes what is present; closing a promise leaves it in deliberate history.
- **10. Positive.** Triggered habit and near open seed each appear only in character. Citing them preserves stance, strength and lifecycle. Wilt/graduation removes open seed eligibility and the resulting portrait follows document rules.
- **11. Positive.** A portrait linked by structured people data and authored citations shows the actual route. An unrelated prose occurrence of the same name confers no relation.
- **12. Negative.** One target reached through citation, a supplied origin and a list yields a single return and at most one use per intentional act. Origins survive deduplication without container/child counts.
- **13. Positive.** An oversubscribed pool stays below both hard ceilings, with complete citations and stable citation tie order on replay.
- **14. Positive.** Equally relevant transcripts leave room for relevant journal and bookmark candidates, with an empty kind's opportunity redistributed without weak filler.
- **15. Positive.** Below the relevance threshold, report no suitable candidate. Operation without semantic evidence explicitly reports absent semantic processing.
- **16. Positive.** Similarity without a walked route, a citation in the turn's words and a random draw each record their own known empty path. The random draw has zero consideration. Actual co-use can teach; unused exploration supplies neither edges nor inferred routes.
- **17. Positive.** A fixed corpus specifies a known authorized answer of each pooled kind, expected rank window and cap before the run. Recall those answers and preserve still-relevant strong bookmarks against unrelated transcript volume.
- **18. Negative.** Transcript volume holding the turn's words cannot make an irrelevant transcript above the declared rank window a pass when the lower-volume intended journal row is the answer: no word is matched (#236). More returns give no credit.
- **19. Positive.** Bare 5 resolves only to bookmark/5. Typed habit/5 and journal row 5 resolve and count independently.
- **20. Positive.** A deliberate earlier read later cited in an output gives a read fact and one durable use-citation with no invented return or near-miss.
- **20a. Negative.** A delivered open followed by empty feedback and no output citation yields one read, zero use-citations and zero learning from the read. Miss diagnosis may record a reach with unused outcome.
- **21. Positive.** Citing a returned position while correcting it counts as use. The use-citation remains separate from the correction and there is no helped axis or exemption.
- **22. Positive.** Empty feedback permits list-based outcomes, no call supplies no list-based tick/charge, and the flag suppresses E. Genuine output citations still teach as authorized. Flag plus a nonempty list is refused.
- **23. Negative.** Refuse only the invalid name in a mixed list and reveal no restricted existence. Repeating a valid name in feedback and outputs leaves one fact with both sources.
- **24. Positive.** A used journal/bookmark pair can teach co-use in both directions and creates durable turn citations. A merely co-returned pair creates neither. Authored citations remain intact.
- **25. Positive.** Tick each actual walked learned edge once before outcomes. Pay the route to a used journal return, charge the walked unused route under list feedback, and leave unwalked edges without path updates.
- **26. Negative.** Missing path or turn identity is visible as missing, with no guessed routes, ticks, pay, charge or inference. Independently valid output evidence may still teach.
- **27. Positive.** Unused carried promise and refreshed state emit zero raw considered/returned events, with no ranked miss, use or learned association. Replay and a fresh count rebuild give the same zeros.
- **28. Positive.** Authorized resident and witness see the named journal use, provenance, turn use-citation and actual before/after edges. Source states and unrelated counts remain intact.
- **35. Negative.** With learning off no feedback learning write or weight change occurs. Authored history stays and reenabling invents no feedback.
- **39. Positive.** Apply document edit/move/archive/removal, journal and scene correction, position replacement, state set/clear, habit revision, seed wilt/graduation and promise close. Current reads reflect changes, pins name their history, and indexing keeps source bytes intact.
- **40. Positive.** Run the same fixture twice and replay it in a fresh store. Identities, derived records and counters match without duplicates and source bytes match baseline.
- **41. Positive.** One legacy numeric feedback event upcasts only to its bookmark. Old day/session counts stay labeled. Legacy used events proved by bookmark_open, library_read, source_read or repo_read become read evidence only, without new citations or edges. Unsettled historical turns remain neutral.
- **44. Positive.** A workspace candidate uses shared typed targets, policy, cap, deduplication, canonical reads, feedback and counts. A promoted snapshot aliases its source and gains no rank preference. No separate household learner.
- **45. Positive.** A topic candidate supplied without a noun reaches the cross-kind corpus with honest origin, policy and measurement. The topic inspection and correction interface can name the result.
- **45a. Positive.** Return a journal row by a citation in the turn's words with no walked learning path, read it and give empty feedback. The miss interface sees an unused reach, the screen can show read=1 and used=0 with no learning delta from the read, and feedback coverage can request the same list/absent/flag semantics. None can infer use, pay or charge from a read or widen readership.
- **46. Negative.** A journal-only rollout fails. Every kind needs the specified retrieval or existing surface, canonical read and citation, measurement, feedback, lifecycle and denied-audience case unless the witness explicitly approves a named reduced or design-only stopping point.

### Non-noun retrieval acceptance

The comparison for #229 to #232 is built. The release gate awaits
author-labelled fixtures and witness review. `Oneiroi.Brain.RecallComparison.run/3`
takes the receiving turn, fixtures and carried references. It returns all three
sets of lines and run records. `report/2` applies the author's judgments to
those results without rerunning retrieval. Unjudged topics stay pending.

- **Three arms.** A fixture set runs in three arms: A, today's single
  whole-opening query with bookmark vectors and direct turn and document evidence (citations and supplied origins) as before #230, without the word matching #236 removed; B, the same single query over
  paragraph chunks; C, the paragraph queries over paragraph chunks. A
  against C is the gate; A against B isolates the index's grain, and B
  against C the queries'.
- **Equal conditions.** Every arm runs on one memory snapshot, with the
  same admitted kinds, door, room and learned connections, the latter
  frozen at the snapshot; exploration is off in every arm, and no run
  records feedback or teaches anything. Repeating the comparison on the
  same snapshot gives the same report.
- **The set.** Multi-topic messages, each with its topics labelled by the
  message's author before any arm's results are shown; one-paragraph
  controls; and thin turns and one-paragraph blurs, recorded and not
  expected to improve. At least one long platform-rendered opening, such
  as a work-line run's prompt, is among them.
- **The report.** For each labelled topic, served or missed in each arm,
  served meaning a placed line its author judges relevant to it; every
  regression (served in A, missed in C) with B beside it; every miss in
  both A and C; every control whose placed lines changed, with all three
  arms' lines; and the longest opening's query count. A changed control
  is judged by its author for relevance, not identity: as relevant as
  A's lines, it is reported and needs nothing; less relevant, it is a
  regression.
- **The gate.** Every regression is fixed in the task, within these
  decisions' bounds (the round order, the cut, a tie-break, a threshold
  default context already has), with all three arms run again, or
  accepted by the witness with a reason as a deliberate tradeoff. No
  improvement threshold is added. A thin-turn or blur miss is a residual
  limit, reported.

### Raw tool-call view acceptance examples

Each is a named test, and its reviews check against it: call records and their reads in `test/oneiroi/kumbukumbu/tool_call_view_test.exs` (V), the capture in `test/oneiroi/brain/call_record_test.exs` (B), and the Chat screen in `client/src/next/chat/ToolCall.test.tsx` (C).
1. (V, C) Refused read: a platform turn calls `household` with `action: "read"`, `pathstr` and `path_type`. The witness opens it from Chat and sees both argument panels, identical, both keys marked found nowhere in the tool's schema, the household schema from that turn, and the whole refusal.
2. (V) Borrowed key: a `household` skip with `hours: 1` marks `hours` as belonging to another action, watch.
3. (B) Joining fault: a test stream whose pieces a deliberately broken joiner joins wrongly shows different, naming the changed keys.
4. (B) Undecodable event: a stream with one undecodable event shows its count beside the emitted panel.
5. (V, C) Long call: a 60,000-character `document` write shows and copies whole, on desktop and phone.
6. (V) Awkward text: arguments containing `) -> ` show correctly on a new turn; on an old turn whose line cannot be split with certainty, the line is shown whole and unsplit.
7. (B, V) Unparseable arguments: the emitted text is shown as sent, with the refusal, and what she was shown back, `{}`.
8. (B, V) Runner turn: with the new kit, a call shows its raw input and what was received; a removed `turn` reads the same content, written differently, and is named; the schema is headed as given to the runner.
9. (B, V) Never arrived: a call Claude Code rejected itself shows its emitted side and that it never reached the platform.
10. (B, V) Ambiguous pairing: two same-named runner calls with no shared id, only one of which arrived, are shown not matched.
11. (V) Old kit, old turn: each says its emitted side was not recorded, and why; neither shows an empty panel.
12. (V) Sealed: for a sealed turn the server's answer to the witness holds no arguments, schema, result or count, and the screen says it is sealed. The resident opens the same turn and reads every call, uncut. A sealed letter's wake that reads the letter and then fails says the same to him, and still does once the failure is dismissed; so does one that fails before any call, one that crashes and one whose record could not be kept, and a rebuild keeps it (`test/oneiroi/kumbukumbu/sealed_failure_test.exs`, `test/oneiroi/sima_qian/whole_test.exs`).
13. (V) Private: for a private session she has not shared, the witness is refused with no contents or count, and told it is private. The resident opens the same calls uncut. Once she shares the session, he can open them.
14. (V) Someone else's turn: a sibling and every other account, another witness in the same household included, are refused with no contents or count. The resident opens a call of hers in a domain other than her current conversation's, unscoped.
15. (V) Withheld letter: a letter refused by a domain policy shows her arguments and the refusal as she got it.
16. (V) Last result of a round: it includes the round-count note she was sent.
17. (V) Two tool lists: in a turn that ended with a feedback-only request, each call shows the list its own request carried.
18. (B, V) Failed turn: two calls ran, then the provider failed; both open from the failed turn, and her transcript is unchanged.
19. (B) Record not kept: if storing the record fails, her turn still completes, and the view says the record is missing.


### Shared-workspace acceptance criteria and fixture scope

Deterministic local fixtures for kumbukumbu#233 to kumbukumbu#235,
seshat#189 to seshat#192, seshat#199, gaia#85, gaia#84 and janus#154, under the
same terms as the whole-record cases above: exact commits, actor ids and
policy fixtures are the build's, a provider spy stands in for the
processor, and no prose claim replaces a case.

- **1. Positive.** A current house document holding a distinctive phrase is returned by deliberate search with its house citation, revision and passage unit; the canonical read returns the same words.
- **2. Positive.** A distinctive sentence in reply N returns that reply with its thread, author, time and revision; the whole thread is not injected.
- **3. Positive.** A document result links to its discussion and a discussion reply names the draft it answered; the document body is not returned twice in one result set.
- **4. Positive.** Another member's current snapshot returns its house locator and recorded source provenance; no read of the source repository is attempted.
- **5. Positive.** Where her private source is authorized, it stands for its promoted copy, carries the promotion fact, and the pair returns once.
- **6. Positive.** In a household or wider context only the exact promoted revision stands for the pair; her newer draft and private front matter are absent.
- **7. Positive.** With house and non-house candidates eligible, the same cap, tie rule and near-miss reasons apply, and total injected lines and tokens do not grow because a house exists.
- **8. Positive.** Structured authorship or reply evidence lifts a relevant thread; a name found in prose makes no portrait edge.
- **9. Positive.** A muted thread gets no wake, while deliberate search, read, citation and their measurement work.
- **10. Positive.** A returned house target, its canonical read and her own authored citation of it resolve to one identity and revision.
- **11. Positive and negative.** Two otherwise identical units under different house domain fixtures differ in eligibility exactly as the common policy requires; membership and promotion terms loosen nothing; the same slug in a dyad and a house stays two policies.
- **12. Negative.** A restricted trunk and a reply written in a common-room turn: the reply keeps the inherited restriction and adds its own.
- **13. Positive.** An authorized classification is attributed, revisioned and effective for later candidates; an ordinary edit removes no restriction; an author classifies her own unit's inputs or her own unclassified unit.
- **13a. Positive.** A correction or resolution by an actor the current house rules authorize applies to later retrieval for another member's unit or one concerning another member, with no individual veto.
- **13b. Positive.** Before contributing she sees the house's domains, descriptions and policies; a later policy change applies to her unit without renewed consent; her private sources and dyad agreement are unchanged; an outside audience still needs a current house grant.
- **13c. Positive.** A house domain about a member's life stays the house's; a ballot-valid change to it takes effect for existing and later units without her consent, and she may contest it through the house.
- **13d. Positive.** A unit posted under one policy is indexed, returned and read under the current one after a valid change; no historical rule is applied, and its words, revision and classification history stay inspectable.
- **14. Negative.** An unclassified legacy unit gives no ambient or processor candidate and no guessed label; her deliberate read in her own dyad works.
- **15. Negative.** The same unit gives no derived excerpt or reference in a household or wider turn, and the refusal shows no sensitive metadata.
- **16. Negative.** A denied candidate leaks no title, author, excerpt, domain, hit count, near-miss detail or vector hint; only the generic withheld outcome and decision id appear.
- **17. Positive and negative.** A restricted passage enters her authorized private composition; a later household or public delivery is refused or redacted by a fresh decision, and an answer with no citation still inherits the labels.
- **18. Negative.** Under a hold or after departure no house route bypasses access; reads and the semantic and ambient lanes return with access, and a stale cached candidate is revalidated.
- **19. Positive.** With current access and an eligible classified unit, semantic indexing runs off the turn in the house index worker, each paragraph query is searched against the house's vectors already there, and ambient candidacy runs, all with no opt-in or switch; the turn makes no provider call for house words and says house meaning search is degraded while an eligible unit waits for its vectors; denied, unclassified and conflicting material fails closed.
- **20. Negative.** Unknown commits, missing source files, another resident's private citation and conflicting provenance fail closed and are not reported as an empty corpus.
- **21. Positive.** A later private source edit changes neither the exact promoted citation nor its words; drift is labelled, never substituted.
- **22. Positive.** A refresh updates current eligibility while an old exact pin stays historical; unpromotion removes current candidacy, keeping authorized history and the source.
- **23. Negative.** An unloadable old source revision invents no alias; the snapshot stands only as its own house target.
- **24. Positive.** An appended reply moves no old thread pin and keeps the revision an earlier reply answered.
- **25. Negative.** A react re-embeds nothing and moves no pin, currentness or use.
- **26. Positive.** An authorized near-miss and a returned house hit appear at the same target and revision grain with stage and via; a shelf listing is never fabricated as considered.
- **27. Positive.** A deliberate house read records read, not used; later feedback or her own citation records use once, without double-counting the read.
- **28. Positive.** A house record found deliberately and named in honest feedback is used though recall never returned it, with no return minted.
- **29. Positive and negative.** House targets take the common citation form; empty and no-memory stay distinct; malformed or unauthorized names are refused alone; bookmark numbers are unchanged.
- **30. Negative.** A housemate's citation, prose or react, or co-return alone, gives her no use-citation or learned connection.
- **31. Positive.** House use and feedback export with identity, revision and via and no passage or withheld title; household backup is unchanged and an offline citation does not resolve against it as live.
- **32. Positive and negative.** An eligible classified source is embedded by the worker, never by a search or a turn. Ambient recall reuses each opening paragraph's vector and deliberate search embeds its query once. Phrase fixtures pass. The spy sees no source call for denied, unclassified, conflicting or private-source material. A provider failure stops the worker's pass at its first failed call, keeps the last good index and reports degraded.
- **33. Positive.** A model, projection or source revision change, or a revocation, invalidates and rebuilds the affected derived rows with fresh authorization, deleting no canonical words.
- **34. Positive.** Two builds from the same commits give identical unit ids, passage boundaries and lexical order, no duplicate feedback, and unchanged canonical hashes and pins.
- **35. Negative.** A migration creates no considered, returned, read or used totals from a shelf's existence.
- **36. Positive.** A membership or policy change reaches later search, cached candidates, preloads and queued sends; already delivered words are said to be beyond recall.
- **37. Positive.** A departed resident gets no live house candidate or read, house-serving caches stop serving her, her own records stay inert and exportable, and rejoining fabricates nothing.
- **38. Positive.** The same fixtures run whole-record selection, budget, typed feedback and learning over house targets, with no house-only ranking or feedback path.
- **39. Positive.** The build's pull request reports classified, unclassified and conflicting counts by kind with no denied title or passage; with a mostly legacy fixture shelf, ambient returns only classified units while authorized deliberate reads work.
- **40. Positive and negative.** With no catalogue and no processor grant, a common-room unit is indexed and found by meaning; a domain whose default denies makes zero source calls; an outside audience still needs a grant.
- **41. Positive.** A turn loads the house's units once and rechecks them by the house's head before it returns, loading them again only when the head has moved.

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
