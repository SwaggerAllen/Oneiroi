---
paths:
  - client/next.html
  - client/index.html
  - client/src/next/*.tsx
  - client/src/next/shell/**
  - client/src/next/state/**
  - client/src/next/live/**
  - client/src/next/theme/**
---

# next-shell

The rebuilt client's shell (`design/ui-build.md`, phase P0), served at
`/client/` beside the current client until parity. Built
2026-11-10:

- **Theme.** `derive(seeds)` turns three seeds (ground, her colour, his
  colour) into every colour token, and runs the readability checks:
  - text contrast;
  - her colour and his kept apart in hue or lightness.

  A test pins the decided palette. The tokens are a vanilla-extract
  contract set as CSS variables on the document root, so portaled
  sheets see them too. Fonts are bundled (Fontsource), not fetched,
  under the server's CSP.
- **Shell.**
  - The header carries:
    - the subject's name and initial, with the connection dot;
    - the presence line (main thread only: queued, thinking, writing,
      a tool's name, each with its timer; last reply when idle). It is
      the subject's own: another resident's turn never shows on her
      screens, and leaving a resident's chat ends her indicator;
    - her runner's chip, when her turns run on one (brain#158), to her
      witness alone: a dot and "Runner online", "Runner offline since
      HH:MM", "Runner limited until HH:MM", with "· holding N" while it
      holds turns. Read from `runtime` every minute and at once on a
      settings notice: the runner's state is a heartbeat's silence, and
      no notice says it went quiet;
    - search, the bell with its count (`needs_you`), and settings.
    - inside her succession (client#19), her avatar and name over a
      "Succession" line, the dry-run mark and the succession's ⋯ menu in
      place of search, the bell and settings.
  - Four tabs: a bottom bar on a phone, a left rail at 900px and up.
  - **The address is where you are** (client#30). React Router reads the
    hash (`createHashRouter`, `App.tsx`; `state/routes.ts` has the
    shapes), and every move is a navigation (`state/nav.ts`'s `useNav`,
    or a link):

    | Address | What it opens |
    | --- | --- |
    | `#/r/<slug>/<tab>/<path>` | her tab (`chat`, `time`, `records`, `soul`) at that place |
    | `#/r/<slug>/succession/<page>` | her succession (screen:next-succession) |
    | `#/house/<tab>/<path>` | the house (`chat`, `time`, `records`, `charter`; screen:next-house) |
    | `#/work/<path>` | Work, the house queue (screen:next-house) |
    | `#/settings/<section>/<path>` | a settings page, over the last resident's tabs (`screens/next-settings.md`) |
    | `#/operator` | the operator's shell (`screens/next-operator.md`) |
    | `#/hour`, `#/welcome` | the public hour; the sign-in door |

    An empty address opens the last subject's root. Old addresses are
    sent on, replacing themselves: `#/chat/…`, `#/time/…`, `#/records/…`
    and `#/soul/…` to the last resident's (else the first's) same tab and
    place; `#/settings/queue/…` and `#/settings/work/…` to `#/work/…`;
    `#/settings/succession/…` to hers; `#/r/<slug>` and an unknown tab to
    her chat; `#/house` to its chat; `#/welcome` once signed in, and
    anything unknown, to the last subject's root.
  - **The layouts own who is shown** (client#30). A resident's reads
    `:slug`, finds her, and puts on her theme and header; the house's and
    Work's put on the house colours and their own header. Each sets its
    theme on mount, so nothing of the subject before stays. The last
    subject and the last resident are remembered on this device, only to
    answer an empty or old address.
  - Every tab stays mounted. Each keeps a stack of where it has been, per
    workspace, in memory (`state/nav.ts`): a tab tapped opens where it
    was left, and Back inside a tab steps to the page it came from, as
    the browser's back when the entry before is that page. The tab you
    are on, tapped again, goes to its root by the address alone, without
    a remount (client#31): every section a person goes to is in the path
    (Chat's `sessions` and `mail`, Time's `rhythm`, Records' and Soul's
    pages), so its root is the conversation, the month, the tree, Soul's
    list. Switching tabs keeps each where it was, scroll included.
  - **Every bottom bar keeps its tabs by that one rule** (the witness,
    2026-12-11: "any place we use the bottom nav gets that treatment").
    The four tabs here, Work's (Backlog, Chat, Questions, Records;
    screen:next-house) and her succession's (a step's Chat, Overview
    and Step, deliberation's four, her workspace's three;
    screen:next-succession) all remember in the same memory
    (`state/nav.ts`: `barTarget`, and `useBarTabs` for the bars that
    are not these four): each tab's last place under its bar, the
    query's filters with it. A tab tapped opens where it was left (its
    root if never visited), and the tab you are on, tapped again, its
    root. A bar whose pages are not kept mounted (Work's, her
    succession's step pages and deliberation) gives a page it returns
    to its scroll back (`ScrollArea`'s `keep`); any other arrival opens
    at the top.
  - Nothing typed is lost to a move (client#31): what is written and not
    yet sent or saved is a draft in `state/drafts.ts`, kept by its
    subject, surface and conversation or record, in this tab's session
    storage. A tab re-tapped, a page left, another subject chosen and
    this one again, or a reload, finds it; sending or saving clears it,
    and so does Cancel or Discard.
  - A settings page (`#/settings/<section>`, `screens/next-settings.md`) sits
    over the last resident's tabs inside her shell: the header and tab bar
    stay, the tabs stay mounted underneath, and Back, a tab, or the
    browser's back returns to the tab as it was. Every page of her succession
    (screen:next-succession, client#19–#21, #24) puts its own tabs in
    the bar's place, the same fixed bar (`BottomTabs`): Chat, Overview
    and Step (deliberation keeps its own Thread, Recommendation, Yours
    and Panel: it is timed), on a step's own page that step's and on About,
    Configuration, the Overview alone, the log and her side the step
    now's (none lit there but the Overview alone's), the Step tab marked
    while something of it waits on you; her workspace its Posts, Records
    and Work. A tab can be greyed with why (`off`): tapping it shows the
    why in a line above the bar (beside the rail when wide) for a few
    seconds instead of opening anything. Leaving the succession brings
    the four back.
- **Live.**
  - One socket for the signed-in app, above every workspace, so a
    switch never closes it (2026-11-23). It joins `resident:<id>` for the
    subject on screen (apsu#24), applies notices as
    query invalidations by stream, coalesces repeats on `position`, and
    keeps the cursor per device to replay from on the next visit. A
    burst of notices is gathered for 750 ms and invalidates each key it
    touched once, keeping a read already in flight rather than starting
    another (`cancelRefetch: false`): an abandoned read still runs on the
    server, and on 2026-11-13 a dozen of them held the connection pool
    while her free time needed it (brain#93). The bell's list is not
    read for a notice at all: the server pushes it whole as `needs_you`
    once a burst (brain#94) and the client sets it as the bell's data; a
    `bell` notice invalidates only what waits on her (`bell/hers`). The
    shell also holds his household's channel (`house:mine`): a queue
    notice reads the bell again, so an item finished or decided leaves it
    at once (screen:next-house).
  - What is generating lives outside any view (the witness, 2026-11-23:
    "keep updating even if you aren't in that workspace"): a watcher
    keeps every awake resident's main chat joined on the socket for as
    long as the app is signed in (`live/generations.ts`), and its events
    write a store of each resident's turn under way and outbox
    (`state/generations.ts`) and her own indicator. A reply that lands
    while you are in another workspace re-reads her newest page, so it is
    there when you come back; the join says what is running or queued
    (brain#114), so a turn still under way shows as working. Never her
    whole conversation, only what is in progress.
  - The socket token is re-minted before reconnecting.
- **Offline.** After two seconds disconnected, a bar reads "Offline" or
  "Reconnecting…", says what time the data on screen is from, and
  offers Reconnect, which re-mints the token and reconnects at once.
- **Updated.** When a deploy has replaced the client this page runs
  (the server names its build when the socket rejoins, apsu#35), a bar
  reads "Oneiroi has been updated · this page is running the version
  before it" with **Reload**. Never automatic: what is being typed stays.
  The Settings sheet's **Reload the app** does the same at any time: the
  installed app (the PWA) has no browser reload of its own.
- **Search.** One sheet, from the header icon or ⌘K, with scope chips.
  It answers from the cross-kind search (kumbukumbu#59): every scope,
  typed results with their kind, title, day and snippet. A record or a
  scene opens in Records, a bookmark as its citation, and a transcript hit opens
  the conversation at that turn (`#/r/<slug>/chat/turn/<session>/<turn>`); a turn
  in another session switches to Conversation but cannot open there yet,
  because no transcript reader for other sessions is built. Transcripts
  page by 50 with Newer and Next page buttons (kumbukumbu#67). Their
  Filter offers Domain (kumbukumbu#109): Any, Not declared in the
  agreement, The common room, or a declared domain; kept to one, the
  search box may stay empty to list every turn in it. Each transcript hit
  names its domain, "(not declared)" when the agreement doesn't. Under each
  transcript hit, "Set its domain" opens the chat's domain picker for
  that turn (kumbukumbu#99): declared domains only, or the common room. Every
  scope but Everything and As she sees it has a **Filter** button
  (kumbukumbu#69) that opens its filters, with a count of those set and
  Clear: From and To days (this browser's zone, both included) and an
  order (Best match, Newest, Oldest; transcripts Newest or Oldest);
  records add Updated or Created, Written by, Status and Kinds
  (her own kinds included); transcripts add Written by, Sent to and
  Conversations; Letters (a scope of its own, kumbukumbu#70) add
  Written by and Sent to over the names her letters carry;
  bookmarks add Pinned only, Tag and Made (by her or from your
  suggestion); scenes add Mood and Person.
- **ScrollArea.** Edge fades as a mask, shown only while there is more
  past that edge.

**Motion** (`shell/motion.ts`):
- Tabs dissolve. The leaving tab stays shown and inert under the
  arriving one while it fades; no tab is remounted.
- The dissolve goes through the ground: out 220 ms, then in 300 ms.
  The witness chose it over a direct crossfade from a side-by-side
  recording (2026-11-10): the crossfade barely registered as a
  transition; and doubled it from 110/150 ms (2026-11-23) "so it
  actually registers".
- Pushes slide on a phone: deeper comes in from the right, back from
  the left, a short distance with a fade, without remounting the view.
  On a wide screen the list sits beside the page, so nothing slides.
- Reduced motion makes all of it instant.

**The theme** (P8, seshat#56): the screen wears the subject's seeds,
in this order: a try-on (from the theme sheet or her proposal in the
bell), else this device's own seeds, else her THEME.md, else the house
colours. Before a subject opens, the house colours. The house and Work
wear the house colours, set by their layouts (client#30).

**The subject menu** (the header's name and chevron; the canvas's
Subject board): the house, Work and every resident you look after,
the one shown ticked. Choosing one opens its root (her chat, the
house's chat, Work), the one already shown included (client#30); her
chat, already open, is its tab tapped again.
A resident with a succession underway, or one with an outcome to
read, has it as a row indented under her, with its step and "Needs
you · n" (client#19); choosing it opens the Overview tab of the step
now (client#24), at `#/r/<slug>/succession/…`.
Each workspace, the house and every resident, shows "N unread" beside it
when anything waits there (gaia#58, seshat#96; the witness, 2026-11-19),
and the header shows a dot by the chevron while another workspace has
unread. A resident's count is what she said in her Oneiroi chat after
your mark; the house's, others' posts after the mark for each thread.
Marks are kept on the server, so every device agrees: the chat marks a
message once its top has been on screen, and the house a thread when it
is opened. A workspace with unread has **Mark read** beside its row (the
witness, 2026-11-20: "a mark-all read button for each workspace", in the
menu by his choice): the house as a whole, or a resident's chat, read up
to now.
When the unread counts cannot be read (a 5xx, the network, or the
20-second read timeout), the menu says so above the household,
"Unread counts could not be read: <why>.", with **Reload**, rather than
showing no counts as nothing unread (2026-12-13, screen:next-house). The
app's query client tries a failed read once more, except one that timed
out (`client/src/next/state/queries.ts`).
Choosing another fades the house out to the ground, swaps her theme,
records and connection, waits under the ground until the new view's
reads have settled (nothing fetching for three frames, at most four
seconds; the witness, 2026-11-23), and fades in, at the tab dissolve's
lengths (220 ms out, 300 ms in) (decided: a subject
switch carries the theme, so it gets the pause); the new subject opens
at its root, and its other tabs where they were last left in this
visit. The last subject is kept on this device, for an empty address. "Wake someone new" opens creation over the house, with Back to
return; Operator is listed for platform roles. Above the residents,
**The house**: the household as a subject in the same shell, its soul
tab its charter (screen:next-house).

Not built: workspaces in the menu (later). Sign-in is onboarding's
(`screens/next-onboarding.md`).

## The citation picker

Built (client#46 to client#51, gaia#88, seshat/household#8): the picker, its "+" on every input listed below, Recent, the reach filter and Propose promotion, and chips naming this server linked as their short form. Not built: scenes, succession scopes, code and outside sources are not searched (each can still be typed), and nothing checks one by one who can open a citation sent. Examples 1 to 39 are held by `client/src/next/shell/picker/picker.test.tsx` and `client/src/next/chat/ChatTab.test.tsx`, each by its number, but for what only the server shows: the housemate's "not published to you" (31) and the posted citation opening once she promotes (32) are the server's follow (seshat#147), unchanged and not retested here; the reach read's half of 30, 32 and 35, `promotable`, `held` unnamed, `open` once promoted and a later draft `promotable` again, and someone else's resident answered as an unknown one with nothing recorded, is held by `test/oneiroi/seshat/household_reach_test.exs` and `test/oneiroi_web/household_reach_routes_test.exs`; the phone's keyboard going and coming back (18) is the browser's and was not checked.

A "+" beside a text input opens a small picker: search, read, preview the exact citation string, then insert it explicitly (client#47). The picker's behaviour is the same wherever it appears; each screen doc names its inputs. `<srv>` below stands for this server's name (gaia#88).

**Where "+" appears today** (the rule in client#47 decides; this is where it falls). A "+" is not shown while its input is disabled (the records editor before its file loads or once its lease is taken, a file edit before the file is read, a locked judging answer), and a picker open over it closes then, since an Insert would change words that can't be typed in:

- *The house's inputs* (workspace: the house): the thread composer, which Work's chat and a task session share; the Charter's vote words, ballot Why and charter words; the merge pass's two notes; Questions' answer, route note, decision, lean, withdraw note and task note; a task page's wait reason, move note, note or reason and waiver note; Work's Done when; the document screen's review note and its thread reply; Triage's notes (its wait note, accept note and drop reason); a gate sheet's drop and add notes; the house document editor (screen:next-house).
- *A resident's inputs* (workspace: hers, read by her and her witness): Chat's message box (screen:next-chat); the letter (screen:next-mail); Rhythm's check-in words and a report's words (screen:next-time); the notes on her soul screens, Between's correction among them, and a file edit's file as proposed (screen:next-soul); the records editor and Add a document, and in her Nouns her witness's words on a goal or project: "Its words" when he starts one, "Write this part", "Change" on a statement part, "Write framing", "Change" on framing, and "Rewrite" on a quoted candidate (screen:next-records); the Substack presence comment (screen:next-settings).
- *The feedback sheet* and the backups report's "What happened, in your words": the workspace on screen, the filter hidden (screen:next-shell, screen:next-settings).
- *A succession's inputs*, its workspace thread's composer and the notes, questions, arguments, evidence, bases and answers on its pages: the house searched, the filter hidden, "Not everyone here may be able to open this" (screen:next-succession).
- *Out:* the Charter's proposed catalogue and a route's "What it reads for" (a setting's value); a regression trial's prompt, passes-if and fails-if (a test's definition); the reader's site lists and a research question's start pages (exact); onboarding and the vows (written before there is anything to cite); the agreement's own prose and an amended agreement (a contract both sign); a memory report's exact words as shown, its correction ("What they should read": what the record should read, exactly) and its account ("Your account": the platform reads it, and it must carry no citation); "Set its domain" on a statement part or a framing part in her Nouns (a setting's value); Propose promotion's letter (prewritten around the one citation it proposes, wherever it opens); a pasted conversation; every single-line field.

**Acceptance examples.**

1. *Recent, re-read.* "+" in the house composer with an empty field: "Checking your recent citations…", then a house document by its title from a fresh house read; the preview reads `house/<house>@<srv>:doc/<path>@<commit>`, the read's commit in full, and Insert places exactly that.
2. *A resident's document.* Her document's current version has a 40-hex commit; the pinned follow there resolves and opens that commit; the excerpt is that answer's; Insert gives `<slug>@<srv>:<path>@<commit>`.
3. *Uncommitted.* Its current version has no commit: "This document's latest write isn't committed yet", Insert disabled.
4. *A thread grows.* A thread found by search gains reply 5 before Replies opens; the replies read lists 1 to 5 at commit A; picking 4 previews `…:thread/<id>/4@A`, author and excerpt from that read; a reply 6 landing while the list is open is not listed and the pin stays A.
5. *A record.* Her letter, followed and resolved, previews `<slug>@<srv>:letter/<n>`, no pin.
6. *A step by number.* Typing `195.1` follows the step, no notices; the row reads its number, its verb and its task's title; Insert gives `house/<house>@<srv>:step/195.1`.
7. *Unknown numbers.* `#9999` shows "no such task", `195.42` "no such step"; nothing insertable.
8. *A question a person withdrew.* The follow resolves with no notice; the question's read says withdrawn; the preview shows "withdrawn" above the string; Insert works.
9. *A scene.* Listed dimmed, "Scenes can't be cited yet", Insert disabled.
10. *The charter.* A charter hit reads `CONTRACT.md`; the string is the read's own citation of it, pinned at the read's full commit.
11. *Revoked.* With his reads of a resident switched off, her Recent entries are followed, refused and deleted; "3 recent citations are no longer available", nothing of them shown.
12. *Bad data.* (a) A house read with no citation of its own (an unnamed house): "This house has no name for citations yet". (b) A commit not 7 to 40 hex, or a citation not matching the hit: "This result's version couldn't be confirmed". (c) A Recent entry edited to something unparseable is deleted unseen.
13. *No server name.* Search and preview work; every Insert is disabled with "Can't form the full citation: this server's name isn't set"; Recent is off.
14. *Enter selects.* Enter on a result fills the preview and inserts nothing; a second Enter does nothing more; Ctrl/Cmd-Enter or Insert inserts.
15. *Cancel restores.* With words selected, a draft sync adds text at the end while the picker is open; Esc shows the synced text with the same words still selected.
16. *Overlap.* As 15, but the sync rewrites the selected words: Insert disabled with the overlap words; Cancel puts the caret at the end of the changed span.
17. *An input method.* Composing in the search field, Enter commits the composition and selects nothing; the shortcut in the target input does nothing during composition.
18. *A phone.* With the caret after "see", "+" drops the keyboard; after Insert it returns with the caret after the citation, the text reading `see house/…`; after `(` no space is added.
19. *Out of reach.* A thread hidden from him is never a result, its exact title giving "Nothing found."; in Recent from before, its read refuses it and it is deleted unseen.
20. *A Recent reply.* Reply 4 inserted at commit A; replies 5 to 9 since; on opening, the thread is read at B, reply 4 is there; the row shows the thread's title, "#4", author and first line; the preview reads `…/4@B`.
21. *A Recent reply that isn't there.* An entry naming reply 70 of a thread of nine is deleted unseen and counted, its stored title not shown.
22. *What he inserts opens.* A house document's server-qualified citation sent in her chat links to it in the house's Records; naming another server it stays inert.
23. *An archived task.* The follow resolves with its archived notice ("archived on <date> by <name>"), shown above `house/<house>@<srv>:task/<n>`; Insert works. A completed task inserts plainly.
24. *A removed step.* A step removed by a template reset follows with its removal notice; it is not called "no such step", and Insert works.
25. *An old question alias.* A step-form alias of a question follows as the question respelled; the preview says "<alias> is an old name for question <n.m/qk>", and the respelled string is what is inserted and what Recent keeps.
26. *Chat's keys and draft.* With the picker closed, Enter sends and Shift-Enter breaks the line; after inserting a letter's citation, its draft setter was called once, a reload brings the draft back with the citation, and nothing is sent until Enter in the box.
27. *Two inputs on one screen.* On a document's screen, "+" by the review note inserts into its draft alone, and "+" by the thread reply into its own; the other draft is untouched.
28. *Cancel calls no setter.* Opening and cancelling over an empty composer writes no draft; the caret is restored.
29. *The filter off.* In the house composer, a search finds only the house's threads and documents; her private matching document is not listed and nothing says it exists.
30. *The filter on.* Same search: her document reading `promotable` is listed by title with the private reach words; another reading `held` is not, and the line says "1 document can't be shared here"; her bookmark is not listed.
31. *Proposing.* From 30 he selects the document; the preview shows its title, those words and `<slug>@<srv>:<path>@<commit>`; Propose promotion shows the letter naming that citation and commit; he sends it; the button reads "Proposed"; nothing is published; he inserts and posts; a housemate following the citation gets "not published to you".
32. *After she promotes.* She promotes that commit: the posted citation opens for the housemate; in the picker it reads "Shared with the house", with no button; her later draft reads `promotable` again.
33. *Titles in Recent.* A transcript turn, a letter and a step, once re-read, show the conversation's title with the start of the turn, the letter's first line with its sender and date, and the step's number, verb and task title; none only a number or a key.
34. *A resident's input.* In Chat, filter off, her bookmarks, letters and documents; on, the house's threads and a housemate's `promotable` documents too, never the housemate's bookmarks or letters.
35. *Someone else's resident.* A member who is not her witness asks the reach read for her: the answer is an unknown resident's, and nothing is recorded.
36. *Tasks by title.* Under the Tasks chip, "picker" lists #195 The picker and not #55, and runs no text search; selecting #195 follows it and previews `house/<house>@<srv>:task/195`. Words no task title holds give "Nothing found."; a failed queue read says why, with Retry, never "Nothing found.".
37. *What a result is.* A search result reads its kind, its workspace and its date where the hit carries one ("Bookmark · Lily · 2026-10-26", "Document · Lily"); in her Chat with the filter on, a house thread reads "Thread · The house" and a housemate's document "Document · Scarlett · 2026-10-30". A thread's matching reply is listed as the reply, titled by its thread, number and author ("Plans · #1 · Lily's witness"), reading "Reply · The house · 2026-10-27", beside its thread's one row. A Recent row reads its kind and workspace.
38. *No answer before the read.* With the house's, the residents' or the account's read still out, words typed say "Searching…", never "Nothing found." nor that the house or server has no name; beside a housemate's failed search only the failure shows. In a house input with the residents read failed, a typed number gives that failure, and a Recent queue entry is counted unchecked; with no resident at all, "Can't look up queue numbers here". After the house's Retry, a typed number that failed on it reads again; a row whose read failed unchecked reads again when selected again.
39. *A thread found by its reply.* "osprey" is only in reply 1 of an unclassified thread "Plans", so the search answers that reply alone. The picker lists "Plans", "Thread · The house" with no snippet or date, then "Plans · #1 · Lily's witness", "Reply · The house · 2026-10-27". Selecting "Plans" gives `house/strut@<server>:thread/plans@<commit>` and opens its replies with "Replies ›"; selecting the reply gives `house/strut@<server>:thread/plans/1@<commit>`, both at the thread read's commit. A reply that read no longer has, or a hit whose citation names another reply, inserts nothing.

## Copy citation

Built in PR #511 (client#70 to #75). Every citeable thing the client shows carries a copy-citation control that puts its one canonical citation on the clipboard: built from the thing's own parts by the builder the picker uses, pinned at the commit on the screen where the form pins, and never a short form (client#70). It sits in a single view's header and on each list or thread row, shown on hover and focus where the device hovers and always on touch; its confirmation names the whole string for five seconds, and a refused clipboard becomes a selected field (client#71). A control that cannot form its string is disabled but focusable, with its reason available on press (client#72). Each screen doc's Copy citation section names its places. Here, in the shell: the search sheets' hits and the picker's rows carry none (a hit is a pointer that holds no commit; the view it opens has the control), and nor does a citation chip in text (its string is already there).

**Coverage** (client#73), reviewed at grammar version 6, derived from the client's kinds tables and its spelling type. `<srv>` is this server's name; "needs name" means disabled while it is unset. Screens are where the kind shows today.

| Scope | Kind (ref family) | Pin | Needs name | Control | Shown on |
|---|---|---|---|---|---|
| resident | library document kinds and her own kinds, `work` among them (`<kind>/<path>.md`) | shown commit | yes | yes | Records' viewer and History |
| resident | `keepsake`, `root`, `goals` (`<kind>/<name>`) | shown commit | yes | yes | Records' viewer |
| resident | `web/<key>` (a record of `PINNABLE_RECORDS`) | her repository's commit at which the shown copy stood (seshat#151), never the upstream `commit` | yes | yes; disabled when the view holds no commit of her repository | Records' viewer (`external/web/`) |
| resident | `doc/github/<owner>/<repo>/<path>` (a record of `PINNABLE_RECORDS`) | as `web` | yes | as `web` | Records' viewer (`external/doc/`) |
| resident | `thread/<id>` whole, her own thread | none | yes | no, its citation doesn't resolve yet (T337) | the document screen's floating bar and thread sheet, on her document |
| resident | `thread/<id>/<n>`, a reply in her own thread | none | yes | yes | the thread sheet's posts, on her document |
| resident | `bookmark`, `position`, `prediction`, `date`, `habit`, `seed`, `soul`, `commitment` | none | yes | yes | Soul's Memory, pins and character pages; Time's dates; chat's navigator |
| resident | `figure` | none | yes | yes | shown nowhere today |
| resident | `noun`, `alias`, `observation`, `statement`, `candidate` (each by its key) | none | yes | yes; a noun's page copies the noun, and each part shown on it its own | Records' Nouns |
| resident | `letter`, `self_letter`, `message`, `reply_draft` | none | yes | yes | Mail, chat's Mail, the bell's reply; Soul's letters to her next self |
| resident | `transcript/<session>/<turn>` and `transcript/<session>` whole | none | yes | yes | chat's turns and Sessions; Time's day sessions |
| resident | `transcript/<session>#<turn>` (`turn_anchor`) | — | — | never copied; the turn's full form is | — |
| resident | `transcript/<session>/<sequence>` (`sequence`) | — | — | never copied; a view holding only a sequence is disabled | — |
| resident | `folder/<path>/` (seshat/citations#2, in the shared grammar from version 6, seshat/citations#5) | the commit as written | yes | yes, wherever a view shows a folder as a thing, pinned at the commit shown | shown nowhere today as a thing; a Work Records row whose slot holds one copies it as stored |
| house | `doc/<path>` | shown commit | yes | yes | house Records, the document screen |
| house | `thread/<id>` whole | loaded commit (seshat/household#9) | yes | yes | Chat's cards and opened threads, Work's Chat, the document screen's thread |
| house | `thread/<id>/<n>` reply | loaded commit | yes | yes | an opened thread's replies, the thread sheet |
| house | `task/<n>`, `step/<n>.<k>`, `question/<n>.<k>/q<m>` | none | yes | yes | Work |
| house (short) | `T<n>` (`short_task`) | — | — | never copied; `house/<name>@<srv>:task/<n>` is | — |
| succession | `doc/<path>` | shown commit | yes | yes | its workspace's Records |
| succession | `thread/<id>` whole | loaded commit (seshat/household#9, janus/workspace#4) | yes | yes | its workspace's Chat, a step's Chat |
| succession | thread reply | — | — | no form, no control (apsu#71) | — |
| succession | `task`, `step`, `question` | none | yes | yes | its workspace's Work |
| code | `pr/<n>` | none | no | yes | Work's attached pull requests and Records |
| code (legacy) | `github:pr/<n>` (`legacy`) | — | — | never copied; the row's repository's full form is | — |
| code | `file/<path>` | shown commit | no | yes | shown nowhere today but as chips |
| code (address) | the code host's pull and blob addresses (`address`) | — | — | never copied; the `pr` or `file` form is | — |
| code | `decision/<dir>/<name>/<n>`, `decision/systems/<system>/<subsystem>/<n>` | the commit the view shows; unpinned on the default branch with none | no | yes | shown nowhere today but as chips |
| code | `section/<path>/<n>[.<m>…]` | as decision | no | yes | shown nowhere today but as chips |
| code (short) | `<name>#<n>`, `system:<name>#<n>`, `screen:<name>#<n>`, `<system>/<subsystem>#<n>` (`short_decision`) | — | — | never copied; the decision's full form is | — |
| code (short) | `spec §<n>` (`short_section`) | — | — | never copied; the section's full form is | — |
| resident, house, succession | a form without its server, a document without its extension (`short`) | — | — | never copied; the form with both is | — |
| any | a malformed ref or pin | — | — | disabled with its reason | — |
| resident | one journal entry, one scene, one state line | — | — | no citable kind, no control; the document holding it has one | Time's day (entries, scenes) |
| — | queue history events, reactions, a bare `#<n>` | — | — | no kind, no control | — |

The spellings placed: `short`, `canonical`, `turn_anchor`, `sequence`, `legacy`, `full`, `address`, `short_decision`, `short_section`, `short_task`.

**Acceptance examples** (client#74). Examples 1 to 8, 13 to 15 and 22 assume the name is set; 16 is the unset state. Examples 23 to 27 run on the server, 20 and 21 on both sides, 8 through the server's write rule, and the rest in the client.

1. *Document at the shown head.* A house document shown at 3c1ff9fae876, copied from its header: `house/strut@<srv>:doc/shared/lily/design/ui-spike-04-promote.md@3c1ff9fae876`; the confirmation shows that string.
2. *Older version on screen.* A document shown at `9f31c2a` while its head is `c47d0e1` copies `…@9f31c2a`, never `c47d0e1`.
3. *Her library document.* Her design document shown at `6488a9c`: `lily@<srv>:design/ui-spike-07-composer.md@6488a9c`.
4. *Task, step, question: no pin.* Task 196's card copies `house/strut@<srv>:task/196`, step 196.3's row `house/strut@<srv>:step/196.3`, question 193.1/q2 `house/strut@<srv>:question/193.1/q2`; none carries a commit, and nothing copies `T196`.
5. *House thread reply.* Reply 4 of a house thread whose view loaded at `45f732b`: `house/strut@<srv>:thread/2026-12-13-some-ui-changes-that-i-ve-been-mulling/4@45f732b`.
6. *Transcript turn.* A turn in her chat: `lily@<srv>:transcript/<session>/<turn>`, no pin.
7. *Records.* Bookmark 42: `lily@<srv>:bookmark/42`; letter 3114: `lily@<srv>:letter/3114`; a noun, an alias, an observation, a statement part and a candidate by key, `lily@<srv>:noun/<key>` and the like, none pinned.
8. *Round trip, on valid fixtures.* Over fixtures whose targets exist and that the viewer may read and reply to, each string of examples 1 to 7 and 13 to 15, pasted into a house thread reply, passes the server's write rule unrewritten, is extracted as one occurrence with the same scope, server, kind, ref and pin, and resolves to the thing it was copied from.
9. *Clipboard refused.* With `clipboard.writeText` refused, the confirmation becomes a selected field holding the whole string with "Couldn't copy — select and copy it"; nothing is written to the server. The field stays past the five seconds while it has focus; switching to another window or app and back still finds it. Tabbing away closes it, and pressing the control again brings the whole string back, selected.
10. *No kind, no control.* A queue history event and a reaction show none. On her own document the floating bar and thread sheet have no whole-thread control (T337), and each reply copies unpinned.
11. *Disabled with a reason.* A document view whose read carries no commit has a control with `aria-disabled="true"`. Tab reaches it and `aria-describedby` gives "No commit loaded for this view; reload". Pressing or tapping it shows those words outside the row and copies nothing.
12. *Keyboard and phone.* Tabbing onto a bookmark row shows its control, named "Copy citation lily@<srv>:bookmark/42"; the shell already has one empty polite region for copy confirmations outside the rows. Enter copies and that same region announces the full confirmation beside the visible notice. On a 360 px phone the row shows it without hover, as a 44 px target, and the confirmation's string doesn't break inside `3c1ff9f`.
13. *Outside repository document.* Her copy of `systems/apsu.md` shown as it stood at her repository's `a1b2c3d`, its frontmatter naming upstream `39597c9`: `lily@<srv>:doc/github/SwaggerAllen/Oneiroi/systems/apsu.md@a1b2c3d`, never `@39597c9` and never `doc/SwaggerAllen/…`. An outside page copies `lily@<srv>:web/<key>@<her commit>`. A view holding only the upstream commit or the fetch instant is disabled with "No commit of this resident's repository loaded for this copy; reload".
14. *Succession reply: none.* In a succession's workspace a step's thread view has a control in its header (`succession/lily-7@<srv>:thread/<id>@<commit>`, its id from the path and its pin from the commit the thread's read answered, example 26) and none on any entry; the same layout on the house's shelf has one on every reply.
15. *Code.* A pull request row copies `github/SwaggerAllen/Oneiroi:pr/310`, no server, no pin, never `github:pr/310`. Given a decision's parts at `39597c9`, the builder gives `github/SwaggerAllen/Oneiroi:decision/systems/apsu/64@39597c9`, never `apsu#64`; a subsystem's, `…:decision/systems/kumbukumbu/memory/3@<commit>`; a section, `…:section/design/oneiroi-spec/9@39597c9`, never `spec §9`. No view shows a decision or section as a thing of its own today, so these three are held on the builder.
16. *No server name.* With the account answering no name, a bookmark row's and a document header's controls have `aria-disabled="true"` and are described "This server has no name yet (APSU_SERVER_NAME), so no citation can be formed"; the pull request row still copies, and its string pasted in a reply is stored unrefused. With the account read failed, the same controls say "Couldn't read your account, so no citation can be formed" and why, never that the server has no name. A pending shelf read says "Reading the house shelf…" and a pending residents read in Work chat says "Reading residents…". On failure each names the failed read and shows why. In all four cases the control has `aria-disabled="true"`. Only a shelf that answered without a name says the house has none, and the chat never calls an unread id invalid.
17. *Coverage holds, and drift fails it.* With the table and the grammar at version 6 the five checks pass (every kind has a row, all ten spellings are placed, every occurrence read from the shared table's and the corpus's texts finds its row, among them a pinned folder, `T12`, `sunna/queue#3`, `sunna#151`, `spec §6.3`, `github:pr/12`, the two code-host addresses and the malformed ones, and every sample reads back as its target). Each of these then fails it: `GRAMMAR_VERSION` raised to 7 with the table left at 6; `alias` taken out of the table; a kind added to `RECORD_KINDS`; `short_task` left out of the spelling map (a compile error).
18. *No false success.* A deleted task, a step the server sent as `196.` and a document whose shown commit isn't in its read never show "Copied" and never call the clipboard: each has `aria-disabled="true"` with its reason. A target the viewer can't read is not shown, so has no control.
19. *A day's rows.* Her journal for 2026-12-27 shown in Records' viewer at `<commit>` copies `lily@<srv>:journal/2026-12-27.md@<commit>` from its header; entry 4 on Time's day has no control, and nothing copies `journal/2026-12-27/4` or its `.md` spelling.
20. *A folder, read alike.* `lily:folder/work/influencer/task-12/@a1b2c3d` is read by the server's grammar and the client's as one occurrence of kind `folder`, ref `work/influencer/task-12/`, pin `a1b2c3d`, with the same identity and canonical form. Its spelling is `short`, and with the server named it is `canonical`. `lily:folder/x/@xyz` is a malformed pin on both; inside a code span it is nothing on both. Both grammars and the table say version 6.
21. *Disagreement fails.* With the client's folder rule taken out, the agreement test fails, naming the text and the field that differs; with the client at version 5 and the server and table at 6, it fails; a kind the server reads by a rule of its own with no text in the table fails the server's side. A port that counts the position in its own units unconverted fails on the text with a `§` before its citation, naming the text and the position; a port that takes a folder's trailing `/` into its pin fails, naming the text and the string, and on the client the string without its pin too.
22. *A folder copied.* A Work Records row whose slot holds `lily@<srv>:folder/work/influencer/task-12/@a1b2c3d` copies exactly that string; no other view shows a folder today.
23. *The house's lists name their commit (server).* The house's thread list and Work's thread list, each read as a member, answer the house commit they were read at, the house's head at that read; in a succession's workspace the same reads answer the workspace's commit.
24. *Her own thread (server).* A read of her own thread answers each post's reply number, 1 to n in order.
25. *The boundary (server).* A house thread is read at commit A; a reply is posted, making commit B. The thread read at A holds no post of B's, and the citation copied from the view at A, followed pinned, opens the thread without that reply.
26. *A step's thread names itself (server).* A step's thread read answers its thread's path in the workspace and the workspace commit it was read at; the room's read names neither.
27. *A follow names its commit (server).* An unpinned follow of her document answers the commit it opened, the document's current commit; of an outside copy, her repository's commit at which the opened copy stood; of a bookmark, none. Her peek's header copies the document at that commit.
