---
paths:
  - client/src/next/records/**
---

# next-records

The rebuilt client's Records tab (`design/ui-build.md` P2, first half),
at `/client/#/r/<slug>/records` (client#30). Built 2026-11-10.

- **The tree.**
  - One folder per kind with documents, plus any kind she owns.
  - Each folder says whether it is hers, how many documents it holds, and
    WAITS when a gate proposal of hers is open on it.
  - The gear opens the folder's settings.
  - A tree whose read failed says so in its place, "The records could
    not be read: <why>.", with **Reload**; what was shown before stays
    (2026-12-13, screen:next-house).
  - **Sort** (the witness, 2026-11-11): Recently updated by default,
    then Least recently updated, Newest added and Name. Files order
    within their folder, and under a date order the folders follow
    their newest (or oldest) file, so the latest change is at the top.
    Each file shows the date the order uses: its last write, or when it
    was added under Newest added; today's by the clock. The choice is
    kept on this device.
  - Inside a kind, every folder below it is a folder in the tree (the
    witness, 2026-11-12: research passes were impossible to navigate
    flat): a research pass (`research/<n>-<question>/`), a
    correspondent's thread or a wiki's pages each fold into one row with
    its count, closed unless it holds the open document, nested as deep
    as the paths go. Subfolders come before files at each level, both in
    the chosen order; a file shows its own name.
  - `#/r/<slug>/records/dir/<path>` opens the tree with that folder, and the kind
    holding it, expanded (brain#90: a held item's ask links a folder).
  - Unshelved files are counted.
  - On a wide screen the tree stays beside the page; on a phone the page
    takes the screen, and Back pops the stack.
  - The viewer and a record's history keep a back bar at the top however
    far down the page is read (2026-11-17): "‹ <where it goes>" steps back
    one (a record by its name, a folder by its own), and "Records", when
    that step is not already the root, goes straight there.
- **The viewer** (`doc/<path>`):
  - The citation the document is cited by, its version count, when it
    was written and by whom, and its title.
  - The one document screen's parts (screen:next-house, 2026-11-23): under
    the citation, **Part of task #N · title ›** for each house task it
    belongs to, or **+ Start a task from this** and **Add to task ▾**;
    at its foot a floating bar with its one thread (count and last post;
    it opens the thread sheet: hers, and the house's once shared) and,
    when a review of it is open for you, **Review** with Approve, Ask for
    changes and Decline. The house's records show the same on a house
    document.
  - Its markdown, with her citations as chips. **Citations you can see**
    shows the generated citations after the writing turn's use is
    settled. Each chip opens a record you can already read
    (kumbukumbu#185, kumbukumbu#186).
  - What it cites: resolved now, and struck through with the reason when
    unresolved.
  - What cites it: read for both `<kind>/<name>` and `<kind>/<name>.md`.
  - Following a citation pushes onto this tab's stack.
  - **Propose for C0** (screen:next-succession, 2026-11-25), while her
    succession's preparation is open and C0 is not frozen: a card under
    the classification line, showing the record's citation
    (`<slug>:<path>`). It proposes the whole record by that citation,
    nothing else: no label, no selected stretch (the witness,
    2026-11-26). It reaches her with your name and the date; she accepts
    it or not. A dry run is marked.
- **Citations** follow the server's grammar (Oneiroi.Seshat.Citations):
  - `<slug>:<kind>/<ref>`, the resident's own slug only;
  - a record kind (bookmark, position, …) names a record;
  - any other kind names the document `<kind>/<ref>` (`.md` added when
    there is no extension; keepsakes, root files and goals at the root).

  Built (apsu#63, apsu#65, client#38): the server's whole grammar,
  held to the shared table (`client/src/next/shell/citation.ts`), so
  house, succession, housemate, server-qualified and code citations
  are chips too (in-app where a route exists, the code host's address
  for code, unlinked otherwise); a kind the grammar doesn't know, and
  anything in code, is plain text; pins and anchors are kept.
  (Proposed, seshat#146 and seshat#152, not built: following shows the
  server's notices (changed since the pin, followed from, archived or
  removed, anchor not found), and an unresolved citation shows its
  reason in the server's words.)

  The same rule drives Chat's chips and peek. A record kind opens as a
  peek over the tree (`cite/<kind>/<ref>`). A bookmark's peek
  (kumbukumbu#99) reads "Read it in the conversation ›" (the chat at its
  turn, Read on past it; not for a private session's bookmark) and the
  bookmarked turn's domain, "Domain: …", which opens the chat's picker:
  a dropdown of the declared domains, Move it, and To the common room.
- **Folder settings** (`folder/<kind>`, ui-structures.md D):
  - who edits;
  - whether it waits on the witness;
  - whether it may cite;
  - any open gate proposal;
  - how things arrive: the routes landing in it, with their profile.
    Profiles and keys stay in Settings.

- **History** (`history/<path>`, seshat#54): every version newest
  first, with who, when and the note. One opens as a diff against the
  file now (insertions and removals marked) with "Revert to this draft"
  (a restore, a new commit; seshat#54) and an optional note; a restore
  that needs her consent says it was proposed to her. A version
  overwritten before the repository's next commit is listed, and says
  its words weren't kept. Publishing (seshat#85): a line under the path
  says whether the file is published to the household and at which
  commit, the published version is marked "· published", and on a file
  of your own name-folder each committed version offers "Publish this
  draft" when it is after the published one, "Already published" greyed
  out otherwise. Her files are hers to publish (`document_publish`).
- **Edit** (`edit/<path>`, seshat#55): the editor takes the lease on
  opening, renews it with the draft each minute while you type, and
  releases it on save or close. The bar says when she is waiting on the
  file, and if her write took the lease, that the draft is kept in your
  own folder; the editor then stops taking input. What you wrote is a
  draft (client#31): leaving the editor, the tab or her and coming back
  finds it over the file as saved; Save or Discard clears it. A
  document being added or a conversation being pasted keeps its words
  the same way.
- **Reacts on the record** (kumbukumbu#61), from the shared vocabulary,
  and a note when the file is open in an editor or she is waiting on it.

- **Download, move, remove** on a record: Download saves the file;
  Move sends it to another path, and so another kind (seshat#39; mail,
  feeds, correspondence, journal, memory, originals and scenes stay where
  they are, and the server refuses a taken path); Remove asks twice and
  only shows on scratch and human documents (seshat#33), and returns to
  the tree.
- **Its domain, and your proposal** (seshat#102, #103): under the
  tools, her classification (the domain and whose life) or that its
  birth decides, and a proposal of yours waiting on her. Propose a domain
  opens a dropdown of the declared domains and the common room (never
  free text, kumbukumbu#90), whose life when a domain is picked, and a
  note she reads; it waits on her answer. A refusal is the server's
  line, by its check. The same form proposes a classification of a
  journal row, a letter or a letter to her next self (kumbukumbu#135),
  under each on the time tab's day, in Mail and the chat's letter
  wakes, and in her letters to her next self (screen:next-time,
  screen:next-mail, screen:next-soul); those show the proposal waiting
  and no classification, since the records do not carry one to the
  client. None of the three is a record in this tab: a journal day file
  here is a document, classified as one.
- **Corrections and memory reports** (seshat#134 to #141,
  gaia#67, #68, kumbukumbu#147). The viewer shows a corrected
  document's Corrections line, and History keeps the words each
  correction replaced. On a document or record of hers, **Propose a
  correction** takes the exact words from the version shown, the new
  words, a reason from the closed list (seshat#138) and his account, and
  shows the platform report exactly as it will be sent before it goes; it
  waits on her answer, and a refusal (the record moved, not a fact, not
  hers to correct) is the server's line by its check. On his own
  `human/` document, **Correct** lands in place the same way, with no
  proposal. A record of a moment (a journal row, a scene, a bookmark, a
  message, a letter she sent) shows its annotations beside its words. A
  save from the editor to a document of hers tells her (seshat#137).
  Her filings are listed and each reads whole: both parts, the platform
  report as sent, its status and, for a correction, whether its notice
  has been read.
  *As built* (2026-12-11): **Memory reports** at the top of the tree
  opens `reports`: the filings, hers and his, newest first, each with
  its notice's read state and opening `reports/<n>`; his corrections of
  hers with where each stands and her answer's note; the notices both
  ways, unread first, his own unread one with **Mark opened**. No
  consent is listed or given here: a report goes with its account
  whatever the domain (gaia#68), and a domain owner's consent to such a
  report is a separate decision, not made here.
  Listing
  marks nothing read; reading a filing whose notice is his opens it,
  and the bell is read again. **Correct** shows on a `human/` document
  and **Propose a correction** on every other document and on a
  bookmark's peek (not a private session's); the server refuses what is
  not correctable, by its check. It binds to the version the record's
  annotations read answers with the record shown, and with none offers
  no form. Preview sends nothing; its text is shown as the server gives
  it, and the confirm sends the same body; any edit drops the preview.
  A record moved past the version shown (409) is read again. The
  viewer and a bookmark's peek list the record's annotations; a journal
  day or scenes day document carries them in its own text, from the
  server. Not built: annotations beside a message or a letter she sent,
  which live in Chat and Mail rather than this tab.
- **A filing's effect** (seshat#185 to #188,
  kumbukumbu#226 to #228). The preview of **Propose a correction** and
  of **Correct** shows the server's effect line beside the platform
  report: the family (`applied`, `shown_beside` or none), what will
  change and in which domain, and for an in-place correction that the new
  words take the document's domain. `reports/<n>` gains an **Effect**
  block for every filing, hers and his: the family; the state
  (`open`, `inactive`, `active`, `withdrawn`, `applied` or
  `no_effect`) and since when; each move with when and by whom; and
  how many times it has acted, the last turn it acted in and which
  records and how, or that it has not yet acted, never worded as a
  success; each active period shown; a record change reads `applied`
  with what changed and where, and no count. On a filing of his own,
  **Withdraw**, **Restore** and, for one filed before effects,
  **Activate** (previewed first, as a filing is) are offered by its
  state; her filings show none of them, since only the filer moves an
  effect. A refusal is the server's line, naming the state.
- **Add a document of yours** (`new`, top of the tree): a name and its
  words, written in your folder, human/<your name>/ (seshat#81), which
  she reads and never edits. The first time, it asks the name you go by
  (gaia#45) before anything else. A record
  just written or moved is read again for a moment until it is
  registered.
- **Import a book** (`book`, under Add a message, seshat#98; the
  witness, 2026-11-19: an upload button, his alone): a DRM-free EPUB and
  its rights note (public domain, shareable in the house, or bought
  DRM-free), a caveat optional; Import it sends the file and opens the
  book's manifest. The page lists her books with how far she has read
  each and her place. The book lands in books/, a chapter a document,
  shown in the tree like any folder. Not built: removing a book, and
  reading it in the client beyond the documents themselves.
- **Add a message** (`paste`, under Add a document, client#190,
  seshat/library#25 to #34). Choose a new conversation (who it is with, and a
  title, optional) or one already there; From, a plain line of text;
  Written, a text field with the browser's offset and a Now button; an optional link;
  the text. The server builds the message's section and places it in
  written order; the document opens on the first add. States:
  - *Batch warning* on text that looks like several messages, "about n",
    with "It's really one" for this text only; Add stays enabled.
  - *Duplicate*: "Already in this conversation (<from>, <earlier
    written>). Add anyway?" inline above Add, with **Add anyway** (the
    refused submission resent with the confirmation) and **Cancel**
    (the draft kept); editing any field closes it.
  - *Taken*: "A conversation at <path> already exists. Add this message
    to it?", which switches the target and resends.
  - *Busy*: Add disabled, `aria-busy`, "Adding…", Ctrl/Cmd-Enter
    ignored, until the answer; the busy words, or after no answer "No
    answer came, so this may already be added. Try again: it won't be
    added twice.", the draft kept.
  - *After an add*: text and link cleared, the conversation kept, From
    switched to the other party, Written kept and selected, focus in the
    text, and a polite live region "Added <from>, <written>.", with
    "(placed before n later messages)" or, for a hand-edited document,
    "Added at the end: this conversation was edited by hand at line N,
    so it couldn't be placed in order."
  - *Refused*: nothing cleared, focus on the message that explains it.
  - Add stays visible while a long conversation scrolls. Without her
    human-correspondence kind, the form explains what is missing.
- **A message in the viewer** (client#191): in a
  human-correspondence/ document, each message section's marker line is
  not shown, and its added line reads as plain small text without its
  `<sub>` tags; the file is unchanged.

Checked in a browser on the local server: an edit saved with a note, the
history with a diff against an older committed version, a restore, and a
react. The lease being taken by her write is covered by the server's
tests, not yet seen in a browser.

Not built:
- the database-backed folders (with the readable copies,
  records-in-repo.md);
- ballots;
- proposing a kind change from the settings.

## Tool-surface records

Her witness can read surface changes and proposals under `surface/` in
her resident repository (brain#195, brain#196). These show action
and change provenance, or a proposal's kind, pair, weeks and disposition.
Private co-use rows can appear only in a qualifying free-time session's
words and in the copy she chooses to share. Surface defaults, selections
and consent are changed by her tool calls.

Open **Noun documents** in Records (kumbukumbu#203 to #213, seshat#175). Her noun documents
take the place of the portraits folder: each noun opens with its kind, its
name and aliases, whether it is a placeholder or a full document or
retired, her summary labelled as her current reading, its observations
(each dated, with its source, its recorder, an inference marked, a
superseded one marked beside what superseded it, a disagreement shown as
held), its links and backlinks, and its history under the one label every
reader sees. The witness's view shows only the parts his reads reach,
with nothing marking what is absent, and offers no control that writes a
noun but his own statement's on a goal or project (below). The witness decides proposed kinds in the list.

On a goal or project (kumbukumbu/memory#4 to kumbukumbu/memory#11,
agathos-daimon#78), goal being a kind beside project, the document shows
three kinds of words, each labelled as what it is: the witness's
statement under **Your statement** (each part named, what it is, why it
matters, done looks like or status, his, dated), quoted candidates (his
words in quotation marks with the cited turn, labelled not confirmed by
him, confirmed, rewritten or dismissed by him), and **Her observations**,
each part showing its domain (kumbukumbu/memory#9).
There the witness's view offers the controls for his own statement and
nothing else: **Change**, **Withdraw** and **Set its domain** on each
current part, a part picker with **Write this part** (or a status picker
with **Set status**), **Accept** or **Decline** on her proposed wording,
**Confirm**, **Rewrite** (the candidate's words to edit, and a domain
choice of the common room and his declared domains, preset to the
candidate's own domain and whose life it is, sent with the rewrite) or
**Dismiss** on a live candidate, **Adopt as
yours** or **Decline** on a line she wrote that the migration offered
him, **Sign off** on the side she proposes for a part of his on a split,
**Merge with** another goal or project that carries his statement, and
**Split this merge** on a merged one. A status part offers no **Change**:
it changes only through the status picker, which asks what replaces it
when he sets it replaced. The noun list opens with **Your GOALS.md
list**: his goals and projects and his framing in the order he keeps,
with **Up**, **Down**, **Take off the list** on a goal or project and on
a framing part he withdrew (shown as withdrawn), **Add** for each goal or
project with a statement not on it, each framing part's words with its
domain (the one his narrowing left it) and **Change**, **Withdraw** and
**Set its domain**, **Write framing** for a new framing part, and
**Start a goal or project** (a name, goal or project, its first part,
and a domain choice for the name and first part together, the common
room or one of his declared domains, preset to the common room), each new one
joining the end of the list.
Under **Lines she wrote, offered to you** it gathers every line of hers
the migration offered him and he has not answered, framing lines and
lines on each goal or project alike (each naming the goal or project it
is on), with **Adopt as yours** or **Decline**. A refusal shows its own words above the page.
A domain choice offers only the domains the agreement declares as his
(another person's the server refuses him); a form's words stay until
the act succeeds, then it clears and closes.

**Events** (kumbukumbu/memory#12 to kumbukumbu/memory#24,
seshat/memory_reports#5; built in PR #486). Event is a kind. An event's
page carries an Event card above her current reading: whether it is
one-off, recurring or irregular, its zone and whether its notice is
quieted; its time or its pattern in plain words with each version and
its validity (a version ended before its own start reads as never in
force, ended before it took force, never as a range running backwards),
a corrected, proposed or inferred one marked; and its occurrences,
each with its derived time projected into the dyad's zone (the event's
own beside it when they differ), its status (due, moved with the time
it moved from, cancelled, not generated since, joined, retired) and its
observations in before, during and after order, a placement marked
apart from an explicit attachment and an observation about several
occurrences marked as one of a set. A past occurrence reads as due
unless an observation says more. A retired event is marked retired.
The witness's view shows only the parts his reads reach, an occurrence
he cannot reach being absent, and the card offers no control that
writes an event.

## Tool-use counts

Open **Tool-use counts** in the Records tree (brain#214, agathos-daimon#73). While
`witness_reads_tool_use` is on in her agreement in force, her witness
reads her tool-use counts here at their own grain: by day, family,
action, read or write, outcome, turn kind and model, nothing finer than
a day and nothing of a call's words. While it is off, or no version
names it, the view says the agreement does not give him this read and
shows no count. A count is never shown as a score or set beside another
resident's. Filter the snapshot by any displayed field or refresh it to read again.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" in the records editor and in Add a document** (client#47, client#50), her workspace. The editor's is not shown while its text area is disabled: before the file loads (an Insert then would save a draft of the citation alone, hiding the file's text, and Save would write it over the document) and once the lease is taken.
- **"+" on her witness's words on a goal or project** (client#47), her workspace: "Its words" when he starts one, "Write this part" and "Change" on a statement part, "Write framing" and "Change" on framing, and "Rewrite" on a quoted candidate. "Set its domain" (a setting's value) and the name (a single line) have none. Insert only fills the box; Save sends it. Two limits: the picker offers no goals, projects or other nouns, though they are what a statement cites most, so a noun citation is still typed; and the Nouns screen shows saved words as plain text, so a citation there reads as its raw string, not a link, as a typed one already did.
- **No "+" on a memory report's exact words, its correction or its account**: the exact words must match the version shown, the correction says exactly what the record should read, and the account is the platform's to read and carries no citation.
- **Propose promotion on the viewer** (client#51): when a citation opens one of her documents here and it reads `promotable`, her witness sees **Propose promotion** under the document's title; the page's address carries no pin, so the letter names the commit the reach read answers.
- **Chips naming this server** link as their short form does (client#46).

## Copy citation

Built in PR #511 (client#70 to #75). See screen:next-shell for coverage and examples.

- **The viewer** (`doc/<path>`): its header copies her document, a root document, a journal or scenes day file, or an outside copy (`external/web/`, `external/doc/`), at the commit its read answers, shown beside the control. For an outside copy that commit is her repository's, at which the shown copy stood; the upstream commit in its frontmatter is never copied.
- **History**: each version row copies the document at that row's commit; a row with none is disabled, "This version isn't committed yet".
- **Nouns**: a noun's page copies its noun in its header, and each alias, statement part, quoted candidate and observation shown on it its own, unpinned; each row of the noun list and of the goals list copies its noun.
- **The peek** (`cite/<kind>/<ref>`): The document body shows the current words (client#38). For a pinned citation the header says `Cited at <pin>` and copies the original target at that pin. Otherwise it says `Showing <commit>` and copies the target at the commit the follow opened (seshat/citations#4). A record copies unpinned.
- **None:** the tree's rows (a listing holds no commit; the viewer each opens has the control), a memory report's rows (they name a subject, whose own view has one), and a noun's backlinks and history rows (other things' citations).
