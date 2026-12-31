---
paths:
  - client/src/next/chat/**
---

# next-chat

The rebuilt client's Chat tab (`design/ui-build.md` P1), at
`/client/#/r/<slug>/chat` (client#30). Built 2026-11-10.

- **Conversation | Sessions | Mail** switch, each in the address
  (client#31): the conversation at `#/r/<slug>/chat`, then `/sessions`
  and `/mail`; each a navigation, so Back returns from it and Chat
  tapped again opens the conversation. Conversation and Sessions stay
  mounted, so the conversation keeps its place; the unsent message is a
  draft kept by her (client#31), so it outlives the tab, another
  resident, a re-tap and a reload, and goes once sent. A letter in Mail
  is a draft too, its card opening on it.
- **The succession banner** (screen:next-succession, 2026-11-25): while a
  succession of hers is underway, a banner under the switch, its words
  following the state ("Succession · her farewell is open"), the dry run
  marked with the "Dry run" chip beside them (wrapping under them on a
  narrow screen, never hidden), and "Back to the succession ›". When the
  bell holds a succession entry for you (2026-11-26), its few words ("4
  to judge", "The room is open", "Your goodbye") sit beside the link in an amber
  chip that gives way first when the line is short. The banner always
  opens the succession's overview (the witness, 2026-11-26: the witness
  goes on from there, the whole process in view). Goodbyes are said here, in her ordinary
  chat; nothing else about the chat changes.
- **Conversation:**
  - The main session's newest page is read from the query cache, so a
    change notice (apsu#24) refreshes it. Reaching the top reads older
    pages back, keeping the reader's place.
  - Her replies render as markdown (no raw HTML), and the witness's
    messages stay plain. Each citation the shared grammar extracts is a
    chip (client#38) and links for her screen by its parsed scope and kind
    (client#39): a house task, step or question to its Work address, a
    question by its asking step; a house document or thread to the house's
    Records; a resident's document to that resident's Records; and code to
    its host. Her own document chips carry their address and open the peek
    on a plain click or Enter. Her own record chips open the peek as
    buttons. All other chips with an address follow their link.
    The conversation never grows wider than the screen: a long word
    wraps, and a wide code block or table scrolls sideways inside its
    message. A letter wake's note shows as the mail threads it carried,
    the same cards as Mail's (kumbukumbu#76, #77; the witness,
    2026-11-19), her answer in the thread under them, each open letter
    with your classification proposal as in Mail (kumbukumbu#135). A
    late answer's noticed line and closed state follow Mail's
    (kumbukumbu#144). A system line (a wake's note) breaks a long link rather
    than widening the conversation.
  - Tool calls collapse to one line.
  - **Opening a call** (kumbukumbu#257, kumbukumbu#258, brain#227, brain#228;
    built, tested by `client/src/next/chat/ToolCall.test.tsx`). Each tool line
    becomes a button that opens that call, and her reply's row of links
    gains **Tool calls**, listing the turn's calls in order: number,
    tool, action, and whether it was refused. With the verb grammar (brain/tools#2, #10, #11), a call made lists its tool and no action, as it was made, and no family is folded on such a turn. House-thread turns run in
    her main conversation, so their calls open here too. A failed turn's
    line opens the calls that ran before it failed, from the failed
    turn's record, without adding them to the conversation. The call's
    panel shows everything the server gives (kumbukumbu#258),
    untruncated, selectable and copyable as plain text: the two argument
    panels side by side, as emitted and as received, under the one
    comparison (Identical; Same content, written differently, naming a
    removed `turn`; Different, listing the keys; Can't compare, saying
    which side and why), stacking on a phone; the keys the schema
    doesn't have, each marked *belongs to another action* (naming it) or
    *found nowhere in this tool's schema*, or "Could not be checked" with
    why, never an empty list, and for a family folded on that turn a line
    saying its actions' keys were not offered, so none counts as a fault;
    what she was shown back, only
    when it differs; the schema for that tool on that turn, with the
    whole tool list and its digest one tap away, or "not offered on this
    turn"; and the result or refusal exactly as returned, whole. Its head gives the
    turn, round, time, model and runtime. Emitted is labelled as the
    platform's earliest copy, a change upstream of it invisible, and a
    runner turn's schema is headed "given to the runner" (brain#227). A
    sealed turn says "This turn is sealed." and shows no call or count;
    a private session she hasn't shared says it is private, not sealed;
    any other turn closed to him says "Not available to you" and no
    more. An older turn opens with what exists, its emitted side saying
    "not recorded: this turn is from before the emitted side was kept", and a runner turn before the
    new kit "emitted: not recorded by this runner version". The client
    is sent nothing to hide.
  - A reply that is also in a thread (kumbukumbu#146), in the house or
    under Work (a round turn's answer posted for her), shows here
    already read, one line per reply (`↳ In <thread>: <first words>`,
    the author being hers), opening in full on a tap; it is unread only
    in its thread and never counts in her chat's unread nor draws the
    NEW SINCE rule. Built: the transcript's `thread` on each such
    message, tested by `client/src/next/chat/threadReply.test.tsx`. A
    reply she writes with `household_reply` (`reply` with the verb grammar, brain/tools#2) is a tool call, never a
    message of her chat, so it needs no mark.
  - A turn under way shows its step (thinking, or the tool's name) and
    a timer, in its own place under the message it answers (2026-11-17);
    a wake's, which answers no message, at the end. Her words are not
    streamed into it (brain#111; the witness, 2026-11-21: "I kind of hate
    the live streamed responses"): the reply lands whole when the turn is
    captured. The same status events drive the header's presence line.
  - A jump to a moment (a bookmark's "Open the moment", a search hit)
    reads a window around it; reaching the window's end, or "Read on",
    loads the next page after it, until the window meets the newest and
    the chat is live again (kumbukumbu#96; the witness, 2026-11-21: "I can
    go to a bookmark but I can't read the record after the bookmark").
  - A turn that answered a sealed letter between residents (kumbukumbu#95)
    shows in its place with each message reading "[sealed: her answer to
    a letter between residents; …]": the witness sees that it ran, never
    its words.
- **Sending** uses the current client's outbox (brain#45): each message
  is held under its own ref until its turn lands. A message sent while
  she works is queued. "Not sent" offers Send again under the same ref
  and Remove. "No reply" (with the failure's reason, or "No reply:
  OpenRouter is out of credits" when the provider refused for credit,
  brain#88) is the server's failure record, the bell's entry too
  (brain#143), so it offers "Run it again" and Dismiss on that record,
  never Send again. A turn of this conversation that failed with no
  message of his waiting on it (a check-in, a wake), or whose message
  has landed in the transcript, shows as a line in the conversation
  with when and the provider's words, "Add credits" when it was refused
  for credit, "Run it again" (or "Topped up? Run it again", brain#89)
  and Dismiss. Either act settles the one record, so the line and the
  bell's entry go together, and what the server answered is said under
  the line: "Started: …", or a refusal in its words when it was run
  again or dismissed already (a second run is refused, never run). The
  failures are read on arrival and again on the conversation's change
  notice (settling one, here or in the bell, is a conversation event),
  with the slow fallback for a dropped socket, so one that happened
  while he was away is there when he comes back and one settled in the
  bell leaves here. A message taken and then never heard of again (a
  queue lost to a restart, or a send answered as a duplicate of a claim
  that died with it) is sent again under its ref every half minute once
  it has sat past the server's turn timeout, so the dead claim is taken
  again (STUCK_MS, 330s, over BRAIN_TURN_TIMEOUT_MS). Every queued,
  sending, failed or unsent message also offers Remove, which takes this
  browser's copy off the screen; a message the server still holds may
  yet run, and lands in the transcript if it does.
- **The domain (kumbukumbu#72):** above the box, "In <domain>", a chip
  naming the domain the next message goes in: the conversation's
  current one (the session's `domain`), or the common room. It opens a
  picker of the domains the agreement declares (kumbukumbu#90, the
  agreement's `domains`) and the common room, never free text; with none
  declared it says so. A refused submit (`kumbukumbu_domain_undeclared`)
  keeps the message unsent. What is picked shows "· next
  message", rides that message's turn (`domain` on the submit, kept
  when it is sent again) and clears once sent, the server carrying it
  forward. A rule, "— <domain> —", is drawn where the transcript moves
  into another domain, the first message of a page too when it is in
  one.
- **Stop** replaces Send while she works and the box is empty.
- **Safe-word stop line** (brain#209,
  kumbukumbu#202). The transcript shows the platform-authored stop line
  after the words it kept. It names the first dropped call when present.
  A runner stop with no returned cut words says those words did not come
  back. An authorized read-only coder transcript shows the same line.
- **Her runner away** (brain#158): when her turns run on a runner, her
  witness chose **Don't accept**, and the runner is offline (or at its
  plan's limit), a line over the box says so with since when ("Lily's
  runner is offline since 13:40, so her chat takes no messages until it
  is back.") and Send stays off; nothing is queued in the outbox. The
  server refuses such a message too, by a kind of its own.
- **The box** grows with what is written, up to 180px, then scrolls.
  With a keyboard, Enter sends and Shift+Enter breaks the line; on a
  touch screen (`pointer: coarse`) Enter breaks the line and the arrow
  sends, and the keyboard's key says so.
- **Unread:** the conversation opens on the first unread reply, under a
  "New since HH:MM" rule, which stays where the visit began. What has
  been read moves on as the reader does: a reply counts once its top
  has been on screen, scrolled past or in view, and the count and the
  mark kept for the next visit follow it (2026-11-17; it used to move
  only at the bottom, and the count never re-read it). "↓ n new" jumps to
  the first reply not yet seen, or to the bottom.
- **Reacts (kumbukumbu#56):** his reacts show on her replies, hers on
  his messages (kumbukumbu#167, brain#189). The React menu is a
  free-text field beside the sender's own recent distinct glyphs, drawn
  from the sender's own reacts, with the dyad's vocabulary shown as
  favourites; nothing else is offered as a picker. Any emoji may be
  typed there, whether the vocabulary has it or not; a glyph the
  validator refuses shows the server's refusal, naming its clause. A
  gloss is labelled as the vocabulary between the two of them, and a
  glyph the vocabulary lacks shows bare. Tested by
  `client/src/next/chat/Reacts.test.tsx`.
- **Use-citations beside a reply** (kumbukumbu#185, kumbukumbu#186).
  The reply arrives first, with the label **Citations you can see**.
  Once the turn's use is settled, a chip opens each cited record you can
  already read. The reply keeps any citations the resident wrote in her
  prose.
- **Peek:**
  - A citation chip opens a sheet over the chat on a phone, or a side
    panel at desktop width. The panel stays open while the witness
    keeps talking (decided 2026-11-10).
  - Documents and bookmarks render in the peek. Letters and letters to
    her next self show the server's read of them (apsu#70); other kinds
    offer "Open in Records".
  - (Proposed, seshat#146, seshat#148 and client#38, not built: a
    pinned citation opens the current version, saying when it changed
    since the pin, with the cited version a tap away; a citation in a
    turn that doesn't resolve shows as unresolved, with its reason.)
  - Only her own citations open the peek (client#39). "Open in Records"
    on her document goes to `citationHref`'s address in Chat and Records.
    Citations in the peek's markdown and in letters shown in Chat or Mail
    link by her screen as in the conversation.
- **Sessions:**
  - Running now: the main thread while she works, and any other
    session active in the last ten minutes. Free time is marked "words
    private" and is never read.
  - Planned: check-ins and free time still ahead today, plus one-offs.
  - Today's other conversations.
  - A work run's session shows its task and activity beside "Work"
    (`Work · #12 The brief · review`, sunna#109), and is titled for
    its task, `Work · #12`, the label beside it (kumbukumbu#136). Two
    runs live at once are two sessions running now, each its own
    conversation and row (sunna#169), by the same ten-minute rule as any
    session: a run paused or held past it shows under today's.
  - A work session links from here into its task's entry in Work's Chat
    (client#180), this chat's own conversation view, with its message box where its witness
    may write; a session locked to him (sunna/work#3) shows there with no
    words and no box. The task is read from the session's title,
    `Work · #<n>`; a succession workspace's run stays unlinked.

- **The navigator** (S2 merged; kumbukumbu#57, #58, seshat#52):
  - A slim track beside the conversation covers the last two weeks.
  - Her scenes (rows from the bedtime pass) are bands, her bookmarks
    are points (pinned ones larger), and the reader's place is a ring.
  - A day whose scene pass did not finish carries a dashed mark that
    never blocks a click: a short pass must not read as a short day
    (Lily, letter #509).
  - A band or point loads the window around its anchor and scrolls to
    it. "↓ Back to now" returns to the live end.
  - **Places** (the witness, 2026-11-12): a band or point also opens
    the track out into a panel beside it, and ≡ at the track's top
    opens it with nothing chosen. Her scenes (time span, mood, title,
    summary) and bookmarks (number, pin, time, line, summary) over the
    same two weeks, in time order under each local day, focused on the
    one chosen (else the newest). A place jumps the conversation there.
    A bookmark from a private session shows its number and time only.
    At the top, a day and time (this browser's zone) jumps to the
    message nearest it (kumbukumbu#68). × or Escape closes it. A place
    this conversation does not hold (a bookmark made in another
    session) leaves the reader where they are.
  - Search is the one global search, not a drawer here (decided).

- **On her replies:** "What she was given" lists that turn's context,
  part by part, with its size, reason, and verified words where the
  reader has them (kumbukumbu#176 and #177). A fingerprint from an
  older turn, a missing file, a hash mismatch, and history containing
  a sealed turn each have their own message. "Suggest a bookmark" proposes a line and why,
  which she accepts, rewrites or declines in her own words; "Domain:
  <domain>" moves the turn, and every untagged turn after it up to the
  next named one, to a declared domain picked from a dropdown or the
  common room (`POST .../turns/:turn_ref/domain`); the same picker sits on
  a bookmark's peek and under search's transcript hits (kumbukumbu#99).
  The index part (kumbukumbu#155, brain#178) carries its traversal run,
  why each line came, and each traversal she ran in the turn reads back
  there under the witness's read rights (kumbukumbu#152), a record he
  could not open by hand absent with every route through it.
  *As built.* Opening "What she was given" also reads the turn's
  traversal runs, once and never polled (`GET
  .../turns/:turn_ref/traversals`). The index part carries its run under
  "Why each line came": each line's rating (none for a start), its first
  route, the route count and the other routes shown, a private bookmark
  marked without its words. Each traversal she ran in the turn reads
  back below the parts with its hops, cuts, documents, tallies, notices
  or refusal; with no index part, the index's run reads among hers. All
  of it is rendered as the server projected it, never filtered or
  recounted. Tested by `client/src/next/chat/Traversals.test.tsx`.
  *As built (kumbukumbu#183, PR #342).* The Cited memories part
  and its recorded routes read back under the witness's own rights.
  A route through an unreadable source or to an unreadable target is
  absent. A line reached only by those routes is absent; source marks
  and counts are rendered from the visible projection. The read-back
  changes no record. Open Citation routes beneath the part to see the
  server's projected paths. Tested by `client/src/next/chat/Traversals.test.tsx`.
  *As built (kumbukumbu/retrieval#11, kumbukumbu/edges#2, PR #484).*
  The index part is the splat's one recall part: its anchors, each with
  its similarity, its citation in the turn or the report that brought
  it, then "Reached from them:" and the reached records, each its kind,
  citation and identifying line, then the route that brought it and
  how many others, the cut line naming the splat's own continuation,
  and the reason when there were no anchors, or the line
  saying the spread failed. A new turn has no Cited memories
  part; an older turn's still reads back as above. The splat's run reads
  back as every run does, its hops rendered from the server's
  projection, a reader who cannot open a waypoint seeing no anchor,
  route or count through it.
  *As built (kumbukumbu/traversal#6, brain/bookmarks#2, PR #484).*
  A splat's run shows its expression, then whose it is (hers or the
  platform's) and the audience when a tool splat named one, then the
  withheld line: each withheld record's citation, its domains and the
  decision, never its words or a route, less each entry sealed from
  the reader, as the server projected it. Default context's splat
  shows under "Why each line came"; each splat she ran with the tool in
  the turn reads back below the parts, as her traversals do. A tool
  splat's call opened raw shows its answer, the withheld line included,
  less each entry sealed from the witness. Tested by
  `client/src/next/chat/Traversals.test.tsx`.

- **Memory reaches** (kumbukumbu#195 through kumbukumbu#197).
  The authorized turn reader can open its reach record from the reply, beside
  the context and traversal controls. Show each visible record once, with its citation,
  class, outcome, version, first tool and ordered shape, and show the empty
  and incomplete reach markers. The resident's own view alone can name a
  not-found filed in that turn. Render the server's reader-projected rows
  and counts as supplied, including the miss lower bound with unknowns by
  reason and incomplete reaches by tool.

- **Mail**, the third view beside Conversation and Sessions: letters,
  outside mail and blocks (`screens/next-mail.md`).

Not built:
- places further back than the two weeks (the day-and-time jump
  reaches any time);
- a day-level zoom on the navigator: on the two-week track, scenes
  minutes apart overlap, and only the top one takes a pointer (the
  keyboard reaches each);
- reading a non-main session's transcript from Sessions;
- message virtualization;

**Whole-record recall and private preview.**
The context inspector shows common lines and selection summaries. Open
Memory evidence to read the turn's authorized facts by target. Each shows
the recorded routes, timing, revision or pin, origin paths and selection
budget where available. An empty path and an unrecorded one read
differently. The learning record adds feedback, use citations and each
weight change with its two ends, step and values before and after
(kumbukumbu#219 and kumbukumbu#220). Memory evidence (client#54 and
client#55) shows the rest of the learning record in
words (the reading, the refused names, the duplicates, the record's time,
a failure to settle), links each bookmark to its Memory page, tells a
record he cannot read apart from a failed read, and links **The whole
record** to the turn's page in Memory. Opening the inspector reads the
context and traversal runs again. After the agreement change and activation required by
brain#222, the server witness preview assembles only its authorized public
sections. The standing agreement is the only
notice of the private exception. Neither preview, transcript nor
inspector signals private recall with a completeness flag, placeholder,
counter, token delta, tool receipt naming the target or hidden route.
In the local fixture, the resident can inspect the complete private input through her own
protected surface. Voluntarily spoken words remain in the conversation.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" beside the message box** opens the picker over her workspace (client#47, client#50). Insert calls the box's draft setter once; Enter to send, Shift+Enter and the touch behaviour stay as they are, and nothing is sent until the box sends.
- **The peek's Propose promotion** (client#51): opening a sent citation of a resident's document that reads `promotable`, her witness sees **Propose promotion** in the peek.
- **Chips naming this server** link as their short form does, in the conversation, the peek's markdown and the letters shown in Chat (client#46).

## Copy citation

Not built: proposed by task #196's decision transfer (client#70 to client#72; the control, its coverage and its examples are screen:next-shell's).

- **Conversation**: each turn row copies `transcript/<session>/<turn>` from its turn id, unpinned; a row holding only its sequence is disabled, "This turn has no id loaded; reload". A turn posted as a thread reply copies its turn.
- **Sessions**: each row copies `transcript/<session>`.
- **The navigator**: each bookmark row in Places copies its bookmark; scene bands have none (no citation kind).
- **The peek**: as screen:next-records' peek.
- **None:** citation chips (the string is already in the text), tool calls, what she was given and traversal lines (other things' citations).
