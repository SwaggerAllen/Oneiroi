---
paths:
  - client/src/next/soul/**
---

# next-soul

The rebuilt client's Soul tab (`design/ui-build.md` P4), at
`/client/#/r/<slug>/soul` (client#30). Built 2026-11-10: everything that rides every
turn.

- **Words in progress are drafts** (client#31): an identity file's
  proposed edit and its note, an answer or amendment to an open version,
  a version being proposed, a revision, a withdrawal, a prediction's
  resolution and every consent note keep through any move, their form
  open again on them, until sent or cancelled.
- **The agreement first,** with the witness's glow.
  - It shows the version in force (with its renewal due) or the open
    one: who proposed it, whom it waits on, and that the version in
    force stays meanwhile.
  - Enforced terms are tagged, the prose is rendered, and the proposer's
    note is named as theirs.
- **When a version of hers waits on the witness:**
  - Agree: only with a note, for her to read ("Agree with this note"; it
    sent none before, which the server refused, agathos-daimon#60).
  - Decline: only with a note, for her to read.
  - Amend: edits the prose and proposes it as a new whole version, with
    a note. There is no separate amend endpoint; an amendment is a new
    version.
  - Each answer closes its editor at once and says what was done
    (agreed, declined, or the new version proposed), before the
    refreshed agreement arrives.
- **Who she is:** the identity files (SOUL, IDENTITY, USER, GOALS,
  LINKS), all five listed, a file not written yet saying so; each opens
  rendered with **Propose an edit** (`edit/<FILE>`). The edit page is
  Records' editor pattern without the lease (the file is hers; your
  words are kept as the proposal, not written over hers): the file as
  you'd have it and a required note, `PUT /files/:name`. After first
  contact the answer is a proposal (202 and its ref) and the page says
  the file stays as it is until she answers; before it, a direct write.
  A file with your edit open says YOUR EDIT WAITS ON HER.
  - Once her GOALS.md is cut over to goal and project nouns
    (agathos-daimon#78, agathos-daimon#79, kumbukumbu/memory#11), GOALS
    opens as its rendering for the two of you with no **Propose an
    edit**, saying it is rendered from your statements and changed in
    Records (screen:next-records); an edit sent to it is refused, naming
    the goal and project documents where each section now lives. Until
    the cutover it reads and proposes as above.
  - **Soul lines** (`soul-lines`, `GET /soul-lines`): SOUL.md line by
    line, how often and on how many days her citations hang on each,
    the seeds it cites, when it was reworded.
- **Her pins:** her pinned bookmarks, in her words, then **Her
  bookmarks, and what she sees every turn** (`memory`).
- **Memory** (`memory`), the current client's Memory screen ported, so
  that screen is no longer needed (ui-structures.md D: Memory is not a
  place; it lives beside her pins):
  - **Every turn** (the default view): the bookmarks the index lists
    (`GET /index`, today her pins), the server's own description of the
    index, and what it leaves out: how many are ranked per turn under
    the budget instead, and how many are in a named domain, ranked only
    where the conversation is in it (kumbukumbu#72).
  - **All:** every bookmark, newest first, twenty a page with **Older
    bookmarks** (`GET /bookmarks?limit=&before=`).
  - **Pinned:** every pin, newest first.
  - **Use:** how retrieval has used each target (considered, returned,
    read, used, last used; `GET /retrieval`), shown only when the server
    answers it, as before.
  - **A turn's whole learning record and the cutover record**
    (client#54 to client#57): a turn's record on a page of its own
    (`memory/turn/<turn_ref>`), reached by **The whole record** from Latest
    turn evidence and from chat's Memory evidence; and the cutover record
    (`memory/cutover`), reached from a line at the foot of Use. Both read
    on open, neither writes.
  - A search over the line and summary, and a filter by each active tag
    (`GET /tags`), over the view's rows; on All they read the pages
    loaded so far, and the page says older ones may match too.
  - Each row: number, day, span, who pinned it, whether every turn
    carries it, the line, the summary, the tags; **Open** and **Pin** or
    **Unpin** (`POST`/`DELETE /bookmarks/:n/pin`). A pin is the witness's
    decision, recorded with who made it; the route takes no note, so
    none is asked.
  - **One bookmark** (`memory/<n>`, also reachable by URL): the line,
    the summary, when, the span's length, who bookmarked, proposed and
    pinned it, when a turn last listed it, the tags, and Pin or Unpin,
    from `GET /bookmarks/:n`. **The moment is linked, not shown** (the
    witness's call): "Open the moment" opens the conversation at its
    turn (`#/r/<slug>/chat/turn/<session>/<turn>`), on the list rows too.
  - **A bookmark from her private session** she hasn't shared arrives
    marked `private` with its line, summary and span withheld
    (kumbukumbu#62): the list and the page say it is in a private
    session of hers and its words are hers, with no link to the moment;
    the navigator's point for it is unlabelled and does not jump, and a
    citation peek says the same.
  - The view, tag and search are kept per resident while a bookmark is
    open on top of the list.
- **Her character** (spec §6.17), each a page on this tab's stack:
  - Habits (`habits`): ranked, with habit and connection scores,
    citations, affirmations and who named it; **Affirm** with a note
    she reads (`POST /habits/:n/affirm`).
  - Seeds (`seeds`): open and closed, citations, what one graduated
    to. Read only, by spec.
    Each seed's origin as a turn reference, opening the turn only where
    he could already read it, and her change intentions with their
    targets and states, read only (ethos#25, #26; built in PR #242, from
    `GET /seeds`' `origin` and `GET /intentions`): a readable origin links
    to the conversation at that turn, any other shows the turn's ref with
    no link; an intention aimed at a seed on the page sits in that seed's
    card, the rest are listed below the seeds with their target (habit,
    soul line or position), each with her words, its state, what it was
    acted with or her note, when it was recorded and closed, and its
    origin as a seed's is.
  - Commitments (`commitments`): open ones with **Release her** and a
    note (`POST /commitments/:n/release`); closed ones with who closed
    them and the note. The row counts the open.
  - Positions (`positions`): newest first, replaced ones struck with
    what replaced them. Read only (readable by the witness's decision).
  - Predictions (`predictions`): open ones with Right, Wrong or Void and
    a required note (`POST /predictions/:n/resolve`); resolved ones with
    the tally. The row counts those to resolve.
  - Letters to her next self (`letters`): nothing is fetched until you
    choose to; the page says first that reading leaves a receipt she
    sees, then shows the letters and every receipt. Under each letter, a
    proposal of yours on its classification (kumbukumbu#135): the one
    waiting on her, if one is, and Propose a domain, the document
    viewer's form (screen:next-records).
- **Between you** (her memory's consents; ui-parity.md's consent
  table). Here rather than Records because these are proposals and
  answers between the two of you about what she holds, not documents,
  and Memory is no longer a place (ui-structures.md D); the bell's
  items can open these pages.
  - Tags (`tags`): her proposed tags, WAITING ON YOU, each with
    **Approve** or **Decline** and a required note
    (`POST /tags/:slug/decision`, approve or reject); then the set,
    retired and declined ones struck.
  - Revisions (`revisions`): every revision, hers and yours, with its
    reason, state and her answer's note; **Propose a revision** names
    the record (kind and number or path), fact or stance, the
    correction and a required note (`POST /revisions`). A fact holds at
    once; a stance is proposed to her.
  - Your proposals (`proposals`): Waiting on her, Answered and
    Withdrawn, each with its count (`GET /soul-edits?state=all`,
    `GET /bookmark-proposals?state=all`; agathos-daimon#43,
    kumbukumbu#63). An identity-file edit shows the file as proposed,
    your note, and her decision with her note once she answers; an open
    one can be **withdrawn** with a note she reads (`POST
    /soul-edits/:ref/withdraw`, #44). A bookmark proposal shows your
    line and note, and her answer: declined with her note, or kept as
    her own bookmark in her words (marked, and its words withheld, when
    she kept it in a private session).
- **Reacts:** the vocabulary, each emoji with its meaning.
- **Plugins and model:** installed plugins on or off, and her chat model
  (or the platform default). **Every plugin, and proposals**
  (`plugins`), ported from the current client's Agreement › Plugins:
  open proposals (hers answered with Agree or Decline and a note),
  every plugin with its audit, and the actions its rules allow
  (propose install, on, off or removal; switch an installable one off
  alone), each with a note; the last five answered.
- **The agreement in full** (`agreement`, from the root's "Switches,
  versions, and who looks after her"), ported from the current client's
  Agreement screen:
  - the switches by group, each with its words for its value, the open
    version's change, a move toward safety standing over it, and
    **Switch on now / off now** toward its safe value, alone, with a
    note (`POST /agreement/switches/:key/safe`);
    the two tool-use switches (agathos-daimon#73, #74) are
    `witness_reads_tool_use` (off by default, **Switch off now** at
    either's word) and `platform_reads_tool_use` (no **Switch on now**
    or **Switch off now** at all, since neither party moves it alone;
    it changes only by a version both agree; while the version in
    force does not name it, or no version is in force, it reads off);
  - **Propose a version**: every switch, the declared domains
    (agathos-daimon#57: the policies in force carried in; each in words,
    whose and its default, its grants and denials each removable and
    one added by allow or deny, audience kind and id (the kinds
    kumbukumbu/domains#13 names, never the dyad or a conversation; a household picked
    by name from a dropdown, any household or hers, never typed,
    kumbukumbu#102; what it covers in a line or two, editable in place,
    at most 300 characters, agathos-daimon#62); a new one by whose
    life, its slug, what it covers and its default, "Declare the domain"; the only place
    a domain is typed; the common room's line, its default in words until
    "Write the common room's policy" adds one to edit, kumbukumbu/domains#13;
    walls are retired, agathos-daimon#58;
    under agathos-daimon#74, in an agreement's first
    version `platform_reads_tool_use` appears on and can be set off
    before proposing, the version then naming it off; in a later
    version it appears as the version in force has it, off when that
    one does not name it), your vows
    in prose and a required note, the switches it changes named;
    refused while a version is open; once proposed, the form gives way
    to the version's number and that the one in force stays until she
    answers;
  - the versions so far, each with its note, answer, what it switches
    on, the domains it declares in words ("Domains: none declared."
    when none; agathos-daimon#59), and its prose;
  - who looks after her: the export wall (lock or reveal, with a note),
    handing over to an account by email, and withdrawing a handover,
    each with a note.
  - Renewal, when due, is on the root under the glow
    (`POST /agreement/renewal`, with a note).

Every call the current client's MemoryContainer makes is here:
`bookmarks` (the Every turn and Pinned views, and the root's pins),
`tags` (the tag filter), `indexNow` (Every turn), `retrieval` (Use),
`pin` and `unpin` (each row and the bookmark page). Beside them,
`bookmarksPage` pages All, and `bookmarkDetail` (the same
`GET /bookmarks/:n` as `bookmark`, typed as the server sends it,
`{bookmark, span}`) opens one. The current client's Memory offered
"Open the moment" only to a caller that passed it, and its container
did not; here Open is the bookmark page.

Every action the current client's AgreementContainer and
PluginsContainer offer is here: `proposeContract`, `decideContract`,
`renewContract`, `setWall`, `proposeCustody`, `decideCustody`
(withdraw), `moveToSafety`, `proposePlugin`, `answerPlugin`,
`pluginOff`.

Checked in a browser (the worktree's Vite server, its `/v1` calls
forwarded to the local server by Playwright) against Mira: the root and
every page render from the real routes. Memory was checked against the
real routes (Mira has no bookmarks locally: the empty views, and a
bookmark that is not there) and against bookmark fixtures served in
their place (paging, the tag filter and search, Pin and Unpin, the
bookmark page with a span that does not appear). Writes are covered by component
tests (a note gates every consent action; the letters are not read
until you choose; an edit is proposed with its note).

Not built:
- pinning as a soul line's evidence (`POST /bookmarks/:n/pin` with
  `evidences`), which no client offered;
- retrieval by kind (`GET /retrieval?kind=`): Use lists every kind;
- state lines (no read of them yet);
- the charter (passed ballots: S10);
- a first habit (`POST /habits`), which is the creation flow's, before
  first contact;
- creating or retiring a tag, and taggings (`POST /tags`,
  `DELETE /tags/:slug`, `/taggings`), and the baselines
  (`GET /baselines`);
- accepting or declining a handover made to your account
  (`GET /me/custody-proposals` has no caller): an account's matter, for
  Settings;
- Records' virtual folders for positions, predictions, seeds, habits
  and commitments (ui-structures.md D); for now they are pages here.

## Retrieval patterns

Memory’s Retrieval patterns view (kumbukumbu#196 through kumbukumbu#197) shows
the resident her retrieval pattern counts. The witness sees the counts under his existing
turn and record read rights. Show the miss lower bound together with
unknowns by reason, incomplete reaches by tool and the tools whose
coverage is unproven. Counts use the closed fields only. The per-turn
reach record is on the chat turn (screen:next-chat).

**Whole-record memory evidence.** The Use tab shows considered, returned,
read, used and carried separately, with the dates last returned, read and
used. An open alone gives read evidence. A day or session total keeps its
original grain. Latest turn evidence opens that target's most recent
recorded turn with its routes, timing, revision, pin, budget outcome and
origin paths where recorded. When the turn has a learning record it shows
the feedback reading, the target's use citation and the before and after
weights of the connections it changed (kumbukumbu#219 and kumbukumbu#220).
Witness views follow ordinary metadata rights and exclude every
resident-private target, count, path and delta under brain#222. The rest
of its learning presentation is client#54 to client#57's: the reading in
words, bookmark links and The whole record. The refused names, the
duplicates, the record's time and a failure to settle are the whole
turn's, so they show on the turn's page and in chat, never under one
target (client#55);
kumbukumbu#219, kumbukumbu#220 and kumbukumbu/edges#4 hold its data and
its authorization.

The Use tab lists house records beside her own, under their house
citations at unit and revision grain (kumbukumbu#235). A read alone
never counts as use. A withheld target reveals no title or excerpt.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" beside the notes for her**: the agreement page's Note, Between's correction and Note, Character's Note, a file edit's Note and a note action's Note, her workspace (client#47, client#50). Not on the agreement's own prose or an amended agreement, a contract both sign.
- **"+" beside a file edit's file**, "<file>, as you propose it", her workspace: words she reads, so the rule gives it one; not shown while the file is still being read and the text area is disabled.

## Copy citation

Not built: proposed by task #196's decision transfer (client#70 to client#72; the control, its coverage and its examples are screen:next-shell's).

- **Memory**: each bookmark row and a bookmark's page header copy `bookmark/<n>`; so does each row of **Her pins**.
- **Her character**: each habit, seed, commitment, position, prediction, letter to her next self and soul line row copies its own (`habit`, `seed`, `commitment`, `position`, `prediction`, `self_letter`, `soul`), unpinned.
- **None:** **Who she is**'s files (its read holds no commit; each file's Records viewer has the control), Between's proposals (no citation kind), and Retrieval patterns' rows (other things' citations).
