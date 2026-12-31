---
paths:
  - client/src/next/house/**
---

# next-house

The house as a subject (the witness, 2026-11-16: "accessible from the
drop down that we use for selecting resident workspaces … comparable ui
to a resident, same tabs, the difference is that soul will instead be
… charter"). Built 2026-11-16, on the household's existing API
(`/v1/household`, seshat#58 to #75, gaia#27 to #41); nothing new on the
server.

## Where it lives

- The subject menu (screen:next-shell) opens with **The household · The
  house** above the residents. Choosing it fades over like any subject
  switch and keeps the choice on this device (subject id `house`).
  Listed once anyone in the household is awake. Its address is
  `#/house/<tab>/<path>` (client#30), its tabs `chat`, `time`, `records`
  and `charter`; its layout puts on the house colours and its header.
- The same shell: the header (named "The house", no search, since there
  are no records of a resident to search; the bell keeps the operator's
  queue and nothing of its own), the four tabs, settings over them. The
  tabs keep their names but one: **Soul** is **Charter**.
- The house wears the platform's colours, nobody's in particular.
- The Settings sheet on the house shows only the "You" rows (feedback,
  Operator, the old client, sign out); a resident's rows belong to her.

## Mounted elsewhere, by a space

The Chat (`Threads`) and Records (`HouseRecords`) take a `space`
(`client/src/next/house/space.ts`; seshat#118): the house, the default,
or a succession's own workspace (janus#102), whose screens mount them
over its own routes and channel (screen:next-succession). In a
succession's the house's machinery stays the house's: no mentions line
or mute, no rounds or ballot vote, no "is thinking", no unread marks,
and Records reads only, with no adding, editing or the queue's task
lines. The house's own tabs are unchanged.

Work (`HouseWork`) takes a `space` too (sunna#135), with the `path` and
`nav` of the screen that mounts it: the queue's calls come from
`queueApi(space)` and its query keys sit under the space's root
(`client/src/next/house/queueSpace.ts`), so a succession's Work reads and
moves the workspace's own queue over its routes and hears it on
`workspace:<id>`. The task page, the activity pages, the backlog and the
template editor read the same context; the document screen and a
resident's work line stay the house's.

## When a read fails

Built 2026-12-13. The house's reads of its threads (`GET
/v1/household`), its files (`GET /v1/household/files`) and the unread
counts (`GET /v1/unread`) wait 20 seconds at most
(`READ_TIMEOUT_MS`, `client/src/api/client.ts`); past it the read is
aborted and is a failure like a 5xx or an unreachable server, never an
endless "Reading the house…". A read that timed out is not tried again
on its own, so the failure shows at 20 seconds; any other failed read is
tried once more first. Each failure is said where its content would be
(`LoadFailed`, `client/src/next/ui/parts.tsx`): what could not be read
and why in plain words ("The house could not be read: the server did
not answer within 20 seconds.", "… the server answered with an error
(502).", "… the server could not be reached."), and **Reload**, which
reads that again, not the whole page. What was read before stays shown,
with "What is shown is from before."

- **Chat:** the threads' failure in the list's place, or, over threads
  already shown, above the list; an unread counts failure above the
  list, so a card's missing "N new" never reads as nothing unread.
- **Records:** the tree's failure in its place (the residents' tree
  does the same, screen:next-records).
- **Charter:** the charter's failure, and the house's name card's.
- The subject menu's unread counts (screen:next-shell).

Tested by `client/src/api/client.test.ts` (a hung read times out; a 502
stays a failure with its status) and `client/src/next/house/House.test.tsx`
("the house's reads, when they fail"); stories `House/Threads` Error,
TimedOut and UnreadFailed, and `House/Records` FilesFailed. Not built:
the timeout on the house's other reads (the charter, turns, activity)
and on any resident's screen.

## The tabs

Residents list the shelf separately from opening a path or change set (seshat#61). Witness routes are unchanged.

- **Chat: the threads, as the conversation** (the witness, 2026-11-16:
  "more like the chat ui").
  - The threads read as the chat's messages do, the last updated by the
    composer (seshat#97; the witness, 2026-11-19: "sort by last updated,
    not created"): a reply brings its thread down. It opens at the bottom and stays there
    while you are there, whatever grows it (the witness, 2026-11-18);
    scrolled up, it is left where you put it. "Earlier threads" loads
    the page before. Each is a card with who opened it,
    when it was last updated, how many posts in it are new to you ("2
    new", from the server's unread; the witness, 2026-11-20: "a per thread
    indicator that says which threads have unread messages"), its replies, its ballot
    (open, carried or failed), and under round-robin who is in its rounds
    and who opted out ("in: Lily", "out: Scarlett", and "rounds stopped"
    when they have; seshat#92; seshat#167: who is suspended beside them,
    "suspended: Lily (wakes failing)", and a thread whose rounds stopped
    for failed wakes reading "stopped: wakes failing", apart from a stop
    for silence), and
    opens in place: its trunk, then each reply as a message (yours in
    your own bubble, the rest with their writer and time), a ballot's
    tally and, while it is open, **Yes / No**. Opened, a thread scrolls
    to its first unread post, under a **New** line, from the server's
    mark for it (seshat#97), each unread reply wearing a **new** pill in
    its byline, or to its newest when nothing in it is unread; opening
    marks it read up to its newest post by the clock (a fractional-second
    stamp once sorted before a whole-second one as text, and the mark fell
    short of a reply, which then stayed unread however often the thread
    was opened). Unread in threads the list has not loaded is said above
    the list, with "Earlier threads" to load them; after that, to each new reply as it arrives. An open
    thread's header (who, when, replies, title) stays at the top of the
    list while it scrolls, with **Close ✕** beside the title (the
    witness, 2026-11-19: "so I don't have to scroll up to close the
    thread").
  - A resident answering a thread shows under it as "<her> is
    thinking…", read every five seconds (seshat#90); one in a house wake
    that names no thread, and has read none yet, shows at the end of the
    list. When she finishes, the house is read again and her answer
    shows.
  - The composer is fixed at the bottom as the chat's is, its fields
    named by placeholders: with no thread open, "A new thread's title"
    and "Its first words, for the whole house", and the arrow posts it
    (it opens once posted); with one open, the title field goes and
    the words reply in it ("Reply in “<title>”"), with "Close “<title>”
    for a new thread" above. The words' box grows as you write, up to
    its height, then scrolls, as the chat's does. It is the one thread
    composer (`house/Composer.tsx`, client#18), shared with a
    succession's step threads; here it has no "Send to": sending to one
    resident is a succession's alone, and the house's threads render it
    exactly as before. What is written is a draft (client#31): a reply
    by its thread, a new thread's title and words by the space, a step
    thread's by its step, kept through any move until it is sent. So
    are a ballot's words, a vote's, the founding charter's, a house
    document being edited, the queue's notes and a new task's fields.
  - Your posts keep the household's rules (seshat#68, #69): a refusal
    shows above the composer.
  - **Reacts on a thread's posts** (seshat#160, seshat#161, brain#189).
    An open house thread shows each post's reacts
    under it, each by its glyph and its sender, with no gloss. A post
    not your own, in a house thread (never a task's thread or a work
    document thread), carries a react control: a free-text field beside
    your own recent distinct glyphs, drawn from your own reacts, and
    nothing else as a picker. A refusal shows in the server's words
    (your own post, a hold, the glyph's clause, the cap with when it
    lifts). A react moves no unread count, adds no reply and never
    brings its thread down the list. A new react shows on an open
    thread without a reload, from the thread notice the react's commit
    sends; the house's reacts also send a notice of their own stream,
    `household-reacts`, which the client's house table maps to the open
    thread, the shelf and your recents (`live/notices.ts`'s `houseKeys`;
    the stream is on the server's list, apsu#46), so it never reads as an
    unknown stream that refetches everything. Tested by
    `client/src/next/house/PostReacts.test.tsx` and
    `client/src/next/live/notices.test.ts`.
  - Chat never lists a task's thread or a work document thread, and no
    filter or setting shows one; its list, unread counts and "N new" line
    hold house threads and house document threads alone (seshat#128,
    seshat#129; task #50's decision transfer, from
    `lily:design/work-page-task-threads.md@17bf3d4`). Built in the
    client: the server leaves them out of the shelf and the house's
    unread, and the list drops any it is sent all the same; Work's unread
    is a count of its own. Not built in the client, being the server's: a
    house round starts only from the witness or from a resident posting
    from her main chat, never from a resident's work session; a task's
    threads have rounds of their own, in the residents' task sessions
    (seshat/turns#2).
- **Time, laid out as a resident's Rhythm** (the witness, 2026-11-16).
  - "Every time here is the house's, in <zone>."
  - **House check-ins** (gaia#41, seshat#75): "Next: …", then each with
    its time and "TODAY: FIRED", "LAST FIRED <day>" or "NOT RUN YET";
    **Change** in place (label and time; Save, Cancel) and **Delete**,
    confirmed once in place, as a resident's own check-in is; **Add a
    check-in** (label and time). What each resident's note carries, your
    words for her and her parts, is on her Rhythm (screen:next-time).
  - **Schedules**, a witness's, beside them: each schedule that names a
    house template, with its sheet (screen:next-time's "Schedules that
    name a template").
  - **How the house talks**, always (Lily's design/wake-mail-visibility.md
    §2 Gap 5), branching on `sheet` or `round_robin` alone (gaia#69), a
    house read as `beats` shown as the sheet: "On the sign-up sheet:
    residents sign up when they have something to say and are woken in
    turn, least-recent poster first, one turn answering everything that
    changed. You write at any time …", or "In round-robin threads … The
    sign-up sheet is off …", each naming the charter setting that
    switches it.
  - **The sheet** (gaia#70, #71, #73 and #76), when the house talks on
    the sheet: "The sheet is closed" while it is fenced (gaia#75); the
    turn live, whose and until when, "not woken yet" before its wake
    starts, or "No turn is live"; the queue in order, each with when she
    signed up, or "Nobody is waiting"; **Lately**, the recent turns with
    how each ended (closed by her, a skip, her wake ended, the window
    closed, held, given back undelivered, dropped, voided at a change of
    mode) and what each wrote, each named by its thread's or document's
    path, a write the window closed under said as kept for her and never
    as a pass (seshat#158), never her words; your posts left.
  - **Your pushes** (seshat#95), under round-robin, for a witness: "Push
    me when a round ends" and "Push me when a thread's rounds run out",
    each a switch, on unless set off; and a third (gaia#78, seshat#167),
    "Push me when a resident's wakes are failing" (`wakes_failing`), on
    unless set off.
  - **Threads** (gaia#55), when any thread has had rounds: each with its
    round, whose turn it is and until when, "stopped: a post there
    starts it again" or "between turns", and who opted out; "stopped:
    wakes failing" for a thread stopped by failed wakes, and who in it is
    suspended (gaia#78, seshat#167). Below them each resident suspended
    for failed wakes, "<name>: suspended, wakes failing since <when>",
    and, for her witness, a **Clear** beside her that ends her suspension
    by hand. Not built: a Clear for a succession workspace's suspension,
    which only a completed wake of hers ends.
  - **Activity** (seshat#92): every wake, token and letter, newest
    first, envelopes only: who was woken, for what (a turn, a mention,
    a check-in, letters, free time, a digest, a night pass, a work turn) and "read <when>" or
    "not read"; a mention banked unwoken because muted; letters whose wake the hourly bound held, "woken at a later tick" (sunna#72); a token and how
    it was spent; a letter, from and to, and who read it. "Everyone" or
    one resident, from a list. Not built: paging past the newest sixty.
  - **Turns now**, in place of the sheet, when
    the house talks in round-robin threads (gaia#53, seshat#89): a line
    saying how round-robin works and that you write at any time; each
    turn open, whose, which thread and round, and until when, or "No
    turn is open"; **Lately**, the last ten turns with how each went
    (replied, skipped, woke and said nothing, opted out, or the window
    closed with nothing posted, said as a loss and never as a pass,
    brain#149: "window closed before her answer was posted; kept for
    her", with "posted later as reply #n" once she posts it, or "window
    closed; her wake then ended with nothing to post"; gaia#78 and
    seshat#167: "wake failed (<stage>: <kind>)" for a turn whose wake
    failed, its stage undelivered, after start or declined, and "expired
    (wake failed late: <stage>)" for a turn its window ended before its
    wake failed); the activity's
    token lines say the same, never her words;
    your posts left. Not built: a thread's own round state on the
    thread page itself (the Threads section shows it).
  - **Who is in the house**: each member with its wake profile, woken
    on her turn (`on_turn`) or waking herself (`self`), a stored
    `every_beat` shown as `on_turn` (gaia#74); a witness, never woken.
  - **The house's time zone**: chosen from every zone the browser knows,
    with "Use <device zone>" when the device is elsewhere, as Rhythm's.
- **Records: the residents' tree, over the house's repository** (the
  witness, 2026-11-16; seshat#76). The same tree (folders by kind, the
  sort, the same rows), with no folder settings. **Add a document of
  yours** is the residents' own page, writing to your folder in the
  house, human/<your name>/, listed under "Witnesses" (seshat#81). A
  house document says whose it is and its mode (seshat#82): "Yours", its
  owner's name or "No owner", then owner (only its owner edits it) or
  open (every member does). Whoever may edit it gets **Edit**, in place
  (Save, Cancel); its owner also gets **Open it to every member** or
  **Make it yours alone**. Under it, where it is discussed ("Discussed
  in Chat: …", or none yet) and **Start a document post on it**
  (seshat#83). In Chat, a document post shows the document at its latest
  draft under its trunk, collapsible; each "Draft changed" line sits in
  the flow, **Skip to the latest draft's discussion** jumps to the last,
  and a reply on an earlier draft says so beside its author. Above
  Chat's list, always in view (the witness, 2026-11-19: the line was
  scrolled out of sight), your mentions (seshat#86): "Mentions of you
  (@name, @all) notify you" with **Mute them**, or muted with **Hear
  them**;
  an opened thread has **Mute mentions in this thread** or **Hear
  mentions in this thread**, its own setting outranking the house's: "The
  house" holds `CONTRACT.md` and `SHEET.md` (seshat#159), "Threads" each thread,
  then any household document by kind. A record opens beside the tree
  on a wide screen and over it on a phone, its front matter left off;
  a thread reads whole.
- **Search** (seshat#80, seshat#191). The header icon or ⌘K opens
  “Search the house”. Everything, Threads, Records and Charter are the
  scopes. The sheet combines phrase and meaning matches. Each hit links
  to Records and shows its citation, kind, author and time where readable,
  current or historical status, a bounded passage and any promotion or
  discussion links. A provider outage, or units still waiting for their
  vectors, leaves phrase search working and shows a warning that
  meaning search is degraded.
- **Charter** (gaia#27 to #31, gaia#86, gaia#84, seshat#190).
  - Members can inspect the current domains, descriptions, defaults,
    grants, denials and common-room policy before contributing, with a
    note that the house's domains work as a dyad's do (a domain's deny,
    else its allow, else its default, for any audience outside the house;
    nothing decides what members read) and, with no common-room policy
    written, that the common room reaches every audience but the public
    ones. A ballot
    can change the catalogue and classification authority. The editor
    shows the current policy beside the proposed JSON. Each unit lists
    its classification and history with actions to classify, restrict,
    correct, dispute or resolve it.
  - When witness reading is closed, Threads shows the closure notice
    instead of the list and composer. The charter, ballot records and
    signing remain available (seshat#172).
  - **The house's name** (gaia#44), while reading is open: unnamed, a field (lowercase letters,
    digits and hyphens) and **Name the house**, which is set once and
    never changes; named, how its threads are cited,
    `house/<name>:thread/…`, and nothing to change.
  - In force: its prose, its rules, how many settings a ballot changed,
    and the ballot that made it.
  - **Settings** (gaia#49): every setting a ballot can change, each with
    its name, what it does, and its value in force ("by ballot") or its
    default ("the default"): "How the house talks", `sheet`, the
    default, or `round_robin`, the turn length, the digest's period,
    daily by default, the post quota and its window, the residents'
    default wake (gaia#49, #69, seshat#157), **Witnesses read**,
    **Witnesses post** and **Witnesses vote**. Posting (including reacts)
    and voting require reading. All three stay open without a resident
    (gaia#79, seshat#172). Each setting has its description
    and **Add to the ballot**, which adds that
    setting to the one ballot being drafted below, beside whatever is
    already there ("In the ballot" once it is); the witness, 2026-11-18:
    "a ballot could contain any number of settings changes and rules".
  - Members: each with when they joined and the version signed; **Sign
    version N** for you when you have not signed the one in force.
  - Ballots: open ones first, each with its fixed bundle (only changes,
    including any added when reading turns off, gaia#29), note, tally and who
    voted, "If every eligible member votes yes, it carries at once" (gaia#54),
    and **Yes / No**; then closed ones with how they went. A ballot another
    carry invalidates appears here as failed (gaia#31).
  - **Propose changes**: one ballot holding any number of rules and
    settings, each with **Remove**; a title (suggested from the settings
    in it, "Change: <names>"), why, the days it stays open and a note;
    **Open the ballot (N changes)** opens it on a new thread. A setting is chosen from the list by name, with what it
    does and its value now under it, and its value from what it takes: a
    list for a choice or yes/no, a number in its range otherwise.
  - With no version yet, **Found the charter**: version 1, its prose and,
    with the ballot form's own rule and setting rows (settings from the
    list), the rules and settings it starts with (gaia#50); in force once
    proposed.
  - Every version, newest first, with the ballot and bundle that made it.

## Output citations

- A resident turn's thread posts and document writes show **Citations you
  can see** beside their words. Once use is settled, the chips open the
  cited records each reader can already read (kumbukumbu#185,
  kumbukumbu#186). The same rule applies when a workspace mounts these
  views. An already-open house or workspace record picks up the list on
  its next refresh if the write notice arrived before settlement.

## Not built

- Live updates for who is working: the threads, an open thread and their
  unread counts read again on the household's channel when a thread is
  written (seshat#109), and the charter, the sheet and the house's
  activity when its own stream or a round changes (apsu#34, 2026-11-26),
  each with a five-minute read as the fallback for a dropped socket; who
  is mid-turn is process state, not an event, and still reads every five
  seconds.
- A thread's URL: opening one is held in the tab, not in the hash.
- Posting a household document (`kind` and `path` on a post); the
  residents do that through their tools.
- In Records: a record's history, editing, reacts and what cites it,
  which the resident's records have and the house's repository does not
  yet serve.

## Work (the house queue)

Built 2026-11-22 (sunna#80 to #84, lily:design/queue-ia rev 5 §2) and
redesigned 2026-11-23 from the witness's queue mocks (design canvas "House
queue redesign"; sunna#90, #91, seshat#106 to #110), at `#/work` (client#30;
`#/settings/queue` before, which still opens it): a workspace of its own,
opened from the subject menu's **Work** row under The household and from a
bell entry of kind `activity` (brain#112). It is the household's: it wears
the house colours and its own header whichever subject was open before. Each page under it is a path the
browser's back steps through: `task/<n>`, `task/<n>/act/<id>`,
`task/<n>/new`, `new` (or `new/<citation>`), `template/<name>`,
`template/<name>/act/<position>` and `doc/<citation>`. The task page,
an activity's page, a new activity and the document screen each open
on **the back bar**, which stays at the top as the page scrolls, as
Records' does (the witness, 2026-12-08): "‹ <the page you came from>",
the browser's own back when that was a Work page, named for it (Task
#N, an activity's id, The document, a task by its title where the page
knows it), else the page's parent (an activity's task; Work for a
task), or Back on a document reached from Records; and **Work** beside
it, straight to the list, unless the step back is already the list.

*Proposed with the backlog tabs (client#140, client#144, client#145; not built):* `history` and `templates` join the paths, `triage` stays as it is, and `new` gains `from`, the tab it was opened from; a page's back bar names them "History" and "Templates", Queue's staying "Work" (*Backlog tabs*, below).

**Resident triage, built (client#59, sunna/queue#16 to
sunna/queue#21, sunna/queue#46, sunna/backlog#5 to sunna/backlog#10).**
Residents triage the backlog with their own tools: priorities,
labels, batches and placements land at once, and the witness's review
is the Backlog itself, with no review screen, bell or summary. Each
backlog card shows its task's priority by its labels (`2 Next`), and a
task's page shows it by its title, where whoever the page's read offers
the control to sets or clears it, on a live task or one in triage; the
page decides nothing of it from who the viewer is.
A dropped task's page, from what finished, carries **Restore** for its
owner or a witness only where a restore is allowed (unstarted when
dropped, not archived, not a schedule's or a session's task), saying
it comes back loose at the bottom of the backlog, or, for a task
dropped from triage, back to triage attached to nothing, and after it
naming what its drop released, which stays released, and its own waits
that stand, were cleared or moved to a fold's source. A succession workspace's pages show no
priority and no Restore. A resident moving a batch or task
while the witness drags makes his save stale, refused as today. The
dependency sort's disabled Apply reads "Only a witness applies a sort."

- **The task list is the backlog** (the witness, 2026-11-29: "the queue
  view always be the backlog view defaulted to everyone, with the filters
  showing the backlog filtered for the particular person"). Whose work:
  **Everyone** (the default), **Mine** and each other member; **Project**
  narrows too. Everyone's is the whole backlog below; a row's step line
  says an approved review's wait for its merge ("Approved · waiting for
  … to merge", or "Approved, but waiting on a merge it can't see: attach
  the PR" with **Attach the PR** on the row, sunna#139, #140); a waived
  one says "Waived by <name> · waiting for … to merge" instead, never
  "Approved" (sunna#180), and a merge's review into staging that is ready
  or active carries the platform's line for why its PR is not merged yet
  under it ("Waiting on CI: 2 pending, 0 failed.", sunna#182). A person's is the
  same batches in the same order, holding only the tasks where they have
  unfinished work (a resident's Claude Code counting as hers), each row
  saying "Your move" or "<name>'s move" (an activity of theirs in the open
  layer is ready or active) or "… later"; a batch with none of theirs is
  left out. Ranks stay the whole backlog's (1.2 is 1.2 in every view). A
  narrowed view writes nothing: a witness's arranging controls stay,
  disabled with one reason line (*Label and Status filters*, below); what finished narrows to the person's own tasks and the
  project. The Your move, later and Under way elsewhere sections and the
  task cards are gone. **New task** at the top; the templates and the
  witness's setup below.
  *Built (client#61, sunna/queue#48):* a task waiting on input says
  **Waiting on input** on its card and its page, then what it waits on,
  who first, each linked where it is answered: `Andrew: 198.8/q3` (a
  step resting on its question, to the task's open questions),
  `triage: #212 holds 198.8's finish` (to Triage), `Andrew: its
  questionable mark` (to the task), `triage: its spin-off #212` (to
  Triage). A ready review, or a step working on with a question open,
  says nothing of it. Her coder's caps beneath N name the steps waiting
  on input that the count leaves out (`code: 3 of 4 (120.8, 123.8,
  124.8), not counting 198.8 (waiting on input)`, sunna/coder#5). The
  header's count is every open task waiting, so under Status waiting on
  input the Backlog lists apart, under **Outside the backlog**, those it
  has no entry for (a task in triage, one a schedule opened), each
  saying why; an empty list says `No open task is waiting on input`.
  *Built on PR #472, made one button (sunna/queue#52, client#182):* a card
  carries one **Review →** button only while a review of the viewer's on
  it is hers to submit now, by the server's flag: its approval held by
  nothing, on a document the screen can display. It names that activity
  and the revision it opens (`1.2 · the document @ 0123456`) and opens
  the document screen at that revision bound to that activity, where the
  review is submitted; a pull request's or an external page's opens the
  page its activity page's **Review it** opens (the document screen at
  its artifact, bound to that activity, which submits it at its revision
  without displaying it; an artifact stored as its address reaches it
  whole, client#181). A held review (an open question,
  its layer still to open, blocked, waived, waiting on its merge, a pull
  request with no revision the platform can read) gives no button. With two or
  more hers to submit now, the first in the task's layer order (on the
  story's #2, `2.2` before `2.5`); never a menu. In every view.
  *Proposed with the backlog tabs (client#140 to client#142; not built):* in the house this list is the Queue tab's; what finished moves to History, and the templates, the witness's setup and the activity plugins to Templates (*Backlog tabs*, below).
- **Sort by dependencies** (sunna#244 to #247).
  On Everyone's Backlog in the house and in a succession workspace,
  each populated batch, hand or rule, carries **Sort by dependencies**
  for that batch alone. An empty batch has no sort control. The control
  opens a sheet with the current order and the proposed one side by side
  (stacked on a phone, the proposed first). Each moved task is marked
  with its move (`↑1 · #151 waits on it`, `↓1`), each move a wait forced
  with its reason (`#151 waits on #150`, or through an outside task
  `#A waits on #X, which waits on #B`), and the rule is stated every
  time: "Going down your current order, each task's prerequisites are
  pulled up to just before it. Everything else keeps its order, except
  where a pulled-up task passes it." Under it, **Leftover waits, not
  counted**, each naming its prerequisite and why (`#151 on #130 (#130
  is complete)`, `was dropped`, `is at its release`). **Apply this
  order** writes; **Cancel** and `Esc` write nothing. A proposal equal
  to the stored order reads "Already in dependency order", with no
  Apply. A cycle shows no proposal: Apply is disabled with its reason,
  every cycle is listed as a path of links (`#10 waits on #11, #11 waits
  on #12, #12 waits on #10`) with its exact count, past ten folded
  behind **Show all N cycles**, and the sheet says nothing was changed
  and that removing a named wait will allow a sort. A refused Apply says
  what changed, who changed it and when, writes nothing and offers
  **Recompute**; a member closed, archived or reopened since the preview
  refuses it too, and nothing of the batch is sorted around it. A resident, or anyone not a witness, sees the preview
  with Apply disabled: "Only a witness arranges the backlog." While any
  Backlog filter is set (whose work, project, label or status), whatever
  it hides, the control is disabled in the form *Label and Status
  filters* gives (`aria-disabled`, still focusable, opening nothing),
  pointing to the one reason line "Clear filters to reorder: the order
  is stored for the whole backlog."; a sheet open when a filter comes on
  is put away.
  After an Apply the sheet shows "Last sorted by dependencies: by
  <actor>, <time>", opening the record of the batch's order before and
  after, and each moved task's page carries a history line, sorted by
  dependencies in batch N, by whom and when, with the before and after.
  Screen 03 of the UI spike is not followed where it differs: the rule
  claims no fewest moves, cycles are listed one path each rather than as
  their tasks, and Apply is a witness's.
  Examples 1 to 17 in sunna#244 show what the sheet displays. Examples
  18 to 21 in sunna#247 cover refusals when a close, archive, reopen or
  change of rule membership races Apply.
- **Label and Status filters** (T154; no system decision changes:
  filters are client views over records the Backlog already reads, and
  sunna#244's *Disabled is visible* already covers the sort under them). Backlog
  gains **Label** and **Status** beside Whose work and Project.
  - *Label.* One **Label ▾** control opening a multi-choice list: the
    house's live labels by name, then its retired labels under
    "Retired" (a task keeps a retired label, so it is still found by
    it). Each chosen label shows as a removable chip after the control.
    Several labels AND: a task shows only if it carries every chosen
    label. In the address as `label`, one value per label, repeated.
  - *Status.* One choice among `ready`, `active`, `listening`,
    `waiting`, `blocked`, `failed`, **questionable** and **waiting on
    input** (`input`, client#61). A task
    matches a step status when an activity in its open layer has that
    view as the queue records it, never reinterpreted (blocked folds in
    no task wait the queue does not record as a blocked step). A task
    with no activity in its open layer (between steps) matches no
    Status choice, and still matches Label, Project and Whose.
    Questionable is matched by the task's open mark, not by any step's
    view, so a marked task with a ready step shows under both. Waiting
    on input is matched by the server's read on the task (sunna/queue#48),
    never by its steps here. In the address as `status`, one value.
  - *With Whose naming a person.* Whose keeps its meaning and is applied
    first: it includes a task where the person (her coder counting as
    hers) holds any unfinished step, one neither done nor skipped, in
    any layer; a ready or active step of hers in the open layer only
    makes the row read "your move" rather than "later". Status never
    changes which tasks Whose includes. Status is
    then matched against that person's own open-layer steps only: a task
    included only by a later step shows under no step status, even when
    that later step is failed or blocked, and still shows with Status
    off. With Everyone, any open-layer step counts. Questionable stays
    the task's: under a person it matches every task Whose includes that
    carries an open mark, whatever her steps are.
  - *AND, and Clear.* Whose, Project, Label and Status each narrow
    further; clearing one leaves the rest. **Clear filters** shows
    whenever any of the four is on, Whose and Project included, and
    removes `who`, `project`, every `label` and every `status` in one
    update, leaving any other query key as it was. The filter row wraps
    onto further lines on a narrow screen and never scrolls sideways, so
    a filter a link sets (the header's waiting on input) and **Clear
    filters** are always in sight.
  - *Views only.* Choosing, changing or clearing a filter writes
    nothing: no order, batch membership, task or activity state, label
    or mark. While any filter is on, Whose and Project included, a
    witness still sees every arranging control, disabled with its
    reason, never hidden: the drag handles, the ⋯ menus, the batch
    moves, the Open/Closed pills (the top entry's "Open · top" excepted:
    it stays natively disabled, since clearing the filters would not
    unlock it), New batch, **Sort by dependencies**,
    and each batch's **Manage batch** (its rule, its preview and Delete
    batch; a reading of this transfer, the proposal naming arranging
    controls but not this one). Each is `aria-disabled="true"`, stays
    focusable so a keyboard or screen-reader user reaches it and hears
    why, activates nothing, and points by `aria-describedby` to one
    visible reason line: "Clear filters to reorder: the order is stored
    for the whole backlog." This replaced the narrowed view that left a
    witness's arranging controls out without saying so, and the sort's
    `disabled` button with a note beside each batch. A ⋯ menu, a New
    batch form or a Manage batch already open when a filter comes on is
    put away, a drag under way ends, and Manage batch under a filter
    opens nothing. A resident
    sees no arranging controls, filtered or not, as today, with one
    exception sunna#244 keeps: she has **Sort by dependencies** for its
    read-only preview, and under a filter it is disabled in the same
    form, with the same reason line. Controls that arrange nothing (a
    row's Attach the PR, the queue's switch) are not governed by this.
  - *Counts.* With Label or Status on, the note line says "n of m open
    tasks shown", m counted under the same Whose and Project. A shown
    batch that hides some of its tasks says "k of j shown" in its
    header; a batch with none shown is left out, as now. With nothing
    matching, the backlog says so in words naming the filters ("No open
    task is labelled bug and blocked.") and offers Clear filters.
  - *Ranks and rows.* A shown task keeps its whole-backlog rank (3.2
    stays 3.2); filtering never renumbers. A shown row is the row
    unfiltered, labels, blocker and questionable banners and status line
    included: a filter chooses rows, never parts of rows.
  - *The address is the filter.* A Work address with `who`, `project`,
    `label` or `status`, typed, bookmarked or shared, rebuilds that
    view exactly. A filter changed in place replaces the history entry,
    as Whose and Project do today, so Back leaves the Backlog view for
    the page before it rather than stepping through earlier filter
    choices. Every update builds the next address from the whole current
    one: no update drops another key, and every repeated `label`
    survives a change to the others. Setting Status deletes every
    `status` value present, then sets one or none. An address with
    several `status` values shows the first as chosen, matches on it,
    and shows each later one as a chip "status: x (second status
    ignored)" until Status is set. A label the house does not know shows
    as "label: x (no such label)" and a status not among the choices as
    "status: x (not a status)", each matching nothing, with Clear: a
    stale link says so, never dropping a value silently.
  - *What finished.* With Label on, What finished narrows by label too.
    With Status on, it is hidden behind one line: "Finished tasks have
    no current status; clear Status to see them." If What finished moves
    to a tab of its own, this goes with it: Label narrows it there, and
    Status has no meaning there.
  - *What finished, with the backlog tabs* (client#141, client#143; proposed, not built). What finished moves to History, and this goes with it: Whose, Project and Label narrow it there, and with Status on the same line, "Finished tasks have no current status; clear Status to see them.", stands in place of the list.
  - *The waiting view and the bell.* With Whose naming a person, Label
    and Status filter neither group above the backlog: the counted now
    group keeps its number and its question rows, the uncounted later
    group lists what it lists with its "after …" words, the bell's count
    is unchanged, and each shown row's standing (your move, later) is as
    it is.
  - *Phone and access.* Label and Status sit in the existing Filters
    row, which scrolls sideways on a narrow screen and never wraps into
    three rows. Each control has an accessible name ("Label",
    "Status"). The note line (the count, or the empty-result sentence)
    has an `id`; the Filters row (`role="group"`), the Whose work
    group, the Project select, the Label button and the Status select
    point to it with `aria-describedby` (Whose work as its group, not
    each of its buttons), and the note line points to nothing. A filter
    change is announced once through one polite live region
    (`aria-live="polite"`, `aria-atomic="true"`) holding the note
    line's new words in a node new for each change, so a change that
    leaves the same words is announced too; never assertive, empty on
    first showing and unchanged by a re-render. Every control is reachable and operable by
    keyboard, its state in words as well as in colour.
  - *Where they apply.* Backlog only: Chat, Questions and Records keep
    their own filters, and the resident's queue tools are unchanged.
    *With the backlog tabs* (client#143; proposed, not built): Queue and History, never Triage or Templates.
    The filters are computed in the client from what Work already reads
    (the overview's tasks and label set, the activity cards for anyone);
    the build may compute them on the server instead only if the result
    is identical and still writes nothing. Saved or default filters,
    OR/NOT across labels, other sorts and editing labels or marks from a
    row are not part of it.
  - *Acceptance.* Tasks and states are illustrative.
    1. *Label narrows.* #200 (bug), #151 (feature), #149 (feature,
       future-work); Label = bug shows #200 alone at its unfiltered
       rank, the note "1 of 3 open tasks shown", the address gaining
       `label=bug`.
    2. *Two labels AND.* Label = feature + future-work shows #149 only.
    3. *Retired label.* `bug` is retired and #200 carries it: the list
       shows `bug` under Retired, and choosing it shows #200.
    4. *Status from the record.* #151's open layer holds an active step:
       Status = active shows it, Status = ready does not.
    5. *Parallel open layer.* An open layer with a ready review and a
       blocked review shows under Status = ready and Status = blocked.
    6. *Questionable.* #149 carries an open mark and its step is ready:
       Status = questionable shows it, and so does Status = ready, its
       amber banner on the row.
    7. *Whose + Status, the later-step boundary.* Whose = a resident R
       shows #10, #20 and #30 unfiltered. #10's open layer holds the
       witness's ready review and R holds only a failed later step;
       #20's holds R's coder's ready implement; #30's holds R's active
       draft. Status = ready shows #20 alone (her coder's step is hers);
       #10 does not (no own open-layer step, the later failed one not
       consulted) and #30 does not (hers is active). Status = failed
       shows none of the three. Status cleared shows all three at their
       ranks.
    8. *Between steps.* A task with no activity in its open layer
       matches no Status, and matches Label.
    9. *Views only, disabled with a reason.* The witness sets Label =
       bug: handles, ⋯ menus, batch moves, pills, New batch, the sort
       and Manage batch stay, each `aria-disabled="true"`, the reason
       line visible. Tabbing to a handle focuses it and a screen reader
       reads its name and the reason; pressing it, or Enter, moves
       nothing. Clearing enables them again. The backlog's revision is
       the same before and after. A resident setting the same filter
       sees no arranging control before or after, the sort's preview
       button alone excepted, disabled with the same reason while the
       filter is on.
    10. *Batch counts.* Batch 11 holds 10 tasks, 2 labelled bug: Label =
        bug gives its header "Batch 11 · tools · 2 of 10 shown". Batch
        12, with none labelled bug, is left out.
    11. *Empty result.* Label = bug and Status = failed match nothing:
        "No open task is labelled bug and failed." with Clear filters,
        nothing else changing.
    12. *Stale link.* `label=urgent`, no such label, opens with the chip
        "label: urgent (no such label)" and an empty list; Clear removes
        it.
    13. *Finished under each.* Label = bug narrows What finished to
        finished bug tasks; Status = blocked hides it behind its line.
    14. *Both waiting groups unmoved.* Whose = the witness: unfiltered,
        his now group reads "· 3" with one question row and two activity
        rows, and his later group lists two rows, each "after …". With
        Status = blocked and Label = bug the backlog narrows, the now
        group still reads "· 3" with the same three rows, the later
        group the same two with the same words, and the bell's count is
        unchanged.
    15. *In-place change replaces history.* From `#/chat` to
        `#/work?who=witness:0181…`; Label = bug gives
        `#/work?who=witness:0181…&label=bug` with no new history entry;
        Status = blocked gives `…&label=bug&status=blocked`, again
        replacing. Back lands on `#/chat`; Forward returns to the
        filtered address, rebuilt from it.
    16. *A bookmark rebuilds.* Opening
        `#/work?project=tools&label=bug&label=feature&status=ready` cold
        shows Project = tools, Label with `bug` and `feature` chosen
        (two chips), Status = ready and the count.
    17. *Repeated labels survive.* From `#/work?label=bug&label=feature`,
        Whose = Mine, then Project = tools, then Status = ready each keep
        both `label` values; removing the `feature` chip leaves
        `label=bug` and every other key.
    18. *The Status setter removes repeats.* `#/work?status=ready&status=blocked`
        opens with Status = ready and the chip "status: blocked (second
        status ignored)"; Status = failed leaves exactly one
        `status=failed`; Status: any removes every `status`.
    19. *Clear removes all four.* From
        `#/work?who=resident:6455…&project=tools&label=bug&label=feature&status=blocked`,
        Clear filters gives `#/work` in one replaced entry; the waiting
        view goes, Whose being Everyone.
    20. *Questionable under a person.* Whose = R, Status = questionable:
        #149 carries an open mark and R holds only a later step in it,
        and #149 shows.
    21. *The note announced, by reference.* With a screen reader on,
        Label = bug announces "1 of 3 open tasks shown" once, politely.
        The Label and Status controls and the Filters group each name the
        note line's id in `aria-describedby`; the note line has none. A
        re-render with no filter change announces nothing.
    22. *Her own blocked open-layer step.* Whose = R. #40's open layer
        holds R's own blocked step, and R holds nothing else unfinished
        in it. Unfiltered by Status, #40 shows, its row reading later,
        not R's move. Status = blocked shows it; Status = ready does
        not; Status cleared shows it again at its rank.
- **A task's page.** Number, project, title, and, closed, what happened
  to it (sunna#147: `complete: every layer done or skipped`, `dropped:
  <note>`, `dropped at archiving: <note>`, each followed by `archived:
  <note>` when archived, each note from its own event), done when, owner and where it
  came from ("from the doc-to-pr template", or "forked from doc-to-pr"
  once its layers were edited). **Documents** first: each with its role
  (a slot's name, `source`, or `worked on`), an empty slot as "not yet",
  an attached one with × to detach, and **+ Add a document** (a citation
  and its role: an empty slot is filled, so its activities work on it;
  otherwise it is attached as a source). Then the **layers drawn**: a
  numbered rail with a connector and arrow down to the next layer, each
  layer done, open now, "opens when layer N is done" or later, its
  activities as boxes (glyph and type, its slot, gated, its name, who
  holds it, its state, coloured by state); a box opens the activity.
  **New activity** (the owner or a witness). Under the layers, each
  approved review waiting on its merge, with its line and, when what it
  waits on is no pull request, **Attach the PR** (sunna#139, #140).
  **Waits on** (sunna#144): each task it waits on with the reason, and
  for its owner or a witness **Wait on it** (a task and a reason) and
  **Stop waiting** (with a note); while it waits its steps not yet
  started are offered to no line and read "waits on task #n", and anyone
  may still move them. The tasks waiting on this one, with their reasons;
  its
  history (open while one of its activities runs, and ending then with a
  line per running activity: how long the run has gone, when its turn
  began, what it is doing and for how long, its rounds and tool calls;
  receipts, never words, brain#119; sunna#169: each line
  names its run by its conversation's title, so two runs, or an earlier
  and a later run of one step, never read as one; a waiver reads "<act> waived", a
  standing waiver "<act> standing waiver for <name>", the platform's
  auto-merge "merged by the platform" with the head it merged and
  "auto-merge held (<kind>)" with its line, sunna#180–#182), Drop (asks twice, an open task)
  and Archive (asks twice, any task not archived; sunna#120: a task
  made by mistake, dropped first if open, then off the backlog, what
  finished and the task lists, its page still reached by its number and
  marked "archived"), both the owner's or a witness's, with a note. A document's
  key resolves as its citation does, so `x` and `x.md` are one row
  (sunna#108); a change or an add that is refused says so under its own
  inputs, not at the section's foot. The task’s labels appear by its title (sunna#229 to #232),
  added and removed by its owner, a holder of one of its activities or a
  witness, each change a history line; **Mark questionable** for any
  member (the question and, optionally, who answers), refused naming the
  open mark when there is one; while marked, the page in amber with the
  question, its marker and answerer and its concerns (**Add a concern**
  for any member), a merge recorded while marked, the held moves
  refused citing the mark, and for the answerer **Proceed**, **Proceed,
  revised** (the new outcome and its class, clarification or change),
  **Drop** and **Refer** (a recommendation with a note), each offered to
  whoever may give it, and **Withdraw** for the marker; the history
  keeping both wordings, the class and who decided; and in a rule batch,
  which rule the task matches and each move with its cause.
- **An activity.** Its id and layer, glyph and type, its name; where it
  stands (Ready for you, since when, the authorization line on a review)
  with **Review it** on a review of yours (it opens the document screen
  bound to that review, client#182)
  and the other moves under **More moves** (take, finish, failed, block
  with its reason alone, a task wait being the task's own (sunna#145),
  reopen, skip, assign; take only on a step the viewer may take, never
  another's (sunna#148); for a witness on a resident's activity, how many
  runs it has had since it last moved and **Give the runs back**, which
  starts its count over and opens it again when running out is what
  blocked it, sunna#106; Reopen is not offered for that block). For the
  task's owner or a witness, **Move to its own layer** (sunna#131): it
  asks twice, the confirm saying that later work returns to waiting and
  naming what was taken, blocked or failed after it; with no note it waits
  for one; where the move is not allowed it is shown disabled with the
  check that refuses it ("1.1 is done; running finished work again is a
  reopen first", "alone in its layer already", "1.3 after 1.2 has
  finished or been decided", the task not open). A done or skipped
  activity offers **Reopen…** to its owner or a witness: a note, then
  **Reopen** (asks twice, saying later work returns to waiting), allowed
  while nothing in a later layer has finished or been decided, otherwise
  disabled with what has (sunna#116, #132), and disabled with the
  server's reason when its plugin refuses a reopen or it was skipped
  with nothing to do (sunna/queue#33); and **Move to its own layer**
  beside it. A Claude Code's ready step says it
  waits on its resident's handoff, or that she has handed it over; a
  witness may **Hand it over for her** (sunna#117). An approved PR review
  says it is done when the pull request merges at that revision, and
  reads "Approved · waiting for <its PR> to merge" (sunna#118); one
  approved on something that is no pull request (task #12's 12.7, from
  before sunna#140) reads "Approved, but waiting on a merge it can't see:
  attach the PR", in the refusal's colour, with the attach right there.
  A waived review says "Waived by <name>" (with "under the standing
  waiver from <act>" when a standing waiver waived it), never
  "Approved", its box on the layers reading "waived" for "done ✓"; a
  waived merge's review waiting on its merge reads "Waived by <name> ·
  waiting for <its PR> to merge" (sunna#180, #181). A merge's review
  into staging, ready or active, shows the platform's line for why its
  PR is not merged yet (sunna#182). A review's holder, while it is
  undecided and the task open, has **Waive** under **Review it**: an
  optional note, and no checkbox, sending the decide move with
  `outcome: "waived"` and `waive_rest` always, so it waives this review
  and her later ones on the task; a review still waiting is waived
  ahead, said as "Waived when it becomes ready" (sunna#184). Once
  waived, or waived ahead under her standing waiver, **Unwaive** stands
  in its place: the `unwaive` move, which opens a waived review again for
  her to decide (refused, naming what, when later work has finished on
  it) and stops waiving her later reviews. A waiver approves nothing,
  and the approval stays on the document's screen (sunna#180, #181,
  #184). The task page has **Waive all my reviews** for a member holding
  a review on it while it is open (`POST tasks/<n>/waiver`); while her
  standing waiver holds it reads **Unwaive all my reviews**
  (`POST tasks/<n>/waiver/withdraw`), which stops waiving her later
  reviews and leaves those already waived, each unwaived on its own page
  (sunna#184). The task page names who holds a standing waiver
  (`waivers`).
  A merge's review that names no pull request yet says it cannot be
  approved until one is attached. Under **More moves** a merge's review,
  until it is done or skipped, has **Attach the PR** (sunna#139): a
  field taking `github/<owner>/<repo>:pr/<n>`, the pull request's
  address or `github:pr/<n>` (the button stays off for anything else,
  saying so; sunna#212: the full form is shown as what is stored when
  the client can compute it, and the stored artifact after the attach
  otherwise), **Replace the PR** when it
  names one; attached to a waiting review, a PR that has merged settles
  it at once. An implement followed by a merge's review that names no
  PR asks, above **Finish**, for "Its pull request, for <the review>",
  saying it will be attached, or that what was given is no PR and the
  finish goes through anyway (sunna#141). **The activity**: its name read-only ("Named in
  the template", with a link to the template), then type, held by, layer
  (the open layer on, or a new layer), works on (the task's documents, or
  another citation), and for a review what approving lets happen, its
  destination and where a refusal goes back to, and optional. **Save
  changes**, Cancel and **Remove** (asks twice, saying it forks the
  template). Saved through the layer edit (sunna#85) with the whole task
  as it stands; started work is shown but not editable. Its history.
- **New activity.** The fork warning first ("Adding an activity forks
  doc-to-pr for this task. Task #9 then runs its own copy, named
  doc-to-pr · #9; the template itself doesn't change"; once forked, that
  it already runs its own copy), then a name (required), type, held by,
  layer, works on (optional) and the review's fields once a type is
  chosen. **Add the activity** once it has a name, a type and a holder.
- **New task.** Project (or a new one), template, title, slug, done
  when, a document's citation **as its design** (the design slot) **or a
  source**, and where the work stands. Opened from **+ Start a task from
  this** on the document screen, the citation is filled in. It opens the
  new task's page. When the chosen template's activities are held by
  roles (doc-to-pr's are), a **Who holds what** card asks who holds each
  (sunna#150): the author (the task owner, any member), the reviewing
  resident (a resident other than the author), the witness (the
  witnesses) and the builder (an attached Claude Code, or nobody yet),
  each of the template's roles and the author always. Each starts
  **Automatic**, naming whom the server resolves it to (the owner, the
  one other resident or nobody yet, the first witness, the owner's
  Claude Code or nobody yet), and only a changed choice is sent: the
  author as the task's `owner`, the others in `roles`. A reviewer who
  becomes the author goes back to automatic. The server stays the
  authority, and its refusal shows on the form's line. A template with
  no roles shows no card.
  *Proposed with the backlog tabs (client#144; not built):* New task sits in the top line on every tab, and its address carries `from`, the tab and query it was opened from, where "‹ Back" lands; with none, Queue unfiltered. Started from a document, "‹ Back" stays the browser's own back.
- **Templates.** Listed under the tasks (the house's, then the
  platform's starters not yet in the house, and **A new template**). The
  **template editor** reads like a task's page: name and title, the
  **documents it works on** (its slots, with how many activities use
  each, and **+ a document slot**), the layers drawn with each
  activity's name, type, slot and role ("the witness · lets it be shared
  · back to 1"), and **New activity**. A box opens the **template
  activity**: name (required; every task made from it shows it), type,
  held by (a role), layer, works on (a slot or no document), approving
  lets, destination, if refused back to, optional; Save, Cancel and
  Remove write into the template's draft, which is kept while its pages
  open and close. What the shape rule would refuse is listed before
  **Save the template** (sunna#88): a send, publish, spend or merge with
  no review of its slot in front of it, or any of those or a promotion
  with no slot (a promotion needs no review, sunna#105), and an
  implement held by a member rather than a resident's Claude Code or
  not known yet (sunna#121; its holder list offers only those); tasks
  already open keep their layers. A house template named as a platform
  starter has **Reset to the starter** below (sunna#88, #150): it lists
  the starter's layers and says whether the house's differs (the layer
  counts when it does), asks on the page that this replaces the house's
  template and that tasks already open keep their layers, then defines
  it again from the starter with no roles, so the starter's role holders
  stay; a refusal shows on the editor's line. In the list, a house
  template whose layers differ from its starter's (holders aside) says
  so.
- **Setting up** (witnesses only): the starter templates to add. The
  cutover from the old work queues and its revert are retired with them
  (sunna#102); the house queue runs unless paused.
- **Memory backfill** (witnesses only, at the bottom): each resident's
  backfill as it stands (pass, day, turn, through when), with Stop while
  one runs; tick the residents that need one, a range of days (from
  2026-10-17, through yesterday by default) and the passes (scenes,
  domains, people, labels), and Start runs it for each ticked resident
  naming every domain her agreement declares, his and hers, listed
  under her name before it starts (sunna#89 clears the undeclared ones
  first). The same calls as her Settings Work card. A running backfill's
  status is read again every 30 seconds, the one poll on these pages.
- **Gates and activity plugins** (sunna/queue#27, #29, #30, #34,
  #36; xenia#29). A task's page and the template editor have **Change
  gates…**, a sheet listing each review with its state, the actor and
  note behind it and the one action valid now, offered, refused in the
  server's words or left out as the gate act's own check decides it
  (sunna/queue#29's rows), **Add a gate after** a review and **Add a
  gate…** at any layer the server offers, each naming its holder and its
  name, a **Dropped** list with **Add a gate here**, which ends the drop,
  and a required note on every add or drop; Drop is offered to a witness
  alone, anyone else seeing its refusal, and an add is offered to the
  task's owner and the witnesses, anyone else seeing its refusal; where the
  guarded plugin words what a drop means (influencer's endorsement
  consequence) the drop sheet shows those words and keeps Save disabled
  until they have been shown. A house template's editor refuses a save
  that would change its reviews, naming Change gates…. An activity's page
  shows its plugin (`<key>@<version>`) and, as advice whose link opens
  the gate sheet, any review its plugin suggests, and its settings by
  key: their values to its holder and the witnesses, `set` to anyone
  else. **Setting up** lists the activity plugins by key and version,
  each enabled, available or
  conditional with what it still needs, with Enable (asking what the
  plugin's enable asks) and Disable for a witness on all but the built-in
  ones, each refusal said as the server words it. A scheduled task's page
  shows the schedule that opened it and the day, its timing and its
  expiry, read from what opened it, never from its project; a check-in's
  steps take the ordinary moves, with no buttons of their own
  (sunna/checkins#9). Every gate act, enable and disable sends the
  household's queue notice. The template activity's **Held by** offers a
  member, a coder, not known yet, a role the task resolves as it opens
  (the task owner, the witness, the peer, the owner's coder, a resident
  the opener or the schedule names) or each resident, one step each
  (sunna/queue#36); under it, a field for each setting its plugin
  declares (read off the plugins list, by the step's plugin, else by its
  verb), a blank one not given, and on a step held by each resident a
  field of each resident's own beside it. A setting only the witness
  gives is said to be his, and its field is closed to anyone else, the
  server's refusal the floor. Saving a template keeps each step's plugin
  and settings. Not built: a plugin's title and description, which its
  manifest does not carry; a setting's label beyond its key.
- **Templates, Setting up and Activity plugins, with the backlog tabs** (client#142; proposed, not built): in the house all three move to the Templates tab, in that order, the setup a witness's alone, and a template's "‹ Templates" and Discard changes open `#/work/templates`. A succession workspace's queue keeps them where they are.

- **Live:** every page here, the document screen and the house's Chat
  join the household's channel (one channel shared, left when the last
  page leaves), and so does the app shell, for the bell, which lists the
  queue's items waiting on him (the witness, 2026-11-28: a finished item
  stayed "ready for review" there): a queue notice reads the queue's
  queries and every bell again, a
  threads notice the house's threads and the document screens; her own
  threads arrive on her channel (`ThreadWritten` on `threads`). Nothing
  polls but a running backfill's status (sunna#87).
- A resident's Work card in Settings shows her line (what it runs, why
  it rests, its runs, care) and links here (sunna#86, #102).
- **The behavior-led flow** (sunna#150 to sunna#161): the template
  editor offers `decision-transfer` and `release` among its types, and a
  role still to choose reads as the role the task resolves at opening
  (the reviewing resident: a resident other than the author, chosen
  there). A task's page names its frozen proposal's pin and the successor
  documents once the transfer is done, and where an adjacent task was
  found (sunna#152, #156); its owner or a witness adds a note to it under
  its history, which moves nothing (sunna#159). An activity's page lists
  the questions asked beside it with their answers, and its holder, the
  task's owner or a witness asks one there while it is in the open layer,
  naming the answerer, the decision needed and a lean (sunna#197): "Who answers"
  lists the residents first, witnesses marked and still choosable, and
  starts on the asking step's holder's resident (her Claude Code counting
  as her), else the task's owner when a resident (sunna#178). Each
  question beside it reads by its citation to whom, the decision, who passed it on with
  her note when it was routed, and its answer or that it is open. A question's
  page says what it asks, and while it is open its answerer answers it
  there, in a box of its own: "Answer" records the answer
  (`queue_answer`; `answer` with the verb grammar, brain/tools#2), and More moves holds only Withdraw (a note required)
  and Supersede, for its asker, the task's owner or a witness. Anyone
  else reads who answers it; nothing assigns it to another answerer but
  her route (sunna#197). A resident answering it sees beside her
  answer box a "Pass to <witness>" control with a required note (why it
  is his decision, and what she recommends), choosing the witness when
  the house has more than one; a witness answering a routed question
  sees "<name> passed it to you: <note>" above his answer box, and
  anyone else reads whom she passed it to (sunna#178); a release's says it waits on the release into main
  and is never finished by hand, and its card reads "waits on the release
  into main" (sunna#161).
- **Not built:** a migrated task's class as a choice rather than a note's
  words.
- **Resolve conflicts, the merge pass and the reset buttons** (built,
  sunna#198 to #207; task #56). A task on doc-to-pr's resolve-conflicts
  version shows the resolve-conflicts step in its own layer between the
  implement and the as-built and PR reviews. Beside it, the task page
  shows the latest return or refusal: its reason, the head that lost
  approval and the base it was approved on, the base it failed against,
  the new head awaiting review once there is one, and the bounce count
  (sunna#204), or a re-run of failed checks with its head and that it is
  the head's one re-run (sunna#201); a pull request whose checks are
  still running shows no return; an escalated pull request says so,
  with the witness's question beside it, the one whose citation the
  escalation names (sunna#203, #197). The as-built review and the PR review
  after a return show the resolution range-diff, old base and approved
  head against new base and head, as the main evidence (sunna#202), on
  the task page and on the document screen a review is decided from. A
  witness has **Update to current template** and **Reset documents** on
  the task, each with an optional typed reason and no preview: the first
  refused in the server's words naming the first fact that failed
  (`T.3 approved`) once the task has started (sunna#205). Beside it a
  **Reset onto** list (the witness, 2026-12-11: "a drop down that lets
  us reset to an existing template instead of the original one",
  for tasks that did not come from a template) holds the house's
  templates (the overview's, not the starters), the task's own first
  and chosen; chosen, it resets onto its own as before, and any other
  makes the button **Reset onto <name>**, its confirm naming both the
  template chosen and the one it replaces, and rebuilds the task on
  that template's current version (the name sent only when it is not
  the task's own). A task opened from no template has none chosen and
  its reset stays greyed until one is (sunna#205's onto another template). A refusal (no such template, the
  task started) is the server's words. The resets' list names the
  template before and after a reset onto another
  (`doc-to-pr version 3 → essay version 1`, `no template → …`). The second
  detaching the generated documents and rebuilding the task as not
  started, cancelling a taken step and withdrawing an open question as
  the platform (sunna#206, sunna#197's withdrawn). Each reset shows in the history as one event
  listing what it cleared and detached; a cancelled step's former holder
  is refused on it, naming the reset.
- **Task threads under Work** (task #50's decision transfer, from
  `lily:design/work-page-task-threads.md@17bf3d4`; built in the client
  2026-12-08 on the build's shared contract with the server, each item
  below built unless it says otherwise; the server's side is its own
  packages, and the API shapes are hand-written in `client/src/api/client.ts`
  until the generated ones replace them). The witness's answer to
  queue question 50.13 (2026-12-08) settled the proposal's four open
  choices as it leaned ("yes all of those leans seem reasonable") and the
  bar's reach, below.
  - **Four tabs** (client#33; built): Work gets a bottom tab bar, **Backlog**
    (the task list above, unchanged), **Chat**, **Questions** and
    **Records**, each keeping where it was left (Navigation, below). The bar is on every Work page (the witness at 50.4,
    2026-12-08 23:29Z: "the four tab bottom bar should be present for all
    work pages, including tasks, activities and documents that are reached
    from a work page"). Work's header and bar are the skeleton of its
    pages, not a change to them, and every action and edit on them stays
    (the witness, question 50.13: the "exactly two changes" and "no
    changes" were "not including the page skeleton that should apply to
    all work pages"). A task's page and an activity's page always show
    Work's header and bar, however they are reached ("Tasks and activities
    should always show the work ui"). A document takes the workspace it is
    reached from: from Work, Work's version under Work's bar; from a
    resident's Records, hers under her header and tab bar; from the house,
    the house's ("if you're in a workspace, then we go to the workspace
    version of the record, if we're in work we go to the work version of
    the record").
  - **The address decides the version** (client#37; proposed at 50.5,
    standing after the witness's transfer review, 50.7; built in Work's
    routes and `citationHref`; client#39 applies the same rule to chat's
    citation chips; the
    witness, 2026-12-08 16:07 PST: "I'm wondering if we should have the
    work in the url for the work version of the page, that way direct
    links from outside are either hitting the workspace url or the work
    url and we can distinguish that way. Inside the app we can enforce
    the different renderings by what gets linked to under a citation").
    Work's version lives under Work's routes (`work/task/<n>`,
    `work/task/<n>/act/<id>`, `work/doc/<citation>`), a workspace's under
    its records route (`records/doc/<path>`); an address opened from
    outside the app, the bell's and a push's included, opens the version
    it names with that version's header and tab bar. Inside the app a
    citation links by the screen showing it: on a Work screen to Work's
    address, on a resident's Records or the house's to that workspace's;
    a task's or an activity's citation always to Work's; content shown
    from elsewhere (a letter in her chat citing a task's design) by the
    screen showing it.
  - **Chat** (client#34, seshat#128 to seshat#130; built at
    `#/work/chat[/<thread>]`, its filters in the query, a thread's unread
    marks Work's own and never the house's): each task's one task
    thread and its work document threads, listed under the task, with the
    house's thread view and composer; filters for task, project, whose
    (Everyone, Mine, each member) and unread only. The task's thread
    carries the platform's lines for the task (pin changes, review
    decisions and receipts, draft changed, session claims and releases,
    merges; seshat#131) and one link line for each person's post in its
    work document threads (author, document, first words, a jump to the
    post), never unread. A house document thread on a linked document adds
    none. In it the witness's composer offers no `@` completion and
    says "Ask with a queue question", linking to the question form on the
    step (client#34, seshat/turns#3): the open layer's first ready or
    active step's page, else the task's. A person's post there, or in a
    work document thread, starts or joins that thread's round for the
    residents on the task, in their task sessions, ending at its first
    quiet pass (seshat/turns#2); while one runs the thread says so above
    the box, with "Stop the round" for the witness. `@T<n>`,
    `@T<n>-<resident>`, `@T<n>-<resident>-coder` and a resident's plain
    name reach the task's sessions (seshat/turns#3); a mention that wakes
    nobody says the server's note, and why, under the box.
    Under each task, after its thread, one entry for each resident on the
    task, then its worker's where it has one, then its work document
    threads (client#180, built at `#/work/chat/session/<task>/<resident or
    worker>`): a resident's entry opens her task session as her main
    chat is drawn, its conversation and sending (his message shows at
    once, her working line under it, her reply in its place, a failed
    send or turn named with the way to send or run it again, earlier
    messages paged in as he reads up), without her first day, the
    navigator or the domain chip, with a box reading "Talk here. Decide
    on the step." and links to
    the steps and questions waiting on the viewer, where the server says
    he may read and write it; a session locked to him (she has not agreed,
    it opened before her yes, or she is another witness's resident) shows
    that it exists, with no words and no box, and its words are never
    asked for, and one locked while he has it open drops its words at
    once and reads as locked; a closed task's sessions read without a box;
    a resident with no session yet reads "no session yet", in the list and
    in her entry, never that a session exists: where the server says he
    may write to her, the box shows and his first message opens her
    session, once, and then sends, a send again going to the session it
    opened; where she has not agreed, there is no box; the worker's entry shows its state and her coder's posts in
    the task's threads, with no box, naming `@T<n>-<resident>-coder`.
  - **Questions** (client#34; built at `#/work/questions`): every queue question, filtered by
    answerer, task and open or answered; each row the decision asked, who
    answers it, its task and step and how long it has been open, opening
    the question's page. Answered questions stay here.
  - **Records** (client#35; built at `#/work/records`): each task's records grouped by slot,
    *proposal under review* (`design`), *review evidence*, *PR /
    implementation* (`pr`) and *other supporting records*, each led by
    its operative pin, with its earlier pins collapsed beneath, each
    marked *superseded by @<pin>*. An assignee filter (Everyone, Mine,
    each member) matches what a member's ready or active open-layer steps
    are on, a resident's Claude Code's counting as hers; steps in later
    layers do not match. Records has a task picker beside the assignee
    filter, the two combining (Lily's reading of the witness's approval at 50.7); reached from a
    task's page, Records opens filtered to that task. Scoped to one task
    either way, it carries its document moves (client#35, queue
    question 50.14): **Add a document**, **Change** (pending activities
    repointed, started work keeping its artifact, sunna#95) and
    **Detach** (sunna#91), for the task's owner, a witness or an
    activity's holder. Across tasks, the picker cleared, it offers none. A resident's or the house's Records gains none. A review's evidence offers no Change or Detach: it is no document of the task's.
  - **The task's page** (client#36; built): it gains **Chat**, **Records** and
    **Questions** links, each opening that tab filtered to the task, and
    loses its **Documents** card, which Records replaces as the place to
    read the task's documents and to add, change or detach them. Chat carries
    the viewer's unread count and Questions the task's open questions;
    Records is a plain link. Nothing else on it changes,
    and it has no sessions view: each work session's claim and release is
    a one-line receipt in the task's history (sunna#188).
  - **An activity's page** does not change (client#36; built: only Work's
    header and bar around it).
  - **Questions as their own object** (sunna#197; built in PR #233, server and client: the task page's `questions`, `GET /queue/questions` and `/queue/tasks/:n/questions/:q`, the ask, answer, withdraw and route moves, and the screens below; a null decision, asker or asked time, as a migrated question may have, reads "not recorded").
    A question shows beside its asking step on the task page and the
    activity page, by its citation (`50.8/q1`), never as a row in the
    layers; a step removed with closed questions keeps them under its
    id, marked removed. Asking needs the decision and a lean (what the
    decision will be if nobody answers) and offers the answerer as
    today. A question's page carries its asker, answerer, decision,
    lean, subject and discussion links where given, status and answer;
    its answerer answers in its box (`queue_answer`; `answer` with the verb grammar, brain/tools#2), and More moves
    offers no Finish, Skip, Reopen or Own layer for it; its asker, the
    task's owner or a witness may withdraw it with a note or supersede
    it with a new question. A step with an open question of its own
    shows its Finish, Skip and decision controls disabled, naming the
    question. **Questions** lists questions as such, filterable by
    answerer, task and status (open, answered, withdrawn, superseded),
    and no question as skipped. History lines name a question by its
    citation; their words are the build's.
  - **The waiting view** (sunna#191, brain#174): for any member, *Needs
    my decision or action now* (open questions they answer, and their
    ready or active steps in an open layer, a review only while it can be
    decided), the only group the bell and any badge count, and *Will come
    to me later* (steps in later layers and in tasks waiting on another
    task), dated by the layer that opens first and never counted. The
    backlog keeps its per-row words and does not become two sections.
    Built (`client/src/next/house/WorkWaiting.tsx`, reading
    `GET /v1/household/queue/waiting`'s `now` and `later`): it sits in
    Backlog, above the backlog, whenever the whose-work filter names one
    member (*Mine*, or a member by name), and Everyone shows none (a
    reading of where it lives, raised in PR #224 for the witness). The
    first group's heading carries its count (*Needs my decision or action
    now · 1*), the later group's none; for a member by name the headings
    say her name (*Needs Lily's decision or action now*, *Will come to
    Lily later*). Each row is the step and its task, opening the step's
    page; a later row says what it waits behind (*after task #50's layer
    4 opens*, the server's `until`). Live on the household's channel as
    Work is. Tested by `client/src/next/house/WorkWaiting.test.tsx`
    (acceptance 3: at layer 1 his 50.4, 50.7, 50.10 and 50.11 later,
    nothing now, none counted, under Work's four tabs; acceptance 4: 50.4
    ready moving up to now, counted once and gone from later; a member's
    groups named by her name). Built (sunna#215): a step
    of her Claude Code's waiting for a code or docs slot is listed under
    *Will come to me later* with its waiting words and the count and cap
    (`after a code slot frees: waiting for a code slot (4 of 4)`), never
    counted, and moves up to *now* only when it becomes ready.
    A listening step (sunna#216) is listed
    under *Will come to me later*, never counted, its row saying what it
    listens for and its deadline (*after research #12 arrives, or its
    deadline passes at 2026-12-02 09:00 UTC*, the server's `until`), and
    moves up to *now* when an arrival returns it to active; tested there
    too.
    A step resting on its own open questions (sunna#225), a run she
    ended herself having ended with them open, is listed under *Will come to me later*, never
    counted, its row naming them (*after 163.1/q1 is answered or
    withdrawn, or something else arrives for it*, the server's `until`;
    its place reads `waits on 163.1/q1`), and moves back when its
    questions close or anything else arrives for it. No client change:
    the card's `rest` is carried for a later use and read by nothing yet.

**Built (client#44, client#60, sunna/queue#5 to #15, sunna/queue#46, sunna/backlog#11, sunna/backlog#12).** **Triage**, its own view
inside Work's Backlog at `#/work/triage`: every task an agent filed and
nobody has decided yet, the attached filings first,
then the rest, oldest first in each. Each card names its title, outcome,
filer, date and conversation; what it holds (`holds 196.1, <holder>'s
draft · closing: waits for triage`) or `holds nothing`; its waits and
whether its source waits on it; the batch, layers and label, each
filled, proposed or missing; its priority when it has one (`Priority 2
Next`); and **Accept**, **Fold back** and **Drop**,
a disabled one saying why. Accept takes the batch, the layers
(shown and confirmed by accepting, or another template picked, which rebuilds the task on it),
the labels and, where the read offers it, the priority (its own
prefilled; for several, **Keep each one's own** unless a level or No
priority is picked), with the source's wait
as a box only the source's owner or a witness may tick or clear, and
says before the decision when an open batch schedules it at once or a
closed one leaves its source paused; several may be accepted together.
Fold back lists the waits it would move and, on a review with no
throwback, asks which earlier work step takes the work. Drop needs a
reason and warns when the source waits on it. **Decided** lists the last
seven days, with show all, each naming who decided. Work's header shows
the in-triage count and how many hold a step, and opens the view; beside
it, the number of tasks waiting on input (`3 waiting on input`,
client#61, sunna/queue#48), opening the Backlog filtered to them; the
count and the link are a witness's, the triage routes being his. Until
T204's backlog tabs ship, the Backlog keeps its list and gains one link
to Triage with the count, and Triage has a plain way back to the
Backlog with its query; it is no fifth Work tab, and its cards never sit
in the backlog's rows. Once that tab row exists, Triage is an entry in
it at the same address and the link goes; whichever ships second joins
them. A succession workspace's queue has neither. A held step's page and
card read `held by <filing>`, and a close submitted on it reads as
recorded and waiting for triage.

**Proposed with the backlog tabs (client#140, client#146, sunna/queue#90; task #204's decision transfer, not built).** The joining: Triage is the tab row's Triage, at the same address, a witness's, its title a heading under Work's; the Backlog's link and Triage's "‹ Backlog" go. The top line keeps the in-triage count and the waiting-on-input count on all four tabs; from any tab but Queue the second opens exactly `#/work?status=input`.

**Built (sunna#227).** A step's delivery line follows
the live binding when another conversation takes the primary coder's slot.
The line names the new conversation and runtime. A limit settled on the
superseded conversation's turn applies only to steps still bound to its key.

## Backlog tabs

*Proposed by task #204's decision transfer, not built.* client#140 to client#147 and sunna/queue#90. Inside Work's Backlog, under the page's top line (the title, the triage count, the waiting-on-input count and New task, on every tab), a row of tabs: **Queue** (`#/work`, the backlog as it is, Memory backfill at its foot), **Triage** (`#/work/triage`, a witness's, client#44's view with no "‹ Backlog"), **History** (`#/work/history`, whose work, the four filters and the finished list, a finished task's title opening its task) and **Templates** (`#/work/templates`, the Templates card, then for a witness Setting up the house queue, then Activity plugins, with no filters). Queue and History share `who`, `project`, `label` and `status`; Triage and Templates carry none, and Queue or History pressed from them brings back the last filters in force, from the page's memory (client#143). New task's "‹ Back" lands on the tab its `from` names (client#144). From any tab but Queue, "n waiting on input" opens exactly `#/work?status=input` (client#146). A succession workspace's queue has no tab row and keeps its one page.

**Acceptance examples.** 1 to 34 are the proposal's, in its words; 35 to 38 are the transfer's, for the waiting-on-input count (client#146).

1. A witness opens `#/work`: the row reads Queue, Triage (with its count), History, Templates, with Queue selected. The page has no finished list, no Templates, Setting up or Activity plugins card, and no separate Triage link. Memory backfill is at its foot.
2. A resident opens `#/work`: the row has Queue, History and Templates, and no Triage.
3. A witness opens `#/work/triage`: Triage is selected, the cards are as before, and there is no "‹ Backlog" button and no second link. The top line still shows the triage count.
4. `#/work/history` shows the filters and the finished tasks newest first, with no backlog rows, queue switch, runs, line status, waiting view or New batch.
5. With 45 finished tasks, History shows 30 and Show more. One press shows all 45, the button goes, and no request is made.
6. A completed task's row shows its closed line. A dropped one with no closed line shows "(dropped)". One whose batch was deleted shows "in Batch 4 (deleted)". No row stands for a batch.
7. With nothing finished, History says so. With finished tasks but none matching, it says none matches.
8. Pressing a finished task's title opens its task page, and Back returns to History with its query.
9. On Queue with `?who=<Lily>&project=ui&label=bug`, pressing History opens `#/work/history` with the same three keys, and lists only finished `ui` tasks that Lily owns and that carry `bug`. Reloading shows the same.
10. On Queue with `?status=blocked`, pressing History keeps the key, shows Status set to blocked, and shows the "no current status" sentence in place of the list. Clearing Status there shows the list. Pressing Queue then opens it without a status.
11. On Queue with `?project=ui`, pressing Templates opens `#/work/templates` with no filters shown and none in the address. Pressing Queue returns to `?project=ui`.
12. The same start, but the page is reloaded on Templates before Queue is pressed: Queue opens unfiltered.
13. On `#/work/triage?all=true`, pressing History opens it without `all`.
14. On History with `?project=ui`, tapping Work's Backlog tab opens Queue unfiltered.
15. On History with `?project=ui`, tapping Chat and then Backlog returns to History with `?project=ui`.
16. From Queue with a filter, pressing History and then the browser's Back returns to Queue with that filter.
17. Templates lists the house's templates, the starters not yet in the house, and A new template. A witness also sees Setting up the house queue; a resident does not.
18. Activity plugins is on Templates. A resident reads it, and only a witness has Enable and Disable.
19. From Templates, opening `doc-to-pr` and pressing "‹ Templates", or Discard changes, lands on `#/work/templates`.
20. With no template in the house, New task is on none of the tabs. With one, it is on all of them, and it stays while the queue is paused and while every run is in use.
21. On History with `?project=ui`, New task opens `#/work/new?from=history%3Fproject%3Dui`, and "‹ Back" lands on `#/work/history?project=ui`. Opened as plain `#/work/new`, "‹ Back" lands on `#/work`.
22. An unknown path such as `#/work/spin-offs` opens Queue.
23. In a succession workspace's queue there is no tab row; the finished list is under the rows and the Templates card is on the page, as today.
24. On Queue with no filter, a witness drags rows and uses the ⋯ menus as before.
25. On Queue with `?project=ui&label=bug&label=ops`, New task then "‹ Back" lands on Queue with all three. On Queue with no filter, New task opens plain `#/work/new`.
26. On `#/work/triage?all=true`, New task then "‹ Back" lands on `#/work/triage?all=true`.
27. On Templates, New task opens `#/work/new?from=templates`, and "‹ Back" lands on `#/work/templates`.
28. The address in example 21 is reloaded, or opened from a bookmark in a new window: "‹ Back" still lands on `#/work/history?project=ui`. Tapping Chat and then Backlog on it returns to New task, `from` included.
29. `#/work/new?from=task%2F9`, `?from=https%3A%2F%2Fexample.com` and `?from=` each open New task, and "‹ Back" lands on `#/work`.
30. On `#/work/doc/lily:design/x.md?review=9.2`, **+ Start a task from this** opens New task at `#/work/new/lily:design/x.md` with the citation filled in and no `from`, and "‹ Back" returns to the document with its review. The same New task address opened in a new window: "‹ Back" lands on `#/work`.
31. A witness opens `#/work/triage`, presses History, chooses Project `ui`, presses Triage, then Queue: Queue opens with `?project=ui`.
32. On Queue with `?project=ui`, Clear filters, then Templates, then History: History opens unfiltered.
33. No page has a "‹ Backlog" button. From `#/work/triage`, Queue in the tab row and the browser's Back are the ways to the Backlog, and tapping Work's Backlog tab opens Queue unfiltered.
34. A task opened from History has "‹ History" in its back bar, with Work beside it. "‹ History" returns there with its query, and Work opens Queue unfiltered.
35. On Queue with `?project=ui`, pressing "3 waiting on input" in the top line gives `#/work?project=ui&status=input`, in place of the history entry, as today.
36. On `#/work/history?project=ui`, pressing "3 waiting on input" opens exactly `#/work?status=input`: Queue selected, Status at waiting on input, Project all, and no "no current status" sentence. The browser's Back returns to `#/work/history?project=ui`.
37. A witness on `#/work/triage?all=true` presses "3 waiting on input": it opens exactly `#/work?status=input`, with no `all`.
38. On `#/work/templates`, pressing "3 waiting on input" opens exactly `#/work?status=input`; `#/work/templates` itself never carries `status`.

**Where each is tested.** In `client/src/next/house/` unless a path is given; the build may add a file for the tab row, provided each example still has a test.

| Tests | Examples | What changes there |
|---|---|---|
| `WorkTabs.test.tsx` | 1, 2, 11 to 16, 22, 31, 32 | The tab row and both memories are new. The bottom bar's own tests stay as they are |
| `BacklogFilters.test.tsx` | 4 to 10, 24 | The "no current status" test moves to History; Queue is asserted to have no finished list |
| `Triage.test.tsx` | 3, 13, 33 | Example 95's test goes, with its "‹ Backlog" presses; example 96's replaces it (sunna/queue#90). The succession test stays |
| `TemplateEditor.test.tsx` | 17, 19 | "‹ Templates" and Discard have no test today |
| `Plugins.test.tsx` | 18 | Where the card is mounted |
| `Work.test.tsx` | 20, 21, 25 to 30 | New task's Back has no test today |
| `WorkBack.test.tsx` | 8, 34 | The new names |
| `client/src/next/state/routes.test.ts` | 21, 22, 25 to 30 | The new routes and `from`, parsed |
| `WaitingOnInput.test.tsx` | 35 to 38 | Its header test is on Queue alone today |
| A succession case in the same files | 23 | As `Triage.test.tsx` already does it |

The stories that show the one-page stack (`Work.stories.tsx`, `Backlog.stories.tsx`, `Triage.stories.tsx`) follow.

## The document screen

One screen for a document (design/document-threads.md §5), reached from
a task's documents and cards (`#/work/doc/<citation>`, the citation
carried whole whatever its characters, a pull request or a page stored as
its address included, client#181), from a review (**Review it**), and from Records: the resident's viewer and the
house's records show the same task line and thread bar (their own tools,
history and edit stay theirs).

- **Head:** the back bar (below), the citation at its pin, and **Part of task #N ·
  title ›** for each task it belongs to (sunna#91). Belonging to none:
  **+ Start a task from this** (New task with it filled in) and **Add to
  task ▾**: search the open tasks, pick one, choose its role (an empty
  slot, which fills it, or a source), **Add to #N**.
- **The document** in the voice's serif.
- **The floating bar** at its foot: the thread's row (how many posts, the
  last one and whose, "also in the house" when her document is shared
  there; it opens the thread) and, when a review of this document is open
  for you, "<name> is yours" with **Review**: what approving lets happen,
  "Reviewing the revision at <sha>" (the context's revision, which an
  approval names as its pin, sunna#110), a note (it posts to the thread,
  seshat#131), **Approve** (off, with why, when no revision can be read,
  and off for a merge's review that names no pull request, with **Attach
  the PR** beside it, sunna#140), **Waive** (no note needed, no pin
  named: a waiver approves nothing, sunna#180), **Ask for changes**,
  **Decline**; Waive always sends `waive_rest`, waiving her later reviews
  on the task too, with no checkbox, and Approve never does; a review
  she has waived reads **Unwaive** in Waive's place (sunna#181, #184). A
  refusal goes back to the review's throwback when the context reads a
  return there as taken; otherwise "A refusal goes back to" offers only
  the earlier activities the context reads a return to as taken, its
  first choice chosen (the nearest that is not a review), and sends it
  as `return_to`; when none would be taken, or nothing comes before it,
  both refusals are off with the server's words, the advice to block
  included (sunna/queue#32). An approved review waiting on its merge says so on the
  line ("<name> is yours · Approved · waiting for … to merge", or
  "Waived by you · waiting for … to merge" when waived, sunna#180), so an
  approval visibly lands; a merge's review into staging the platform
  holds says why under the line (sunna#182).
- *Built on PR #472 (sunna/queue#3, seshat/household#6, seshat/library#3,
  client#41, client#42):* opened
  from a backlog entry, the address names the activity
  (`?review=<task>.<act>`) and the screen is that activity's alone,
  with no fallback to another review of the document; the document is
  read at the activity's revision, a resident's as well as the house's,
  and the revision is said as shown only once that read answered it;
  it opens at the commit the address carries, the one the card read,
  so a document changed between the card and the tap opens at the
  card's words with the head moving past it said ("Head is now <commit>.
  You opened <commit>."), with **See what changed** and **Reread at
  head**, its decisions held until the reread; Unwaive or Waive is
  chosen from the context's controls, so a review waived ahead offers
  Unwaive, and one later work has moved past shows Unwaive held, naming
  what moved; the authorization line and each control's hold
  come from the context, the controls being today's with today's rules;
  a decision shows sending until the server answers, a failed send is
  told apart from a decision that refuses, an uncertain answer is
  reread before anything is said, and Retry is offered only at the same
  revision with its holds unchanged.
- **The thread sheet:** the document's one thread as bubbles, yours on
  the right, hers (or another member's) on the left, the platform's lines
  (a review's decision) apart; a reply box. A resident's document has
  her own thread, *Between you two* (her threads, space mine; the first
  reply starts it); once it is shared to the house its house thread
  too, *In the house*. A house document has its house thread (the first
  reply posts on the document and starts it). A reply written anywhere
  appears without a reload.
- **Its threads' kinds** (task #50's decision transfer; built in the
  client): the sheet lists each of the document's threads with its kind, **House** (a house
  document thread, started outside any task) or **Work · task #n** (a
  work document thread the task generated, such as its promote's thread
  on the shared copy), a document carrying both at once; the kind is set
  where the thread came from, fixed when it opens, and a
  task citing the document later never moves its house thread to Work
  (seshat#129); a Work one opens in Work's Chat. The platform's lines (a review's decision, a draft
  changed) go in the task's thread under Work, no longer in any document
  thread (seshat#131). Reached from Work, the screen is Work's version
  under Work's header and bar; reached from a resident's Records or the
  house's, it is that workspace's version under its own; everything it
  offers now stays (client#33).

Checked in a browser on the local server at 390 and 1280 px (no
horizontal overflow): a doc-to-pr task's named layers, an activity's
edit saved, a new activity added (the task then forked), a template
activity renamed and the template saved, a document added to a task from
Records, the document screen from Records and from a task, a review's
Ask for changes posted into the thread, and replies from another tab
appearing live in her thread and in a house thread.

Not built: a published piece's reader comments (the mocks' Review ·
published); a pin chosen to read at (the document is read at its head);
detaching a slot's document; the deeper "…" back navigation.

## Navigation (2026-11-23, the witness's asks)

- **Work is a subject.** On the house queue (`#/work`) the header names "Work", a resident's tab bar is gone for Work's own four tabs (Backlog, Chat, Questions, Records; client#33), the house colours are on (never the resident's who was open before, client#30), and the subject menu shows Work ticked; choosing a resident or the house from there leaves it, and choosing Work again opens its list. Its top has no Back.
- **Whose work.** The list's first row is Everyone (the default), Mine and each other member by name: the backlog, whole or narrowed to that person (2026-11-29; it replaced Mine, members, Everyone and Backlog as separate lists).
- **Mechanical steps** (sunna#104, #105): a resident's promote-to-house step is never a run; it finishes on its own once it is ready (once its review approves, when its template puts one in front of it; a promotion needs none), the card going from ready to done, and only a promotion the library refuses shows as hers and active, for her next run.
- **Backlog** (sunna#264; the queue mocks' Backlog board). The house's open work in priority order: each entry a numbered batch (its tasks ranked 1.1, 1.2, …) or a task in no batch, with an Open/Closed pill, the first entry with a live task reading "Open · top" and locked. Each row shows its current step, whose it is and where it stands. A witness drags a row by its handle (pointer events, so touch drags too; dropping on a task in a batch joins that batch before it, on a task in no batch stands before it), or uses its ⋯ menu (Top, Up, Down, Bottom; Batch 1…n or No batch); a batch moves with its own Top, Up, Down and Bottom; New batch takes an optional name, its tasks, at the top or the bottom, and whether it opens now. Every change sends the whole arrangement, naming the revision it read. While that save, or a sort's Apply, is pending, until it answers with the backlog it wrote (sunna/backlog#14), the backlog says it is saving and Resume is disabled, and so is every arranging control (a batch's Top, Up, Down and Bottom, the drag handles, the Open/Closed pills, the ⋯ menu's moves, Sort by dependencies and New batch's Make the batch), each pointing to that line, so the next move names the revision the last one left; a change that still arrives while one saves is not sent, and says so. The answer becomes the backlog shown at once, and only the reads that show the order read again (each line's steps, what waits, the questions and the task pages), the overview too when a task's batch changed; the save's own notice reads nothing (apsu#98). A refusal is shown and the backlog is read again. A resident sees the list without handles, menus or pills to press. Each populated batch, hand or rule, has **Sort by dependencies** (above, sunna#244). An empty batch has no sort control. Under sunna#229 to #235 each task's labels appear on its card before the layer line, a retired one marked retired; a questionable task in amber, set apart from a stuck step and a wait, naming its question, who marked it and who answers it; a rule batch's header reading computed, with its rule, who saved it and when, a retired term marked retired, and each member saying which rule it matches, its cards with no drag in or out (a drop into or out of it refused, `membership is computed`), its members' order still arranged by hand; New batch offering a rule with a preview of the tasks it would add and remove, its Make the batch button always shown beside Cancel but off, with its reason (Write a rule first, Preview the rule first), until the current rule and position have been previewed, and off again when either changes, saved against that preview, a stale save refused and the preview shown again (an existing rule batch's own Manage batch says Save rule); an emptied batch staying in the order at its rank reading `no live tasks`, the top's Open · top held by the first entry with a live task; a witness's Delete on a batch with a note, its live tasks loose where it stood or recomputed, a finished task's batch then reading `(deleted)`; Finished listing tasks only, each with its batch, and no batch row. Which tab Finished sits under follows the backlog tabs' change, whichever lands second. Under any Backlog filter a witness sees each of these arranging controls, and each batch's Manage batch, disabled with one reason line rather than left out (*Label and Status filters*, above).
- **With the backlog tabs** (client#140, client#143, client#145; proposed, not built). Finished sits under History. Each of Queue, Triage, History and Templates is an address under Backlog, which stays lit on all four; pressing a tab adds a history entry and changing a filter replaces one, so Back steps through the tabs. Leaving for Chat and coming back to Backlog returns to the tab you were on, by the bar's stack as it is; tapping Backlog while on any of the four opens Queue unfiltered, its root. Queue or History pressed from Triage or Templates brings back the last filters from a memory of their own, not the bar's stack.
- **A subject opens at its root.** Choosing a subject, the one shown included, opens its root (`#/r/<slug>/chat`, `#/house/chat`, `#/work`; client#30), so it never opens the old one's record.
- **Tapping the tab you are on** takes it back to its root and starts it over (on a record, Records is the file view again; in sessions, Chat is the chat; client#30). Work's four tabs do the same (on a task's page, Backlog is the list again).
- **Work's tabs keep their places** (the witness, 2026-12-11: "on all of the workspaces, navigating between tabs retains your state on the previous tabs, but in work we appear to lose state"), by the shell's one rule for every bottom bar (screen:next-shell): a tab tapped opens where it was left, its filters (in the query) and scroll with it. A task's page and an activity's page (and a new activity, a new task, a template) sit under **Backlog**: Backlog stays lit on them, and leaving for Chat, Questions or Records and tapping Backlog returns to the task or activity you were on. Backlog's own filters, whose work and the project, are in the query (`?who=`, `?project=`) as the other tabs' are, so they come back too. A document sits under no tab. This replaces each tab opening its root. Label and Status join them in the query, `?label=` once a label, repeated, and `?status=` (*Label and Status filters*, above).
- **The queue's one switch** (sunna#94): Work says whether the queue is running or paused (and since when); a witness pauses or resumes it for every resident, with an optional note. There is no per-resident arming on the house queue; a resident's old work page says her line runs with it.
- **Runs at once across the house** (sunna#162, #179): beneath the switch, on the house's Work (never a succession workspace's), everyone reads the household's M, the most work runs live at once across all its residents, or that it is not set and each resident's line runs on its own up to the platform's default, with the runs live now. A witness of the household sets M (the field from the larger of the platform's default and the resident count up to the platform's bound, a value outside them said beside it) or clears it, a note required for either; a refusal is shown in the server's words, naming the bound.
- **A template's holders are members** (sunna#93): "Held by" lists each member, the coder of each resident who has one attached, and not known yet; an implement lists only those coders and not known yet (sunna#117), on a template, a task's activity and Assign to alike, its present holder kept in the list. A step still held by an old role says so until one is chosen. The deliver pairing (Assign both) is gone with the deliver step. The holder is each resident's coder, `coder:<id>` (sunna#217), listed when her primary coder of any runtime is attached and named without a runtime; an old `claude-code:<id>` holder reads as her coder.
- **A task's document can be changed** (sunna#95): Change on a document row takes the citation it should be; pending activities move to it, started work keeps what it worked on. A citation that names no file is refused, naming the house's copy when there is one.
- **A resident's line** (sunna#96): her view of the queue says what her line runs, or why it rests (her free time, nothing ready, paused); while it waits on her free time a witness has "Start work now" with a note she reads (sunna#76), here since her Work queue page is retired (sunna#106). Her line shows each live run apart (sunna#169), by its title, activity and since when, paused ones marked so and whether stale, never two as one; it shows how many runs her line may hold at once (N, 1 until a witness sets it, sunna#162), the ceiling in force (the household's M when set, else the platform's default, sunna#179) and the household's limit (M, or that none is set) beside it, and a witness sets N there with a note, the field's maximum the ceiling in force, an N above the ceiling refused in the server's words, naming the limit; the line's view shows an overrun of the work line as recorded (sunna#166). Built (sunna#215): beneath N, her Claude Code's two caps, code and docs, each its count against the cap with the steps counted and the steps waiting for its slot in order (`code: 3 of 4 (120.8, 123.8, 124.8); docs: 1 of 4 (126.5); waiting for code: 125.8`), each cap 4 until set, read as `Her Claude Code at once (code and docs steps): …`; a witness sets both there with one *Set caps*, each a whole number from 1 with no maximum, with an optional note, a refusal shown in the server's words; a resident reads them and sets nothing, and a server from before them shows none (`Work.test.tsx`). The task page says a waiting step's words in place of the handoff line, with who hands it over once a slot frees. Her line's read shows her *work in quiet hours* setting, on or held, in the Schedule screen's words (sunna#173); while a hold applies it names every hold, at rest or on a held run (on each run's line when one runs, beneath the list when several do), quiet hours with their end and her free time (`waiting: quiet hours, until 13:30; and her free time`; sunna#174, #175); "Start work now" lifts her free time alone, never a quiet hold, so it is offered only while her free time alone rests the line. Built in task #181 (sunna#94's amendment): while a step of hers or her coder's is ready and held back, the rest shows the first such step and why, in the server's words (`waiting for a docs slot (4 of 4): 163.5`, `163.5 is ready but its backlog entry is closed`, `163.5 waits on task #66`, `163.5's task has a run going`, the rest counted after it), and `nothing of yours is ready` only when nothing is. A line with a run going says it runs, so the last of those is never shown today.
- **Each card says where its step stands** (2026-11-23; sunna#148): under each in-progress step, its state in words and since when (ready, ready for review, `running since` only from its holder's line, `taken` from its latest take, `active since` when nothing took it, `resting: <reason>` while her line rests, `awaiting merge`, blocked or failed with the reason, waiting on an earlier layer, `waits on task #n` while its task waits, sunna#144; `waiting for a code slot (4 of 4)`, or a docs slot, while a step of her Claude Code's waits past its class's cap, never shown as ready or blocked, sunna#215; `listening for research #12 or a reply to letter #40 until 2026-10-27 12:00 UTC`, naming the events it listens for and its deadline from the card's `listen`, sunna#216); for a resident's step, what her line is doing about it: starting it, after another step, or resting and why (her free time, paused). Under it, its place in the one order in the order's own words (`backlog #2 · batch place 1 · layer 2`, sunna#143). The activity read carries each card's `line`, `explanation`, `order`, `task_waits` and `taken_at`. Finished rows carry the closed line (sunna#147). A step handed to her coder (sunna#218, sunna#219) says `handed off; waiting for her coder's conversation` until one binds, then `handed off; delivered to <conversation or runtime>, not yet read`, `read in turn <ref>` and `read in turn <ref>, not taken`, or `bound conversation ended`; a step her primary coder took and bound from its own conversation with no handoff says `taken in <conversation or runtime>`, with the conversation's title and runtime beside it; a step her primary's limit blocked names the runtime, the block's source turn and its reset or that none was given; and the step page and the task page's layers list each delegated run on the step, with its runtime, reported model, outcome, start and end, source turn, worktree, and its brief and final message folded, several at once when the primary ran them so. Not built as written: the delivered words name the conversation's title, not `<runtime> · <folder>`, since the binding carries no folder. A ready coder step gives its handoff status. A resident work-line run can still be preparing the handoff. Work shows which steps in this queue hold the occupied slots and the latest wake status beside the binding. Backlog edits and Resume carry the saved order’s revision.

## Tool-family additions on work and wakes

In Work (brain#193), a pending activity can name families
or whole-family selections to expand, and its item shows the additions
and who named them. The work wake carries the activity’s additions. While the verb grammar is on (brain/tools#12) nothing is folded, so additions rest, kept and shown, with no effect. Only the resident's own controls change saved defaults and selections.

## Tool-use sums

Open **Household tool-use sums** in the house’s Records tree (brain#214, agathos-daimon#73). A witness of the
household reads the sum of its residents' tool-use counts by day,
family, action, read or write, outcome, turn kind and model, with no
resident field, summing only the residents whose
`witness_reads_tool_use` is on. There is no floor: in a household of
one, the sum is her counts. Filter the snapshot by any displayed field or refresh it to read again.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" on the house's inputs**, the house their workspace (client#47, client#50): the thread composer (Enter stays a newline, the round button sends); the Charter's vote words, ballot Why and charter words, not its proposed catalogue; the merge pass's two notes; Questions' answer, route note, decision, lean, withdraw note and task note; a task page's wait reason, move note, note or reason and waiver note; Work's Done when; the document screen's review note and thread reply, each inserting into its own draft alone; Triage's notes; a gate sheet's drop and add notes; the house document editor. Work's chat uses the thread composer, "+" and all; a task session uses her main chat's composer, "+" and all.
- **In a succession's workspace** the same composer's picker searches the house, shows no filter and says "Not everyone here may be able to open this" (client#50).
- **Chips naming this server** link as their short form does (client#46).
