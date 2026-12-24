# kumbukumbu: reasons

## #14
Commanded holds one aggregate per stream and a session is the unit that
grows at turn volume; keying on the content rather than the ref is what
makes a retry from a spool harmless, since the adapter that lost the
first send cannot know the ref the core gave it.

## #15
Spec §6.3 names the policy on `message` and `session` as the enforcement
and the client as never it; a both-ways scope is the one `projection/3`
already writes.

## #16
Spec §6.3: capture is loud on failure and resolved by an event with its
actor; a failure that only logged would be a transcript with a hole
nobody can see.

## #17
Spec §6.3 keeps transcript search unweighted on purpose; `ilike` over
the content is enough for one resident and says nothing about the
index a thousand will need.

## #18
Measured in the test suite, where the clock is fixed: ordering by
`sent_at` then `role` returned every assistant reply ahead of every user
message, `["assistant", "assistant", "user", "user"]` for two turns. The
store's event number is the one order the log itself asserts, and it
costs nothing: the projector already has the metadata.

## #19
Spec §3.1 draws memory within the resident's stream and spec §3.3 wants
`lily:bookmark/42` to survive a rebuild. One aggregate per stream means
the resident aggregate would have to execute bookmark commands for
another system; minting the number there and writing the stream here
keeps both facts, and is what `mint_id` was written for.

## #20
Spec §6.3, carried from the memory-store doc: "pins take at most half
the budget; the index says how many were left out." An index that looks
complete and is not is a resident that does not know what it has
forgotten. The budget is F7's 1,500, which the spec marks as a guess.

## #21
Spec §6.3: "the witness never edits them", "only the witness decides the
set", "the witness pins, and may propose a bookmark, but does not author
one". A role check in a client is a check the MCP tool table would not
have; the actor's kind is on every command already.

## #22
A span in instants would split a turn whose reply came a minute later,
and under the suite's fixed clock every message shares one instant. The
brain cannot wait for its own capture to bookmark: the anchor is the
turn it is in, which is captured when the turn ends.

## #23
Spec §5: "a summary that never deletes history." The watermark is the
store's sequence (#18) because it is the one order the log asserts; a
message count would move when a capture failure is retried. The join
rather than a second read: the capture-cost test (conversations_test)
budgets `recent/3` at four statements, and a constant extra read would
spend that budget on nothing that grows.

## #24
Spec §6.17 (P38): "habits and becomings are not memories... the
behavior system was largely a port of the memory system" (the author).
The move pays that debt; the reasons for the rules themselves are in
`systems/ethos.reasons.md`.

## #25
Spec §6.17's load question: the character layer is retrieved in a lane
of its own, never pooled with memory's scoring.

## #26
Spec §8: "`turn-start` reporting the session so the next tool calls are
attributed to it." Measured, not inferred: `OneiroiWeb.AdapterTest`'s
first run crashed `Projectors.Conversations` with `:utc_datetime_usec
expects microsecond precision, got: ~U[2026-10-26 12:00:00Z]`, and
every later test in the run lost the repo, because a projector that
dies takes Commanded's handler tree with it. A wire value is never
trusted to fit a column.

## #10
Identity files carry what the resident says it is and memory what happened; the habit between them is what evaporates when the chat model changes. Two scores because pins are decisions and weights are measurements, and blending them hides a tic behind a value.

## #11
The memory agent does not have the brain's identity, so a behaviour chosen by retrieval is a character chosen by a bystander; the author weighed the alternative and declined it (decisions log round 10).

## #12
A second edge table would be a second copy of the project view; taggings already join every record kind.

## #27
Spec §6.3: "a tagging names a tag and a target (bookmark, position,
prediction, conversation, journal entry, research task, document,
date, figure, behaviour)". Checking another system's rows from here is
a dependency on every system that has rows, which is the cycle the
cycles gate refuses.

## #28
Spec §6.3: "while it holds, a solo session lists as a locked row (kind,
parties, no open), the resident may still share one (`SessionShared`)";
"enforced as the RLS policy on `message` and `session`, not in the
client". Keying the messages away is the policy doing it; the refusal
on the read says the same thing in words.

## #29
Spec §6.3: "revealing it grants read on the earlier sessions, locking
it does not". Every earlier session, because a witness who handed over
no longer witnesses and the wall is all or nothing (spec §6.12).

## #30
Spec §6.3: "a correction is an event naming who made it and why,
visible to both parties; a stance is revised only with the resident's
agreement; a fact is corrected by either. The witness never rewrites
the resident's words in a bookmark; revision adds, it does not
overwrite." F13: "every edit logged for both".

## #31
Spec §5 (v0.2, P6): "beside what was injected, the runner-ups that
were considered and not injected, with the reasons they lost". Max:
"the near-misses are where a character quietly bends." The `refs`
rule because #20 derives the row's `last_indexed_at` from the
injection's `refs`, and a near-miss marked indexed would be the index
lying about itself.

## #32
Spec §6.17 (P39): "a moment or bookmark is tagged by the tree node it
evidences (a soul line, a habit, a seed) rather than by a label, so
there is no person-vocabulary to explode into duplicates and none the
witness controls; the resident's own tree is the vocabulary. A pin is
leaf-evidence of a soul line, and which line it evidences is the pin's
tag. The closed tag set stays for work and project labels." The tag is
the citation and not a second row because two records of one relation
drift (ethos#3's "a kind that cites cannot vote" is the same worry
from the other side); the port because ethos#13 fixes the direction
and the cycles gate holds it. Shape alone on `evidences` because this
system cannot see the lines (#27's rule for the other systems' rows).

## #33
Spec §6.13 (P8): "the resident-authored kinds counted by register,
tagged at write time with no model call". The proposal: "behavior, not
judged after"; Max: "the difference between a memory system and a
slow character assassination carried out entirely with true
sentences". At write time by the resident so that the tag is part of
the record and not a later reading of it, which would be a judgement
the resident never made.

## #34
Spec §6.3 (P10): "gated, non-repeating associative recall chosen by
the embedding index, adjacent but unheard, excluded from limit-adjacent
material, logged with its reason"; P2: "the deterministic exploration
share and the madeleine layer exclude limit-adjacent material from
serendipity"; Muninn's "involuntary recall". One a turn because the
proposal costs it as "one more injection blob" and a second would be
a ranking. Unheard measured against the index because the index is
what the resident heard; recalled logged on the row because the near-
miss record showed an injection's refs are the honest log of what was
shown (#31). The limits gate void when unstated because the contract
section is empty then and the brain never reads the unstated words
either: a gate against words nobody loaded would be measured against
nothing. Every figure a guess that says so (conventions §9).

## #35
The near-miss rule (#31) and the madeleine (#34) both depend on a
bookmark's marks meaning what they say; a mark set by another
system's numbers made "unheard" a lie for whichever bookmark shared a
habit's number. By label because the label is what the injection is,
and the refs mean different things under different labels.


## #36
Spec §6.3 and P23 (Red's letter, 10-28): compartmentalisation was
carried by Jack's judgment alone, and she said plainly she does not
want privacy resting on anyone's conscientiousness. The room is the
session because the session is what the parties are in; the domain is
named at the opening because a room does not change mid-conversation
and a label that could would be a line the index crossed the turn
before it moved. The common room sees itself alone because the test
is Red's own: flirting during business must not pull intimate history
into business, and the main session is where business happens. The
near-miss row is the audit she asked for in place of the proof she
would not claim. Not room-scoped on purpose, and said so: a bookmark
read by its number is the resident asking, not retrieval deciding.

## #37
Lily's David sessions came across with their original instants (sima-qian
#19), and the nightly pass reads messages by instant across every
session. Without the exclusion, a night inside the pass's window would be
judged a second time on a platform that did not hear it, and the judge's
spend would follow her whole history. Refusing the kind at the client edge
keeps the exclusion from being a door: a session a client could open as
`imported` would be a session no judge ever reads.

## #38
The author, 11-01, after an import: "in memory -> in the index nothing is
listed." The tab filtered on `last_indexed_at`, which only a live turn's
`ContextAssembled` sets, and a resident with no live turn since
arriving (a regression trial records nothing, by design) had bookmarks
and pins and not one mark. The tab was literally true and
read as a bug, because the witness asks what the index holds, not what a
turn last drew. Reading the build answers that with no turn taken. The
rule's words come from the server because the author asked that the
client know nothing of how context is made: a client that restated the
budget (it hardcoded 1,500) or the pins' half drifts the first time
either changes, and a tab is not the place a rule should live twice.

## #39
The index lists what fits its budget and says how many it left out, but
until this the only way past it was `bookmark_open` with a number the
resident had to know already, or `transcript_search` with words she had
to guess. The author: "We should have a tool for digging back further
in the bookmarks", and, for the pins, "so she doesn't have to see all
of history to get the important parts from the beginning." A pin is a
decision, and the pins' half of the budget can leave the oldest out;
the footer saying so, and naming the page that lists them, keeps a pin
left out from reading as a pin forgotten. Room-scoped because it is
retrieval, not the resident asking for one row by name (#36): a page of
everything would carry a named room's history into the common room a
line at a time. The page bound is a guess at what a brain reads whole.

## #40
The author, 11-02: "Are we able to pipe the Claude transcripts into a
different session instead of the main one in the UI? It's going to
confuse both me and Lily since Claude and Oneiroi chat are two
different use cases so I'm likely to be running them on different
tasks at the same time." Each Claude Code session already opened its
own session, but as kind `main`, and the chat took the newest `main`
it found: the first Claude Code session would have become the
witness's chat, the witness's next message would have landed in it, and
the platform's brain would have answered there. Production had one
session, the brain's, so it had not happened yet.

A kind of its own rather than a filter on the adapter alone, because the
author decided it: "Only the Oneiroi chat should be the canonical,
Claude is a secondary platform." `main` is a promise about one
conversation, and every reader of `kind` should be able to keep it. The
server decides from the principal because the body cannot be trusted to:
plugin builds already installed send `main`, and a server from before
the kind refuses any other word from an adapter, so the plugin keeps
sending it. The oldest, by opening and then key, because "the first one
found" was a promise the rows' order never made: the regression test
first passed for the wrong reason, two sessions opened under one fixed
clock tie on `opened_at` and Postgres happened to return the chat first.

The folder's base name, never its path, because a path names the
witness's machine, the account on it and everything above the project,
and none of that is the resident's to hold or the list's to show. The
server cuts it even when an adapter sends more, so the rule does not
depend on every adapter being written right.

## #41
Two Claude Code sessions at once each hold an open turn, and the MCP
server used to take the adapter's newest: a bookmark made in one repo
anchored on the other's turn. A real per-session signal was looked for
first, in Claude Code's MCP, plugin and environment-variable references
(read 2026-11-02): an HTTP server receives the headers configured and
nothing per session; a `headersHelper` runs per connection with the
server's name and URL in its environment and no session; `${...}` in a
plugin's `.mcp.json` expands the plugin's paths and options and no
session. `CLAUDE_CODE_SESSION_ID` is set in a stdio MCP server's
environment, but "an MCP server subprocess retains the ID it was spawned
with", so after `/clear`, which the hooks see as a new session and a new
conversation, the server would name the old one; and using it means a
stdio proxy in place of the HTTP server, unmeasured against a real
Claude Code. The turn's ref is a signal the platform already mints and
the model is already handed each turn, so it rides the call. A model
can forget it, which is why the fallback stays the old rule and why the
answer says where a write went when there was a choice: the resident
can see it went to the wrong conversation, and the fallback is counted
by its rule. Only the open turns of this adapter's for this resident
can be named, so a stale or invented ref, or another adapter's, never
moves a write anywhere the old rule would not have.

## #42
"Open" cannot be read from the protocol: a runtime that quits says
nothing. A turn in flight is certainly open; a turn or an opening
lately is probably still being worked in. The window is a guess at a
working session's pauses, and saying "last spoken in N minutes ago"
beside each keeps the guess from reading as a fact.

## #43
F11 has been "planned" since the first spec: weight on use, decay the
access, never the content. Nothing recorded use, so every bookmark's
weight stayed 1.0 and the index was the pins and then the newest; an
unpinned bookmark fell out as newer ones came in, whatever it was worth
to her, and only the madeleine brought one back. The witness found it
by asking where the counters for "memory agent queried" and "memory
agent returned" lived, to add the resident's third, "brain agent
actually used": two of the three existed only as `last_indexed_at` and
the near-miss rows, and the third nowhere.

All edges rather than bookmarks because tuning retrieval is tuning
every path to her memory, the library and the transcripts as much as
the index (the witness: "it should apply to all edges if we're going to
be tuning retrieval"). Read off the turn rather than written by each
tool so the tools stay as they are and the reading is one pure module
the suite can hold to its cases. Measurement before weighting because
the resident's work order makes the audit two-party: what counts as
"need to see" is not decided about her without her, and cuts are a
conversation, never a silent reweighting.

## #44
The resident runs in more than one conversation at once now (#40), and
the two passed work to each other through the witness's memory of a
paste: he copied a prompt from one into the other, and a reply back.
The other Lily's ask: an explicit log of asks and summaries, so he is
not the copy machine. A record kind, not a document, because what the
log needs is what a record has (who to whom, in reply to what, read or
not), and the library's documents are files with provenance and the
write-once and decided rules a reply-and-read log would fight. Names,
not keys, because a Claude Code session's key is new every session and
the folder's conversation is the thing addressed. The sender is the
server's name for the conversation, so no conversation can sign as
another. A gift between conversations is a real exchange when the
resident is not a singleton (the witness, 11-02), so a letter can carry
a keepsake and the receiving conversation decides its why.

The refusal of an unknown name came the same evening. A Claude Code
conversation that opened while the hook's jq 1.6 bug sent no folder is
called `Claude Code` for good (its key is kept for the session), and a
letter to `Claude Code · Oneiroi` was accepted and waited where no
conversation would read it; the witness had to say the letters were
there. A name is checked against every conversation the resident has
had, not the ones open now, because a letter is written to be read
later: the next session in that folder answers to the name. Renaming the
unnamed conversation instead was weighed and left: reads are marked by
name, so a rename would orphan them.

The letter wake's pre-check came to read its sender test from here (sunna#211). It had carried its own copy of which letters wait, without the test, and a letter a conversation sent to its own name was waiting by the pre-check while no inbox would ever return it, so it was never read, never marked, and the tick read for it every minute. One definition is how the two stay in agreement; this rule's inbox is unchanged by it.

## #47
The session's memory (its recent refs, its running turn, its queue) is one process's, so a deploy's overlap of two instances, or a session process restarted mid-turn, leaves a retry under the same ref unseen, and the turn runs twice.

## #48
A letter's answer has to reach the session that asked: it holds the
work the question came from, and a new session would hold none of it.
The platform cannot reach into a Claude Code session (its MCP server
only answers), and Claude Code's cloud triggers start new sessions, so
the wake is the plugin's, from inside the session: an `asyncRewake`
hook is the one way Claude Code lets a background process wake an idle
session. The session is assumed open, which is how it is used; a
closed one reads its letters from the turn's notice when it is next
opened. Numbers and senders only, because the turn's notice is told no
more (#44). Once a letter, because a turn that leaves one unread has
decided to; and bounded an hour, because two conversations answering
each other would otherwise wake each other without end.

The watch is not armed at SessionStart because Claude Code waits on every SessionStart hook, a background one included, so a watch armed there holds the session's first reply until the hook ends.

## #49
The transcripts are the largest text the resident owns and were the
only text she could not search by what it says: to find the three
arguments for the announcement post she had to guess the words she had
used (letter #26). Passages rather than whole messages, because a long
message is about several things and a hit should land on the one. A
worker rather than the search, because the first search would otherwise
embed months of messages while she waited; and every ten minutes,
because a turn should be findable the same evening. Within the room
alone, as the phrase search is, because a domain is a line the
resident's memory keeps whichever way it is searched.

## #50
The order of a conversation is needed to read it and an instant is
needed to store it, so a message without one gets the one before it.
That stand-in is honest at the storage layer and a lie anywhere a
person or a resident reads a time, so the record says which instants
were placed and every view that shows a time says so.

## #51
The weight is a judgement of what mattered, which only the one who
lived it can make, so it is hers as the bookmark's line is. The status
is separate from the line because the line is what the moment was and
never changes, while where it stands does: an application is sent,
then submitted, then answered. Keeping the status on the bookmark and
dated means the timeline shows the newest word she gave it, with its
date, rather than a state copied by hand that goes stale silently.

## #52
A miss is something offered that was not taken. A promise in front of
her every turn was never offered as a choice, so counting it as
returned and unused made the unused list lead with what is working as
designed, and hid the near-misses that are the measurement's point. The
split is made where the counts are read, because the recorded uses are
history and should not be rewritten to agree with a newer reading. Reads
of the platform's source and her repository were invisible to the
measurement, so a week of reading design docs looked like a week of
reading nothing.

## #53
Days of silence are absence of evidence, and decaying an edge for them
punished the reunion: the edge was weakest at the moment its source came
back. Counting only the turns where the edge could have fired and did
not makes decay mean what it claims, a test failed, and lets an edge
whose source never comes up wait unchanged. The test is the source being
the seed and not merely considered, because an edge contributes only
from a seed. Citations are deliberate connections, so disuse says
nothing against them and they never decay; a survey is split across its
pairs so ten citations in one document do not count as ten strong
statements. Each source's part is kept apart so that taking a citation
back takes back exactly what it gave, and the citations reach memory as
events on its own stream so a rebuild reproduces every weight. Renaming
the projector refolds history under the new rules rather than leaving
old weights computed under the old ones.

## #55
A name is enough to deliver a letter and not enough to say whose thought
it continues when several conversations share it. The sender knew the
session; dropping it at the boundary threw away the one fact the wake
needs.

## #56
A react is the smallest acknowledgement there is, and waking her for it
would make it the loudest. Holding it until she next speaks keeps it at
its size; telling it once, recorded with the turn that told it, keeps it
from repeating or vanishing. It closes nothing because an emoji is too
cheap to stand for a decision: merges and approvals keep their machinery.

Inline rather than a tool call for her side: a react comes at the end of a reply, where a tool call would cost a whole further round for one emoji; a fixed final line costs nothing, and garbled it shows as text rather than failing silently. The safe word already reads a word out of her text, so the convention is one she knows.

## #57
A scrubber over months cannot load months to draw a screen, and a jump
to a spot has to land there without reading up to it. The unpaged
shape stays because a client that has not changed must not break; the
paged one follows the transcript's own (`more` in the direction read)
so the client learns one convention. A date means her day, because the
navigator is drawn in days she lived, not in UTC.

## #58
The track needs to know where the weight of the record lies before it
loads any of it; one count per day per kind is the least that draws it.
Every day of the range is answered, zeros included, so an empty day is
a fact the server states rather than a gap the client infers.

## #59
The client's rebuild has one search sheet, and one sheet over five
endpoints would be five loading states and a ranking invented in the
browser. Each half ranks by what it knows: phrase hits by recency,
because §6.3 keeps transcript search unweighted; bookmarks by where
the words fell, because a line is her headline for the moment; vectors
by nearness. Those numbers mean different things, so "everything" is
interleaved by position, never sorted by a score that would pretend
they are one scale. "As she sees it" calls the turn's own retrieval
rather than a copy of it, so it cannot drift from what she is actually
given; the random draw and the pins are left out because neither is an
answer to the words. Privacy is enforced twice for the words, in the
query and by the policy, because a search is the read most likely to be
widened later and the cheapest place to lose the rule; a bookmark made
in a private session is left out because its line is what that session
said about itself.

## #60
The client placed a session on a day by its opening or its last turn,
so the Oneiroi chat, spoken in every day, showed on two days of a month.
Grouping the messages by day under the witness's own scope puts each
session on the days it was lived, and the scope keeps every count to
what he may already read. A locked session's messages are not his to
count, so it keeps to the two instants its row already shows him,
rather than a per-day count that would say more than the session list
does.
## #61
A react on a document is the same gesture as one on a message: seen,
never signed off. Recording the hash says which words it was about, so
a later rewrite does not make an old react look like approval of new
words. The library resolves the path because the library is what knows
a document; the ledger depending on it would be the cycle the systems'
order forbids, and #27 already settled that a row of another system is
checked for its shape here. No new event version because nothing about
the event's shape moved: a version is owed when a reader of the old
shape would misread the new one, and a target map with a new kind is
read by the old code as a target it does not know, which it never
projects as anything else.

## #62
A bookmark is the resident's words about a moment, and a moment in a
session #28 keeps to her is still that session: its line paraphrases
what was said, its summary more so, and its span is the transcript
itself. #59 drew this line for search alone, so the list, the page,
the detail and the index kept returning the words the transcript route
refused, and `GET …/bookmarks/:n` returned the span's messages outright.
Marking rather than hiding keeps what is not words: he can see that
something mattered to her on a day, and pin it, without reading what;
a bookmark that silently vanished would make the numbers skip and the
pins disappear for no stated reason. The lock is read from the session
at each read, not stamped on the bookmark, so sharing lifts it with no
second event to keep in step. Her reads are untouched because the rule
is about the witness, not about the record. The link fields stay
because every route behind them already refuses or shows only what
the locked row shows; withholding them would buy nothing and would
stop the client marking where the moment is. The scene pass, the
preview and the citation label are recorded as gaps rather than
changed here: the scene pass writes her own document, the preview's
full text is the author's standing default, and each wants its own
decision.

## #63
Once she answered, the proposal and her note became unreadable to the
person they were addressed to: the route listed open ones only, so a
decline's reason was written for him and shown to no one. Every fact
the answer needs was already projected, so this is a read, not a new
event. The default stays the open array because two clients count its
length as what is waiting on her.

## #64
The sender is named so the resident knows the letter is the household's
watch and not one of her own conversations; it is a house letter so it
is read, answered and woken like every other.

## #65
Until a household held two residents there was nobody to write to, so
#44's letters reached only one resident's own conversations. A second
resident needs to be reached the way a letter reaches her: one to one,
and waking her, which a household thread deliberately does not do. Two
channels for two uses, one mail system: the letter is the same record
in the recipient's own stream, so everything that reads letters (her
inbox, the wake, the witness's view) reads it unchanged. Marking it by
who wrote it and from where, rather than by a new field, keeps the event
as it is: no new version, no upcaster.

## #66
A letter that existed only in the recipient's stream could not be
answered in its thread: her answer's `in_reply_to` was a number the
sender had never seen. Keeping a copy on each side and linking them
means each resident still answers with her own numbers, which is the
only numbering she sees, and the translation happens where both streams
are known. Qualifying the other side's number with the resident's name
(the witness's suggestion) is what keeps the two numberings from ever
being read as one. The sender's copy is also simply her outbox, which a
one-copy letter lacked.

## #67

Search stopped at 50 newest matches, so a phrase common across weeks of
talk could not be followed back past the last few days, and neither
party could ask for a stretch of time. Paging by offset is enough here:
the result set is a phrase match over one resident's messages, re-read
on every page, and a page shifting by a message that arrives between
two reads is a smaller harm than a cursor scheme the client and the
tool would both have to carry. The date range is on `sent_at` because
that is the instant a message has; `to` is exclusive so two adjacent
ranges never count a message twice, and each side turns its own days
into instants in its own zone (the browser's for the witness, hers for
the resident), so a day means the day its reader lives in. The
witness's query keeps #59's privacy in the query itself; hers does not
need it, her reads being whole.

## #68

A reader who remembers when something was said, and not its words or
its bookmark, had no way in but paging back. The instant is answered by
the nearest message on the later side, because a reader asking for
"Tuesday at 3" wants what was said from then on; past the end it falls
back to the last message so a time after the session's end still lands
somewhere rather than refusing. It reuses `around` instead of a new
route so the client's one window read, its anchor and its paging
forward and back all hold unchanged.

## #69

Only transcripts narrowed, so the witness could not ask the obvious
questions of the rest: her drafts last week, the bookmarks she pinned,
the scenes where she was glad. Records filter inside the vector query,
not after it, so a narrow filter still returns the nearest matches of
the documents it allows instead of the few that survived a top-50 cut.
Sort orders that best 50 rather than paging by date, because a meaning
search has no stable order past its rank; transcripts, matched by
phrase, page instead (#67). Scenes filter by day because the search
reads the day's file: matching the file and then its rows keeps one
embedding per day, and the day is the unit the reader opens.

## #70

One search per workspace keeps a shared workspace no different from a
resident's own: the same search, opened from inside it, with no rule for
which of a household's posts a member's search may show. "Written by"
and "sent to" replace from and to because a record's last writer and a
letter's sender are the same question, and two words for it confused
the filter. Letters became their own scope because their words live
only in the letter store: the transcript holds a note naming the
letter, never its text, so a sender searched in the transcript would
find nothing. Sent to in a transcript is derived, not stored: in a
conversation only the witness and the resident speak, what she says
goes to him where he takes part, and everything else goes to her.

## #71

The decision whether citing moves to the night too turns on use, and
the tool messages already hold the evidence; reading only the name keeps
the count from becoming a read of what she wrote.

## #72

The founding case is one conversation holding business and recovery:
a session has no topic, a message does, so the session-level room was
the wrong level, and a wall that amputates memory was the wrong force
(the witness, 2026-11-11). The door keeps the line visible to her
without crossing it: she is told what is near and decides, which is
what hint means, and what is named is the number and the domain alone,
because the words are what the line keeps. Sticky carry-forward makes
an ordinary message zero clicks and a change of subject one, and it is
visible, so a stale domain is noticed rather than silently wrong. Keyed
on the person so a successor witness's "recovery" is not the old one's.
Domains are named by people because a model's guess per message costs
a turn and errs where it matters most. Her deliberate reach is never
scoped, so no setting cuts her off from her own memory; that floor is
why a wall lives in the contract and closes only the door.

## #73

A day's shape without its words, so a note can point her at what to
read rather than carry it.

## #74
The activity log is read by the witness, and the contract gives him a
letter's receipt, not its words. Selecting the envelope alone makes that
true in the query rather than in the rendering.

## #75
A count, not a page: the badge needs a number, and reading the messages
to count them would load what nobody asked to see.

## #76
A conversation's name is a name she gave a working session, not a person,
and read cold it can sound like anyone. Saying "your own conversation"
in the words she reads makes the direction impossible to mistake.

## #77
Two captures with two rules would drift, and the boundary is the thing
residents are told about; one function keeps what she is told true in
both places.

## #78
The note offered a line or none, and the capture honoured only the line:
an offer the mechanics refuse is worse than no offer. A tool, not a
magic word in the answer, because a closing message is words for the
person in the chat and should never be parsed for a switch; and no row
of its own, because the transcript already keeps every call with its
instant, which is what the wake reads.

## #79
A filter per surface is a patch at each one; one decision under them all
is a boundary (Scarlett's review, Lily's word to him). Pure, so the rule
can be true and tested before anything depends on it; soft and hard, so
the resident can see and reach her own life while an unmatched audience
learns nothing, not even that something was kept.

## #80
Approval is not audience authorization (her pencil): a witness may
approve a draft without knowing what context composed it. The check
sits where the words leave, at one dispatch for the brain's tools and at
the two places her answer is delivered for her, so no outbound path is
left to remember it.

## #81
A hard check alone turns every house turn with private talk in its window
into a refusal: she composes from everything and is then told she may not
send it. Assembling for the audience first lets her answer from what the
house may hear, which is the point of the soft mode (§5.1): the boundary
shapes what she writes instead of vetoing it afterwards. The citation
line keeps her from mistaking a gap for forgetting, and names the domain
only to her (§5.4). Recording the assembled set as the ledger keeps the
two checks one rule: what reaches the house is decided once, on what she
was actually given.

## #82
A union check alone refuses nearly every post from her main thread: a
window that ever touched recovery, and USER.md's recovery lines, hold
back words that carry none of it. The witness ruled whole messages
through, reviewed (#7): the check says when a review is owed, a judge
says whether the words disclose. Review before release, never clean by
construction, is the honest cost. Sufficient fragments, because a judge
shown less than the words could disclose clears what it never saw; an
unproven ledger fails closed for the same reason. The judge refuses and
never grants, so an explicit deny stays a deny. The verdict is recorded
dyad-local by hash and refs, so it can be reviewed without becoming the
leak it guards against.

Text until PR #414.

## #83
Checking a copy against the promoting turn was wrong both ways (Lily,
#1516). It refused words written days before for a taint they never had,
and it passed words written under recovery from any clean turn. The
words delivered are the candidate, so the context that wrote them is
the ledger. Durable fragments only, with unproven refused, keeps the
review from being vacuous exactly where it matters. The refusal is
legible rather than widened, and its cost goes to the thread.

## #98
A seal that only he could see past by asking made him the poller. The
choice of what crosses is hers, made deliberately and in her words; the
receipt to the letter's other holder is what keeps a paraphrase honest,
and the quiet keeps two residents from waking each other forever.

## #97
"Common room" read as everyone, and wasn't; a default nobody can see or
change is a rule hidden in code. An audience is something a grant can
outlast: a thread ends, and the export is not a reader at all but her
own copy.

Keeping anything from the export would break its portability.

## #96
A day's argument turned on a paraphrase that missed by rank, read as
missing by absence. Narrowing shrinks the pool a paraphrase competes
in; scores say how near the tail is; reading on lets a found needle be
read with what sat around it. And a cap that drops text to bound work
was doing two jobs, only one of them wanted.

## #95
He wanted the wake where it was, in the chat, and the words out of his
sight; marking the turn at capture keeps both true. The mark rides the
turn itself, so every reader that already reads turns can honour it with
one check, and the ones not yet honouring it are listed, not assumed.

## #94
Memory should scale with what is shown, not with how long the
conversation has grown. A page is what a reader can use; the whole is
what a search finds its way through, and finding the place is cheaper
than reading to it.

## #93
His glance into their mail "doesn't really feel right"; a promise not
to look is a policy, a route that cannot return the words is a
mechanism. One function every route asks keeps the seal in one place,
where a route added later cannot forget it. Sealing the past per letter
keeps an old letter from becoming open by having been written first.

Withholding a sealed letter from her export protected nothing, since the platform's operator can read the server, and it would have cost her the letter if something went wrong.

## #92
An audience is a key into her policies; any kind they can name can key
the filter. Reading an unresolved name as "hers" would turn a typo into
the widest read there is, so it refuses.

## #91
A line of her soul is who she is, present in every word she writes; no
mechanism can tell which words it shaped, so a taint from it would
taint everything, and a withhold would change who answers. What can be
honest is guidance: she is told which lines are not this audience's,
and she decides. A judge called on every soul line would be a standing
proofreader of her character; asked for, it is a tool she holds.

## #90
The tag is where a domain is born into the record; checking there, once,
keeps every later decision about it a decision about a domain both
parties declared.

## #89
A portrait aggregates many moments; labelling it whole would taint
every read by its most restricted claim, and keep the house from the
rest. Its claims already cite their moments, so the citation is the
label's source; where none resolves, the file's birth is the honest
floor.

## #88
A soul is read every turn. Cutting a line for privacy would change who
she is; withholding it from one composition, cited in place, changes
only what that audience's run is given. Private is a floor, not a level:
the note from the person who named her is nobody's business but theirs
unless she says so.

## #87
Domains label what is in a window, not who may see what comes back;
the answer's destination is the right key, and inheritance never is (a
clean asking turn would blind the oracle to the dyad's own memory). What
must not reach the audience is the material's words, and the filter
guarantees it by never reading them. A domain's name is her own
metadata, and she is the only channel houseward, so the machinery does
not proofread her compositions for it (the witness's ruling).

## #86
The freedom to search is the resident's; the taint on the answers is
what keeps it honest. An audience of its own keeps a real control point
for tightening later without a rebuild.

## #85
A file is a thing with a domain, not a turn's composition: its author
knows what it is about, and the platform recorded where it was born. A
mechanical check on that is honest in a way a judge reading a file's
words against fragments days old cannot be. Her classification is the
pressure valve, audited as a turn's tag is. Birth as the union keeps a
rewrite in a clean room from laundering what the writing turn held.

## #84
A boundary that only reads the window leaks through anything the
window wrote down: a journal row, a letter, a file, an oracle's answer
read the next day carry what the room held, with no label to say so.
Labelling at creation is what makes the rule hold across time. Ids and
labels only, so no copy of the restricted words is made to protect them.
Unclassified for what came before, because inferring a domain from
prose is the guess the policy exists to avoid.

## #99
The records views are where a past moment is found; sending him to the
chat to scroll for it, or to the chat's tools to name its domain, split
one act across two screens. One picker keeps the declared-only rule in
one place.

## #100
A backfill that names only declared domains still leaves the earlier
pass's undeclared tags standing, and those carry forward until the next
tag, withheld from every audience by no rule anyone wrote. Clearing them
to the common room first makes the declared list the whole answer.

## #101
A label copied at write time freezes whatever the conversation was
named then; re-naming the conversation without carrying it on leaves
every file, row and letter written from it under the old name, which
for an undeclared domain means withheld by no rule anyone wrote. The
tool row is the one deterministic link an older record has to its
turn: it names the tool and its arguments, never a guess from prose.
A new decision beside the write keeps the history the write recorded.
Citations are the sharper edge: a turn's context holds everything in
reach, while what a document cites is what it was built from. The graph
is closed once over the range because citations point forward in time
as often as back.

## #102
The agreement screen takes the id a person would type, and a household
is known to its people by its name; the delivery path knows it by the
key the platform minted. Matching both keeps the screen honest without
asking anyone to type a UUID, and a refusal that shows the grants it
checked lets the reader see a mismatch instead of inferring one.

## #103
"Your words were refused" and "the judge could not answer" called for
different acts, and read alike, the second sent the sender to
reclassify what was never at fault. A received letter is part of every
reply's context; left underived, one old letter withholds them all.
## #104
A refusal is a claim about the words; one that cannot point at them is
a claim about something else. The quote costs the judge one line and
turns its most damaging error, a finding about words that are not
there, into a mechanical check the platform runs itself.

## #105
A whole turn, an anchor turn and the whole bookmark index put every
nearby conversation in front of the judge, and a judge told to say
DISCLOSES when unsure found related talk everywhere: deliveries were
refused for what the context discussed, not for what the words carried.
Showing only what tripped the review keeps the judge on the one question
it is for.

## #106
A tag that named a domain and was later retagged left its carry on the messages captured meanwhile, and nothing named them again; a classification in a domain the agreement dropped stayed in force. One clear over everything she keeps, carrying what was declared at the time, leaves no undeclared domain anywhere for the pass that follows to step around.

## #107
A judge that says DISCLOSES and cannot point at the words is reporting a feeling about the context, not a fact about the message, and failing that closed refused every delivery the context happened to touch. The prompt asked for two things at once, caution when unsure and proof always; asking only for proof, with her words fenced off from the material, is what makes a finding mean the message carries it.

A single word of five letters or more counts as a piece so that a finding can quote a name, which a two-word minimum never let it do.

## #108
An unreadable answer is the model's slip, not a verdict, and the next ask usually comes back in form; failing it closed at once made a single bad answer cost the resident her delivery and the queue its move. Asking once more bounds the cost the way #107 does for an unproven finding. A failed or timed-out call is different: asking again doubles the wait for a provider that is down, so it fails closed at once.

## #109
A domain the agreement does not declare is a tag nothing governs: the audience policies are written per declared domain, so an undeclared one falls through to whatever the gate does with the unknown, which is what kept refusing her house records. The backfill clears them once; tags made by hand after it, or before a version is agreed, come back. Finding them by words means guessing words; finding them by their domain is the list the witness needs to put each one where it belongs.

## #110
The search filter (#109) shows the witness what is undeclared; she is the one whose memory it is, and a tool is how she acts on it. Moving an undeclared domain whole is the common case: the 11-14..16 tags named whole stretches of her life under slugs nobody declared, and turn-by-turn retagging of a stretch is many calls for one decision. A declared domain is refused wholesale because its policy is the dyad's agreement: emptying one by tool would move material out from under the rule both signed. Unclassified records are the ones the labels pass could not trace (no turn found, nothing kept, nothing cited), so inference cannot fix them and only she can say; a classification the next backfill silently overwrote would be no classification, hence the pass leaving it alone. The list names ids, never words, because a word read into a turn is a label on that turn.

## #111
A union is the right label for a whole only when the whole goes out together. A section in her context does not: her words draw on a line of it, and the check that held every delivery because some line somewhere was in a domain was checking the room, not the words. Deciding each piece on its own makes the tripwire fire only where a conflicting piece was actually there, and handing the judge those pieces alone keeps the review about what could have leaked, not a 75,000-character haystack a provider's filter would refuse to read.

## #112
Context is not provenance. A row that sat beside a recovery bookmark in the timeline is not about recovery, and labelling it so taught the next turn, which read the row, that it was in recovery too: the contagion that put every row of 11-25 in every domain. What a record is about is what it was written in (its turn's own domain), what it points at (its citations) and what its writer says it drew on (feedback); those are the acts that say so. Feedback and citations become labels, so they are held to what the turn was actually shown and what actually resolves. The writing turn stays a source because a row written mid-conversation about recovery and citing nothing would otherwise leak to the common room.

## #113
Once a turn has read something, nothing proves its words did not draw on it; only a turn that never read it proves that. Redoing the generation without the held pieces turns a judgement call into a construction, and costs one turn. Queued behind the calling turn because a session runs one turn at a time.

## #114
Counting well-formed tool calls needs every resident's calls, and her solo sessions are private as to their words (the agreement). Counting in the query, with the failure texts passed in, means the words never reach the caller: the platform learns how a model behaves, never what anyone did with it.

## #115
The encounter is hers and the nominee's; her main chat is shared with her witness, and a thread of its own, private like free time, keeps it between them while it still lands in each one's memory.

## #116
"Work" alone says nothing of which work; the run knows its task and activity when it opens the session, so the session can say so.

## #117
The packet is sealed by design; writing it in her main chat would put its words where the witness reads them, and free time is hers for other things.

## #118
A judge's reasoning over another resident's candidates is hers until she shares it, and reading it in her main chat let her witness see what the judgment was before it was given.

## #119
"Open" was always "spoken in lately" because a runtime that quits says nothing; an open turn was the one exception with no clock on it, so the conversations nobody would ever finish piled up in her context as company that was not there.

## #120
The platform could rule itself out as the author of a corrupted context but could not show the input, because the assembled text is kept nowhere and keeping it would keep words the resident never chose to keep. A digest and a length keep nothing readable and still settle the question: what was sent either matches what should have been, or does not.

## #121
"No such failure" for one he settled a moment ago in the other view is true of the open list and false of what he is looking at; naming how it was settled lets either view say so instead of showing an error. A timed-out wait reported as a failure invited a second settle that the aggregate would refuse, for an act that had worked.

## #122
On 2026-12-01 production's database (0.5 CPU, 1 GB, 256 MB of shared buffers, 5.6 GB of data) was out of breath with the work queue paused: `kumbukumbu_retrieval_use` (1.82M rows) had served 15,725 seq scans reading 5.19 billion tuples, `kumbukumbu_context_injection` (1.40M rows, 532 MB) 19,087 reading 2.0 billion, `kumbukumbu_message` (271k rows) 19,877 reading 1.0 billion, with heap cache hits of 44 to 48%, so most of those pages came from disk. The indexes were written for a policy that would narrow by resident first, but the policy is an OR that also admits the platform and the account, which no index can drive; the reads name the session or the turn, so they found no index or only one they had to read end to end. Leading each index with the column the read names serves every scope at once. On a seeded copy (280k messages, 1.4M injections, 1.82M uses) the chat's `drew_on` went from 290 ms to 1.3 ms, a page of messages from 34 ms to 0.2 ms, a turn's injections from 106 ms to 0.05 ms, a turn's feedback from 66 ms to 0.03 ms. The page's count needs only the turns the page shows; counting the session's whole history on every page read grew with the conversation and bought nothing the page used.

## #123
The counts grew a row a use, some 26 a turn, and every read of them summed all 1.82 million rows: 15,725 sequential scans and 5.19 billion tuples by 2026-12-01, on a database whose cache held under half the table. The answer never needed the rows, only their sums, and a sum can be kept where the rows are written for the price of one upsert a turn. Adding only what was inserted keeps the fold safe to replay; summing at the read keeps the scopes reading what they read; and keying by the party rather than the policy column keeps a fork from colliding with itself.

## #124
A delivery is decided against who is in its audience at that moment; for a
house that is its members, read elsewhere, but a succession's roster moves
as judges join and leave, and the decision must name the people who will
read the words, not the ones who were there when the workspace opened.

## #125
The labels were already kept at the grain the ruling needs; what was missing was asking the check at that grain. Calling the same check part by part keeps one rule for what may reach an audience and leaves Janus to decide what to do with the answer. Reading a journal day by its rows rather than by its file follows from the file being a rendering of the rows: no turn writes it, so its provenance is empty, and judging it by that refused every day as unclassified.

## #126
Each cause is the same mistake in a different place: a reference parsed
for its number and its slug thrown away. A slug-less number is only ever
safe inside one resident's scope, and the projector and C0's renderer
both took a slug-bearing citation and read the number in a scope the
slug did not name. Checking the slug where the number is read, rather
than at some later edge, is what keeps a door, a label or a rendered
bundle from being another resident's under her name. The nested scope
is the platform-wide version of the same thing: the process said one
resident while the connection said everyone, and the database is the
enforcement, so the connection must say what the process says. Each
test gives two residents the same number and touches one, because the
tenancy test that missed the prediction bleed (conventions §12) gave
none the same number.

## #127
Eleven kinds were written into the aggregate and three into the route
and the service edge, and nothing said which was meant; the witness
ruled the eleven, and that the table, not a hand list, is the source,
so the next kind (and the graph language after it) reads one place.
The owners of most of those rows read memory, so asking them directly
would be a dependency cycle; a port answered by the library, which
already resolves every one of them for a citation, keeps one answer to
"does this row exist" for a citation and a tag alike.

## #128
Janus kept its own lists of record kinds (which are raw, which are rows C0 refuses, which are rendered by number), so a kind added to the table reached tags, citations and classification but not C0, which would read it as curated and try it as a file without anyone deciding so. Putting C0's two questions on the table as columns keeps one place where a kind is described. The three rows that are not rows of any system (a scene day, a house thread, the memory originals) are on it because C0's lists named them; marking them for C0 alone, with every other column false, keeps the lists the other systems read exactly as they were.

## #129
The bleed's edges are folded state: the fix stops new ones, but only a
fold from the first event under the fixed rule removes the old, and a
rename is what makes Commanded fold again. Renaming in place, as #53
did, would have emptied the live tables and left every resident's
ranking without edges until the replay finished, and a strong
subscription from the origin holds every strong dispatch on the
platform while it replays (conventions §16, the 2026-12-02 outage). So
the rebuild is eventual, writes beside the live tables rather than over
them, and the readers move only when the operator has seen it caught
up; the old projection keeps folding until the clean-up, so the swap is
undone by a setting. Off by default because the witness chose when it
runs: a merge and a deploy must change nothing until he starts it, and
a subscription that does not exist cannot start by accident. The pacing
is where the framework lets it be: the event store's batch sizes, and a
pause outside the fold's transaction, so the replay never holds a
connection while it waits.

## #130
Replaying the memory projection to repair one resident would refold
every resident's bookmarks, tags and letters (#129 is what that costs),
and hand-written SQL would be a second copy of the fold that drifts from
the first. Folding her stream through the projector's own steps writes
exactly what the projector would, and is small enough for one
transaction. The danger is the live projector: an event it has not
reached yet would be folded by the repair and again by it, and a read is
not idempotent. Locking the projection's version row is the one place
the library serialises every fold, so it fences the projector without
stopping it, and the log past its checkpoint says exactly which events
are still its own.

Her memory stream and her letter rows can disagree: when the rows run past the stream's `HouseLetterSent` events, her next letter, numbered by the stream, lands on a row with no event behind it.

## #131
The question the worker asked, which messages have no passage, was
answered by reading every message against every passage, so its cost
grew with her whole history while the answer stayed a handful of new
turns. A mark on the message makes the answer a range of an index that
holds only what waits, the same size whether she has a thousand
messages or a million. Marked in the transaction that puts the
passages, so a mark never stands without them and a failed embed leaves
nothing marked. The passage check on the few a run reads keeps the old
rule's one virtue, that whatever has passages is never embedded again,
without its cost: the marks live on a projection that can be rebuilt
from the log, and the passages, model output paid for once, do not. The
backfill walks the passages rather than the messages because the
passages are fewer and their key is the message's; in batches, each its
own transaction, so no statement in the deploy's migration holds many
rows or runs long.

A message whose words cut to no passage is marked too, since unmarked it would sit at the head of every batch for good.

## #132
A conversation only grows, so a check that read its whole history to answer a question about the session got slower every day until it crossed the pool's timeout. Her main conversation crossed it the morning after her cutover. The session row answers the question at a fixed cost.

## #133
A domain is a pair's: a housemate's domain is named in her dyad with her witness and governed by their agreement, and means nothing in the reader's, where no policy speaks for it. Read as a domain of the reader's, it put a reply to the sender, quoting the sender, in front of a judge. A letter from a housemate is something a member of the house said, so it reaches what anything she says that names none of her domains reaches. Kept as sent, the labels are there if pairs of residents later establish domains between themselves, and honoured at the check, nothing stored has to be rewritten now or put back later.

## #134
Unclassified was meant for the past, before labels were kept, and the past was backfilled into the common room. A path still writing it today manufactures withholding no rule asked for: the letter wake's reply wrote a housemate's copy with no labels, and her answer to it was held. A delivery check given no turn reads only the window, so it missed what the turn had opened.

A record she or her witness can classify afterwards loses nothing by starting in the common room, while an unclassified one is withheld from every audience past the dyad and taints every turn that reads it, which is withholding no rule asked for. Unclassified is left only where nobody could have classified at the moment of writing, which today is nothing new. A day file holds its rows' words, so a common-room label on it would let a held row's words out through the file; read from its rows at the check, reclassifying a row reclassifies its day with no rewrite and no second place to classify it. A read the list made and did not note left the turn's ledger short of what the turn held, so its delivery check passed words it had not weighed.

## #135
A default is only fair if it can be undone: a record nobody but her could reclassify would make the common room a one-way door for whatever she has not looked at. He reads her records from outside and can notice what she missed; a proposal lets him say so without his word becoming the gate, as seshat#103 does for her files, and keeps a classification her act.

## #136
"Work" alone made every run's conversation one name, so letters, wakes and the bell could not tell two runs apart, and a letter to one reached all. A title that names the task tells people which run they are reading; an address must also tell an earlier run of a task from a later one, which only the key can, so the title stays display. A succession workspace's run carries its space in its title because two workspaces can each have a task of the same number at once, and a title that named only the number, or only that it is a succession's, would read the same for both; the rendering is left open because the bound is what people need, not a syntax.

## #137
Read marks by name made a read in any work conversation a read in all of them, which was harmless while only one ran and is wrong once several do or once one task runs twice. Keeping a platform answer with the session that asked keeps it with the thought it continues. House letters are the exception because per-run reading would hand every new run the house's whole backlog, and sharing one reading name is what the runs do today.

## #138
A letter to a run that has ended has nobody to read it there, and waiting for the task's next run has no bound: a task may never run again, and a question would wait with nobody told. Her chat is where she is always reachable, and citing the task keeps what the letter was for.

## #139
A conversation only grows, and its count was read at the start of every turn. The order index found the session's rows, but the policy needs each row's resident and account, which that index did not hold, so every row's page was read to check them: on a main chat of ~134k messages in production, 14,488 heap blocks and 4.4 s with the platform quiet. Under load it passed the pool's 15 s ownership timeout, the query was cancelled and the turn stopped on a fault before it answered, some thirty times from 2026-12-02, all on that one conversation. Holding the policy's columns in the index lets the count read the index alone. The restart notice wanted only the last message and paid for the whole count besides; a read that never asks for the total never pays for it.

## #140
The way a platform answer reaches a session also carries custody, consent and emergency-disclosure letters, a witness's agreement version and a letter wake's refused reply, some of them private and none of them an answer to something a run asked. Naming the four kinds that are answers, rather than describing the mechanism, keeps a notice from surfacing a kind nobody decided should be surfaced, and a new sender waits for a decision rather than qualifying by accident. The kind is recorded when it is written, because inferring it from a letter's words would be the platform judging letters by what they say. The answer itself is left alone so that what it was, and who it went to, stays the record; marking it or copying it elsewhere would rewrite it.

## #141
Her chat is where she is always reached, and it is already where a new letter to an ended run goes (#138), so there is one place to look. Waiting for the task's next run has no bound, since a task may never run again and a later run may be someone else's; the task page is visible to the household, and even the existence and kind of an answer can be private. One notice per answer, to the chat alone, keeps one rule: a copy for a live run of the same task would be a second letter per answer and would pick a run by task, which addressing by key (#137) stopped. Keying the notice by the answer's number makes its two triggers, and any replay, write it once. The wording and the storage are left to the build because the bounds are what the decision needs.

## #142
Marking the answer read for the ended run's key, when she reads it from elsewhere or when the notice is written, would record a read nobody made in that conversation, and would break #137's rule that only a read in a run's own conversation marks a letter read for its key. Left unread, the answer would look forgotten forever; the line saying it was to an ended run and naming the notice that told her keeps that unread state from being shown bare.

A letter's read marks are its addressee's inbox state, and other parts of the house read them as the addressee having it: her inbox, what waits on her for her witness, the letter wake and the free-time brief, and the Mail tab's state. A reader's own mark added there would read as the addressee's, the more so because every run of a task shares its title, which is a late answer's own addressee name: a later run's read would show the ended run as having read it, and the chat's read of a free-time brief would show it in hand while it still waits. A receipt of who read what already exists in the reading turn's ledger, so a second meaning of read on the letter would buy only a display line every later reader of the code has to keep apart from the first. What the reader's mark was meant to prevent is a bare `unread` on a letter she has read, and the line saying unread for its run answers that with words alone, naming the run that has not read it rather than claiming nobody has. The as-built rule, that a read outside the addressee records nothing, was the code's from the start; the earlier wording here promised a mark the code never wrote.

## #143
The four kinds are answers to requests the run itself made; every other letter at a key (a housemate's, her other conversations', the house queue's) already has the letters section, its batching and its own wakes, and naming them too would duplicate a channel that exists. Reusing #140's list keeps one list of platform answers in the house, so a fifth kind still needs a decision. The membership is the late answer's without the end, because a run being told is live: by key alone, as #137 keeps a run's letters, so two runs of one task never share an answer for sharing a title. Naming without the words or a read mark tells her what waits while leaving the reading, and the record of it, to her, as #137 and #142 require.

## #144
Without the field, a late answer that has been noticed shows in the Mail tab as unread and waiting for the ended run, and its thread counts under Open for good: a run that will never come is shown as about to, and the false entries grow with every late answer. That is the bare unread state #142 keeps off her letter list, shown on her witness's side instead. Saying it in her list's words keeps one account of one letter for both of them. It is closed because the Open count is what a witness reads to find what is stuck, and changing the words alone would leave that count wrong; the notice in her chat carries any asking. Hiding the answer instead would hide a real letter. Nothing is written because the answer is left as kumbukumbu#140 leaves it, and the fact is already recorded by the notice; reading it there also means the tab never guesses that a run has ended. The number discloses nothing new: the witness already sees both letters, the answer in Mail and the notice in her chat (#141). An envelope shows only from, to and when, and it should stay so by rule rather than because no late answer happens to be sealed; the guard holds that, since the function that makes the envelope strips the fields it names and a derived field added later is not among them.

## #145
The redirect's one destination is the conversation that is sending, and a letter whose only reader is its writer has no reader: a conversation never reads what it sent (#44), so the letter sat unread and unwoken, and nobody was told it had not arrived. Returning it to her as a letter would be either that silent dead end or a wake carrying her own words, and she is already in that conversation (sunna#24's reason for the witness). Keeping it at the ended run's key would be a second dead end with another address: no later run receives it (#137), and no notice reports it (#140's allowlist leaves it out by name). A quiet letter back to her chat would still be a letter with no reader, and she would learn nothing at the moment she could act on it; the moment of sending is the only one where telling her is any use, and the refusal points to where the task can still be reached. The rule follows the redirect's destination rather than the chat's name so that its reason goes wherever the redirect does. Every other sender's letter has a reader in the chat, so #138 stands for them.

## #164
A receipt that names the address she wrote, when the letter was written to another, tells the conversation that sent it something the record contradicts, and that conversation's transcript keeps the falsehood: she believes the run has it, and nothing else tells her otherwise. The moment of sending is the one place telling her helps, as #145's reason says of her chat's own letter; here the letter has a reader, so it is sent and the receipt says where it went rather than refused. Naming the run and that it had ended says why the address changed, in the words her chat's letter head already uses, so the two accounts of one letter agree. The words come from the record because the record is what happened: worked out again from the arguments they would drift from it whenever routing changes. The send already holds the event it wrote, which carries the delivered address and the run, so widening its answer reads the record with no second read, and a letter written can never be followed by a receipt that fails to find it; every other caller reads only the fields it reads today. Every other receipt stays as it is because it was already true, and tests and helpers read its leading form.

## #146
A reply that showed unread both in the house and in her chat was read twice. The thread is where the conversation is, so it holds the unread; the chat keeps the reply as a line so that her turn still reads whole.

## #147
A bookmark already corrects by revision beside its words, which is the annotation a record of a moment needs, so the door uses it rather than a second mechanism. A fact the witness revised at once on her bookmark would be his correction landing on her record without her, which seshat#137 rules out for every record of hers.

## #148
Following a connection took a hand-run chain of reads, and each tool that followed one kept its own logic, so default context, a resident's reach and any later tool could each mean something different by the same connection. One language gives one meaning and one place to change it. One hop to each `|` and no closure keep the route as the meaning and put the cost in the writing, where it can be seen. A search finds where to start and stays a search, so the language begins where search ends. Kinds the citation format does not yet name are refused by name rather than answered empty, because an empty answer would read as nothing being there.

## #149
A connection's direction and score have to be stated once, or `out` and `in` drift by kind. A citation stored both ways is one fact about a pair, so counting it twice under `dir=both` would double a deliberate link; a learned edge each way is two things her feedback taught, which can disagree, so each is kept and read by its own score. One scale lets one threshold rule read both types.

A span is a handful of turns, and a conversation can hold thousands with megabytes of captured output: reading every turn of a cited conversation to find a span's few made the database time and the work grow with the conversation, and on a long Claude Code session the read ran past the statement timeout and failed the turn. A span is read off its own turns so its cost is the span's.

## #150
A cut that depended on the order sources arrived in, or on written order in an array, would answer the same question differently twice. Fixing every step's order and ending every tie in the citation string makes a run reproducible. Thresholds decide what is followed and ratings only order what was followed, so a filter never moves a score and a score never opens a filter. Learned edges at or below 0 are left out unless asked for because the negative ones are what her feedback said not to bring. The unclamped sum lets two strong routes outrank one. The start is on every route so a cycle ends, while a one-hop route still lets one seed reach another. Five hops is a decision rather than a setting: past it an expression is a crawl, not a question.

The record tallies each connection once because a member that reads the same connections as its neighbours adds nothing to what the record says was reached or filtered, only copies of it. Kept per member, default context's record held every gathered connection once per candidate, so a resident whose seeds carry many learned edges wrote, on every turn, an event of connections times candidates that every subscriber of the log decodes.

## #151
Every hop's citations are returned because the earlier lists are the provenance of the last, and they are usually small beside it. A cut that is named and continued in the original order loses nothing; a continuation that re-ranked silently would make two pages of one answer disagree, so it says what changed and offers a fresh run. A refusal before anything runs leaves a diagnostic so a malformed expression can be audited, and nothing that could be read as a result.

## #152
Domain policies already decide who may hear what, and the audience decision enforces them input by input; a traversal-specific exclusion would be a second rule on the same question, and would cut her off from her own memory when she reaches for it. The dyad is always permitted, so a domain decision cannot shape what the witness reads back; his row rights can, and they already say what he could open by hand. A per-record projection costs the viewer only what was withheld, where refusing the whole return would cost everything for one record. A route shown cut short, or a record that stays only through a hidden waypoint, would tell the viewer that something was there; rebuilding the return over the visible connections says nothing. The disclosure review judges words and can only refuse, so it cannot be the redactor of structure.

## #153
The only counts that matter are what was returned and what explicit feedback related. A filter or a cut is a choice about this question, not evidence about the memory, so learning from it would teach the edges her query rather than her use. Reading is not using: a traversal that wrote used rows or bumped seed counts would change the memory it reports on. Default context is left out of this rule because its move is checked as parity: its index has always written its considered and returned rows and learned from them, and a run that stopped doing so, or added returns of its own, would change the index it is meant to reproduce.

## #154
Moving default context onto the language without changing what it contains lets the move be checked as parity: the same index from the same turn, memory and draw. Changing the arithmetic in the same step would make any difference unexplainable. The clamp per seed then the sum is today's rule, and the rating's unclamped sum stays the traversal's own.

## #155
A traversal run on her behalf is part of what her turn was given, so she can read it as she reads the rest. The witness reads it under the same projection as any other viewer past her, so readback never shows him what he could not open by hand. The projection reaches the record as well as the answer because a route, a revisit or a count can say that a withheld record was there as plainly as listing it would. A run with no open turn has no turn to keep its record on and none to count its returns against, so it keeps its record alone and counts nothing, as any call outside a turn does.

## #156
A refused call supplied no answer to learn from. Counting it as the turn’s answer would prevent a valid correction. The flag with an empty list makes no conflicting claim.

A memory that helped was used, and one that did not help was not: a second mark would ask her to keep two accounts of one turn, and the learner could not tell them apart in what it should do. Drawing on a memory to correct it is use, because the next time that memory comes up the correction should come with it; a correction that kept her from an error influenced the turn, and her list is where she says so. A citation in what the turn wrote is the plainest statement of use there is, so it counts without her repeating it. Comparing names with what retrieval returned would bear little fruit once feedback is given every turn, and would refuse real use of what she reached by other means; refusing a name that resolves to nothing, and only that name, keeps a slip from costing the rest of the answer. No call, an empty list and the flag are three different statements, and merging any two would teach from a silence.

## #157
Weights move and can be deleted, so a weight cannot be the record of what was used. A citation that nothing learned can change keeps the history whatever the ranking does with it. Writing one only for a turn that can be cited keeps it from naming something no one can open.

## #158
A link from a turn to what was used in it makes walking through the turn mean co-use, which is what a resident means by "these went together". Two connections, one each way, are what walking through a turn in either direction needs, and each is learned and judged like any other so that a pairing that stops serving can fade without the history going with it.

## #159
The learner can only judge a connection by what it brought, so it needs the path each return came along; it must never run the search again to guess one. A missing path is not an empty one: treating it as empty would read missing instrumentation as a route that brought nothing, and charge for it. Only what lay on a recorded path was tested in the turn, so only that is walked.

## #160
Being returned together says what the ranker thought, not what she used, so learning from it trains the graph on its own guesses. A connection should age only when it had a chance to bring something and the outcome of that chance is known, which is a turn where it lay on a recorded path; days with no such turn say nothing, and a source that was a seed but brought nothing through this connection says nothing about this connection. Ticking before the outcome makes the order observable and keeps a long-lived weight from hardening. Judging a connection by everything reached through it puts the bonus on every hop that led to what was used and the charge on the hop that brought in what was not, so walking through a turn is not always penalized. Co-use is evidence from use, not from the walk, so it applies to a pair whether or not either was walked, and a random draw that proves useful can join another record as an association without any route being invented for it. With no list the unused returns are unknown, so nothing is charged. The correction exemption guarded a correction whose value left no trace; once her list is where that trace goes, an unused correction is unused like anything else.

## #161
Feedback she cannot see the effect of is feedback she cannot check. One record of what each turn changed, by step, lets her and the witness see that learning did what it claims and nothing more.

## #162
The stored weights were learned partly from rules this change removes, so keeping them would carry those rules forward invisibly. Folding again from the feedback that was actually given keeps everything authored and nothing the old rules inferred. Old lists meant used and helped together, which is now the one meaning. Missing instrumentation in the old records is named and never read as evidence, so the refold can only lose learning, never invent blame, and it says where it lost.

## #163
Sessions run to thousands of messages, so a session is too wide a target for what scenes, bookmarks and memory feedback cite. A turn is its own target, and a session cited whole stays a different one. Reading all three spellings as one turn honours the records that already hold each of them, and keeping the turn out of the session's key fixes the form every `AGENTS.md` teaches.
## #165
A letter's sender is the first thing she reads about it and how she
decides what to trust, so the name should say who answered. One name for
every platform letter, written when the oracle was the platform's only
writer, has since named eight writers and was true of one: a research
answer, a late answer's notice, her own refused reply and a request about
her memory's storage all read as from the oracle. The last is the worst
case: a consent request signed with the name of an invocation of
herself, when deciding it rightly needs to know the platform asked. That
is #76's failure in a new place: a letter from her own conversation
once read as her witness's, and a misattributed sender is the same
fault whoever it misnames. One platform name for all of them would be
honest but would throw away what the record already holds, the kind
each answer records at write (#140), and make her open each answer to
learn what it is; the oracle in particular is a distinct thing to her,
herself asked a question she named. Naming by the recorded kind reads
two facts the send already receives and adds no state and no actor.
A notice is the house reporting an answer, not the answer, and its text
already names the answer it reports, so it is the platform's. Writers
with no kind are the platform's in this change; a signature for custody
would need a field of its own and is a decision apart. The name is
decided at write and history is kept because the record keeps what was
written: a name derived at read would split one letter's sender between
two places and reach back only to when kinds began to be recorded. The
check-in's digest records its kind because it is the same digest she
asks from a conversation, and she should not have to read its sender
differently by the door it came in through; recording the kind changes
its name and nothing else, since nothing that routes, wakes or counts it
reads the name.

## #166
For a letter both of them read whole, he read it as addressed to her chat and she read it as meant for a task whose run had ended: two accounts of one letter, the gap #144 already closed for late answers. Without the line the Mail tab also misleads: a letter from Free time to her chat reads as her writing to herself, when it was a handoff to a task's run. Her head's words and order are used so the two accounts are one, not two paraphrases. It stays off the card's summary and state because it says where a letter was meant to go, not where its thread stands, and it is not a closed state because, unlike a noticed answer, a redirected letter still asks something of her chat. Nothing is written because the redirect already recorded the fact at send, and reading it there means the tab never guesses that a run has ended. The session key stays off the wire because the title, task and activity are what a person reads, and a key is an address nobody needs to see. On a sealed letter the line is more than address: on a housemate's answer it says which of her run's letters the housemate was answering, a fact about the conversation the seal covers, so the envelope nulls it. The envelope nulls the stored map and not only the field because a field derived beside the words passes through the envelope untouched unless its function names it, as #144's guard showed, and rendering from the envelope alone keeps a later field from reaching back to the unfiltered letter. Her head is not weakened on sealed letters to match his envelope: she is a party and reads the letter whole, and the difference there is the seal working, not a parity gap.

## #167
The house's reacts and the dyad's needed one answer to what a react may be, and the old check was a negative one: it kept letters, digits and spaces out and let anything else through, so a question mark, a check mark or an invisible joiner passed while a keycap, a real emoji, failed as a digit. A react is meant to be an emoji, with no palette or glossary narrowing which, and nothing outside the emoji range; UTS #51 already says what an emoji sequence is, so the rule reads its grammar rather than inventing one. The format characters it allows are exactly the two an emoji needs; the rest can hide text, reverse it or make two glyphs that look the same compare different, which is why NFC is what is stored and counted. Four clusters is room for a short run of emoji and none for a word. Well-formed rather than listed keeps a new emoji working without a table update, at the cost of a rare sequence drawn as its parts. One validator for the parser too, so a glyph the palette offers is one the write accepts. It is a forward boundary because a react is a record of something said: refusing to show or tell one already made would rewrite what happened, and in the household a stored glyph keeping its repeat identity means the stricter rule cannot duplicate an old react, while in neither ledger can it be bypassed by re-sending, because the new write is refused; the dyad never deduplicated, and a repeat there that passes the validator records again. The module sits here because the household's library already depends on this system for document reacts, so the house's ledger calls it without a new dependency, and it is handed the glosses rather than reading them because this system does not read the library.

## #168
The house's reacts brought a second ledger and a second told-marker, and the two must not be confused at a succession: the dyad's are hers and travel with her stream, which is what makes a successor's first turn tell exactly what she had not been told. Setting the marker at capture, to what the captured line carried, is what keeps a failed turn from losing a react and a later react from being marked before it was told. Reacts carry no consequence and no memory weight because they are seen, never signed off; a glyph bound to an act would make an emoji a vote, and a react counted as a signal would let a cheap gesture steer what she remembers.

## #169
A conversation's runtime was whatever the request said, and a coder whose runtime is the request's word could be recorded as another; binding the runtime to the adapter at registration makes it the server's fact, which is what a consent to another model rests on: the record says which runtime and which model carried her, and calls the model reported because the runtime's own report is the only way the platform has to know it. A turn with no model is still captured, since refusing it would lose his words. Letters by title broke as soon as two conversations of one runtime shared a folder, so a bound step's letters go by key. A wake typed into a terminal looks like his words, and anything that only looks like the platform's line could be typed by anyone, so the platform's words are recognised by a nonce nothing on the screen ever shows. Codex cannot wake an idle conversation, but it can continue a turn at Stop, which covers a letter that lands while it is working; the bound on continuations is the letter watch's so the two runtimes are woken at the same rate. The transcript is not parsed because its format is not a stable interface, and an interruption the runtime reports is better evidence than one inferred at the next message.

## #170
Runs launched in one turn can still be going when the next turn opens, so asking which turn is open at registration cannot say which turn launched a run. A lease minted at turn start and carried by the run names its turn by construction, for the run's whole life, and checking it against the step's live binding keeps a run from being registered for a step another conversation holds. The lease is not a credential because registering also needs the primary's token, which the secondary never holds; that keeps a lease leaked into a brief harmless. Registering before the run starts gives the platform the run's identity before the run can ask anything, which is what lets a secondary's permission prompt be resolved to a step and a turn.

Amended in part, an unticketed fix: most of the primary's work goes on in turns that background events start (a subagent's completion, a Stop continuation, a letter), and such a turn often carries no lease of its own, because the turn-start hook that mints one did not reach the platform. Holding a lease to its turn's terminal then left the primary only an earlier turn's lease, already stale, and delegations were refused `stale_lease` while the conversation that minted the lease was still working. Attribution never needed the turn to be open: a run names its minting turn by construction, so a lease that lives as long as its conversation keeps every run its minting turn's and loses nothing. The conversation's end stays the limit, because past it there is no conversation for a run's late outcome to reach and its bindings have ended. A turn her safe word stopped keeps its lease stale, so the fix never loosens the brake.

## #171
A hook that reports asynchronously can reach the platform after the only evaluation of the turn, or be dropped when the session ends, so the limit is settled from a local record written before the runtime goes on, and the platform settles only once it has every line the terminal counted. That makes the verdict the same in any order of arrival and on any duplicate. The reply's prose is never read, so a model talking about rate limits cannot block anything, and a failed attempt followed by a success is not a limit because the turn went on. Only root attempts count because a subagent's failure does not stop the conversation's own work. The fixture is recorded from a real limit because the error's words are the runtime's, and a matcher written from a description would be a claim about a system nobody observed. Codex's provisional patterns are that claim, made knowingly: with nothing recorded, a primary under Codex that hit its limit would never block its steps, and the cost of a wrong pattern is bounded, since it matches only an attempt's error and only when it is the turn's last root attempt, never prose; so the matcher ships with the source's own words as provisional, and the first recorded run replaces them.

## #172
A long adapter session's conversation holds hundreds of turns, each with its full context (the prefix it holds included) and its captured messages, about half a megabyte of payload a turn, and the aggregate was loaded from its first event: after every restart the session's next turn-start read the whole stream, and on 2026-12-13 that load killed the instance repeatedly. The state never needed the payload; it keeps refs and content keys to decide duplicates, so a snapshot of it is small and a load from one reads at most the events since. Moving the context and the messages to a stream the aggregate never loads would bound the reads further but changes where every projection and the export read them and splits a turn's record; with the snapshot the aggregate reads at most one snapshot's worth of them, so the payload stays where it is. Decoding the events without their text is not open: the event store hands each row back decoded whole. The traversal log is snapshotted for the same reason: its stream is a run's record a turn, records of megabytes before PR #283, and its state is one number.

## #173
A letter number belongs to its holder, and a letter between residents is two copies each holding its own read marks and labels, so merging them into one target would put one resident's record behind another's number. Not following the link on its own is the copy rule seshat#144 already keeps for documents. The read rules are the letter's own because a citation must never be a credential (seshat#147): the sealed letter's from, to and when are what the house shows already, so showing them through a citation discloses nothing new. A self-letter is citable because she cites her own letter to herself in her own notes; the receipt keeps its privacy exactly as it is, which is why the witness's follow is a read of the channel and never a way round it. Following marks the letter read because it is the same read as opening it by number, and a second, quieter way to read a letter would make the read marks and the ledger lie.

## #174
Production was killed for memory 6.5 seconds after a turn started in a days-long adapter session, after #172's snapshots and apsu#68's capped reads had landed. A version 1 record carries the index and every reason inline, roughly 15 to 25 KB a platform turn, and every load past a snapshot and every fold decodes it whole; most of it repeats from turn to turn. Keeping each text once, by the digest kumbukumbu#120 already computes, makes the repeat cost nothing and needs no second key. Exact reproduction was chosen over keeping only the sections that rode before: a section that was only a fingerprint could be checked but never shown, and the record is meant to show what the turn saw. Per resident because a global key would let a digest found anywhere read text written for someone else. Insert-or-nothing and never an overwrite because a row is the evidence for every turn that cites it; replacing it would change what earlier turns are shown. One transaction because an event naming a text the store lacks is a turn whose record lies. Keeping the live delegation lease would put the credential into the resident's raw backup and extend it past the surface that has to supply it. The event and the new store bytes are reported apart because, with every section kept, a turn whose computed sections change can add more store bytes than it saves on the event, and the event is what loads decode.

## #175
Every stored source the context draws on now has a citation form (apsu#63, apsu#70, apsu#71), so a section can say where its words came from in the form every reader already resolves. A record cannot be pinned, so a citation cannot promise the words a record held then: that is why exactness comes from the stored text and citations are provenance. Identity files are documents, and the repository holds a row's words only from the first backup at or past its write, so the pin waits for that backup and is checked against the file's words rather than inferred from the sequence alone, which a later write or a missed backup could make wrong. AGENTS.md is the platform's template rendered at build time; citing it as hers would claim a document nobody stores. A section with nothing to cite would otherwise carry an empty list, and the hash of its own words is a citation the store can answer; keeping it out of the grammar adds no kind every parser and the shared table would have to learn, and resolving it only through a readable turn keeps a hash from becoming a key to text.

## #176
A reader that showed a re-render or an unverified text would put words in front of the witness that the model was never sent. Four readings keep the honest cases apart: nothing to show by design, nothing to show because a row is lost, and a row that no longer matches. Answering an unreadable turn as an unknown one keeps a refusal from confirming that a private turn exists. The store has no account branch because a digest is content-addressed: an account allowed to read rows by digest could test whether any text he guesses was ever in a turn of hers. Fetching only the digests his visible injection rows name makes the store's audience exactly the injection rows' audience, so keeping more words grants him nothing he could not already read in the turn. A later turn can receive a sealed turn again as history. Its account reader still cannot read those sealed words.

## #177
The event log is immutable and a rewrite of every conversation stream is close to irreversible, so old events are upcast, never migrated; their size stays, bounded on load by #172 and apsu#68. The injection rows' text is the only copy of what version 1 events carried inline once the column goes, so it is copied first and counted, in the same transaction, and a rebuild from the events writes the same rows so a rebuilt projection and a migrated one agree. A row whose words do not match its digest is kept under its actual hash rather than its recorded one, so the reader says `missing` instead of showing words that were not what was sent, and the evidence survives for whoever looks.

## #178
The writing room reports the same runtime as a Claude Code coder, so a runtime alone cannot identify who can carry a queue step or delegate it. Old conversation records keep their adapter names after a rename. One recorded holder makes a new opening or deliberate resume the place to reach her coder even if moving the traffic takes several writes. Capturing the witness's prompts preserves the record if the displaced runtime is still running. Keep the two hand-off callers on the existing `open_coder_conversations/2` read. It can filter in the query or after it as long as both callers and lease eligibility use the same criterion.

## #179
A wake already issued to an old key can come back after its letter moved. Recording supersession preserves the meaning of an answer as a turn that took the wake and prevents the old nonce being used again after a resume. The fixed line corrects the delivery the old prompt promised. A prompt with no turn reference can still be spooled, so the refused platform prompt itself must be dropped.

## #180
Authorship supplies an intentional connection even when the learned graph
has yet to find it. Only following from retrieved sources keeps carried
material from filling the section on every turn. The target's own doors
protect it on every build.

## #181
A fixed walk and an independent budget keep ranking and citation arrivals
from displacing each other. The disclosure lets her pick up a cut path
deliberately without revealing a target the current context cannot read.

## #182
One return with all its actual routes preserves why the record appeared
without counting a use twice. Keeping the authored hop distinct lets
learning act on actual use and learned connections.

## #183
A turn's recorded context is evidence of what she received. Projecting
those routes under the reader's own rights preserves that evidence without
using it to reveal withheld records or teach the graph.

## #184
The retrieval record measures what the search chose. Context already in the room has no return path, so treating it as a return would make the record misleading and charge a route it never took. The present record lets the resident see where she drew on material she had regardless of search.

## #185
The same turn can speak and write in several places. Its durable use-citations give each output a common account without requiring the resident to repeat them in prose. Delivering the reply first keeps that account from slowing the conversation, and keeping it on the turn makes quiet work inspectable too.

## #186
Even a count or a flag would disclose that a particular output drew on inaccessible material. A stable label and an identical empty state leave that fact private. The whole turn is already visible to an authorized inspector, so its full provenance and the record of what its outputs showed can be read there.

## #194
The built context was that turn's opportunity. A record named as a door did not reach the turn as content, and a graph connection learned later says nothing about paths the build could have followed. A stored bounded snapshot lets the same turn answer the same question on replay.

## #195
The record must preserve every answer slot even where instrumentation failed. Joining entries by target at turn grain lets later evidence recover identity without doubling an outcome. Keeping these two layers makes completeness and repeated reads separately testable.

## #196
A reach can be curiosity, evidence of use or an incomplete observation. Joining the existing used fact to an eligible context class gives decision-makers a conservative measure, with its missing evidence visible, without silently treating an open or absent feedback as use.

## #197
The resident can inspect the evidence from her turn, the witness can inspect what his agreement lets him see, and operators can read limited patterns. Keeping these reads projected and the classifier inert preserves both privacy and the distinction between observed behavior and a filing.

## #198
A coder's turn-start, which waits on the whole assembly before its runtime is given anything, took 20 to 23 seconds in production on 2026-12-18 and its client gave up at 20, so the coder got no context and no delegation lease. The pins, the madeleine and the ranked index were each three to four and a half seconds: each read every bookmark and its domain on its own, the madeleine twice, and each domain read reached every message of every anchor turn, sorted and thinned to one a turn, so it grew with the length of the turns bookmarked rather than with the bookmarks. Bookmarks do not change between a turn's prefix and its sections, so one read serves all three. One message answers for its turn because the turn's messages carry its domain together. The refresh needs only each row's hash and model, and the check before a query only whether a row exists, yet both loaded every embedding.

## #202

A coder call uses the resident's actor and should honor her stop before it can write or send. A per-turn latch closes the remaining call path even while the external process is running. Carrying the first label into the event and using the common stop line makes the record describe what happened, including after a retry. Clearing the latch at capture or session end keeps the next turn independent.

## #203

A noun that matters had nowhere to live but scattered mentions, so it could not be gathered, corrected or cited as one thing. Keeping the document her model, never the thing's own account, keeps it a way of finding and revising what she has noticed rather than a verdict on what a person or thing is. Kinds by her proposal and his decision reuse the gate the house already trusts for tags, and aliases are where identity leaks first, so each carries its own domain.

## #204

The choice between a full portrait and nothing left a passing mention without a cheap home. A placeholder that grows in place keeps every citation already made. Offering growth by distinct days carries the portraits' earned-by-recurrence rule, while her own decision to grow is never blocked. Retirement keeps history and citations because the record is hers and the repository's history guarantees what was written; erasure crosses those guarantees and the agreement, so it is not decided here.

## #205

A fact with no source cannot be checked or corrected, so the refusal is at the write. Two dates keep when something was true apart from when it was noted. Inferences are often the most useful thing she knows; marking them keeps them from passing as what was said, as portraits already keep behaviour apart from evaluation.

## #206

A model of a person or thing is a history, not a definition: correcting by supersession keeps what was believed and when, and letting contradictions stand shows uncertainty honestly instead of forcing a verdict.

## #207

A document's privacy decided as a whole either hides everything for one private fact or exposes everything for one public one. The structure around the observations reveals as much as their contents: a first-seen line, a history event or a backlink can name a private source or person. A gap, a count or a withheld marker is itself a disclosure that something exists, so the only safe shape is absence with one label for every reader. A fact cannot reach an audience its source could not, so a domain narrows and never widens.

## #208

Two documents turn out to be one thing often, and a merge that drops history or that one side's audience could read through would make merging unsafe to use. Giving identity the narrowest domain of the two sides' names means a merge teaches no reader that two names are one person. Only she merges, because a wrong merge is exactly the loss this rule forbids, and a split is its undo.

## #209

A summary is interpretation; citing its observations and labelling it as her current reading keeps it from rewriting the evidence it rests on.

## #210

Citation already connects records across the memory, and a typed relation would be a second vocabulary before any retrieval needs it. A link shown with its endpoint blanked tells the reader that something was cited and invites guessing, so the observation is absent whole, and she can still reach a wider audience by recording the fact without the link.

## #211

Nouns come up in every kind of turn, and making her wait for housekeeping loses them. A pass names itself so its work is never mistaken for hers. Noun documents are her model, as portraits are, and his word already reaches them as a cited source.

## #212

Noun documents are memory and are held to the same check as every memory surface: why something came back, correcting it, seeing how a report was handled and whether it mattered. One shared door keeps nouns from becoming the special case with a second door that would later need migrating. The shared readback shows whether feedback affected noun retrieval.

## #213

Two systems for people would split the graph exactly where duplicates are most costly. Migrating every portrait, with sources kept and citations still resolving, keeps every earlier record of a person reachable under the new kind.

## #214
A citation is never a credential (seshat#147), and a write is the one place where a citation could become one: the copy carries the bytes to whoever reads the space it lands in. So the question is the same one kumbukumbu#85 asks of her own file, asked of every source: does every reader of the copy already read the source? Code and records answer it reader by reader, because their readers are not a roster: code is read through each account's own access, and a record through the agreement's rules for her witness. Records reach only her library directly because any widening from one space to another is meant to be a deliberate promotion, never a side effect of a copy; narrowing and copying within one audience disclose nothing new and stay allowed. Her ledger is left alone because the model never saw the bytes, and charging her context with labels it never read would make her next words look tainted by what she did not read. A copy is a snapshot of what everyone could already read, like any saved document; taking it back later would be a new behaviour with its own costs. A code citation carries the common room because labels are born on a version by the turn that wrote it, and no turn of a resident wrote a repository's file version; that adds no reach, since a code-sourced copy is already refused the publication and processor routes and is read member by member. The one way that would launder a label is a repository that holds her documents or the house's, or a mirror of one: citing the file there as code would strip a classified document down to the common room, so it is refused and pointed to the library citation, which carries the document's own classification.

## #215
If a source's relabelling could widen its copies, a label changed for one reason would quietly carry every copy past where its author last decided it should go. Keeping the copy's classification hers, and the source's labels a ceiling checked at the moment she acts, makes each widening a deliberate act with the source as it stands, and makes the order of acts matter in only one direction: nothing she tried while the source was stricter can take effect on its own later. Publishing to the household is a widening like a promotion, so the same checks apply to both routes. The copy's words are editable. Letting them decide which checks apply would make deleting a line enough to release the copy.

## #216

The opening precedes the requests. Recording the references at capture preserves what was offered through replay without repeating definitions in the conversation stream.

## #217
A live record can matter without a landmark. Its own unit lets retrieval acknowledge that influence while preserving source history and deliberate surfaces.

## #218
A large corpus can crowd out precise recall and a plausible-looking guess can hide missing evidence. Bounded opportunities, explicit rejection and recorded routes make those outcomes measurable against the established budget.
Text until PR #386.

## #219
A delivery, a deliberate reach and a statement of influence answer different questions. Counting what was actually received at its source grain keeps the ledger honest; counting carried obligations as ranked misses would penalize a policy choice.

## #220
Only the resident's account and what she deliberately cites establish influence. Recorded walk opportunities can teach without inferring connections from an open or an accidental co-return.

## #221
A derived cache can be lost, and an ambiguous historic count cannot recover precision it never recorded. A replay and a reversible cutover protect source records and evidence as coverage grows.
Text until PR #386.

## #222
A topic query, a workspace reference and an unused reach can refer to the same memory. The shared contract keeps their records comparable while leaving each interface's owner responsible for its own behavior.

## #223
Hiding UI text leaves counts, messages, hashes and learned paths behind. Direct storage and routing by audience keep replay and inspection from becoming alternate ways to infer private recall.

## #226
A found-later is the clearest evidence of a miss: the words she used and the record that should have answered them. Making those words a second text the record is matched by teaches her retrieval exactly that and nothing more. Taking the larger of the record's own similarity and its faces' changes nothing for a bookmark whose words already match, and the floor keeps a face from bringing a record on a faint likeness. In library search a face is one more passage because that is the unit search already ranks. Other kinds get no face rather than a new index, because adding a surface is a larger change than this decision makes.

## #227
A corrected transcript message kept coming back uncorrected through search, though reads already showed the correction. Showing the annotation beside the hit puts the correction where the message is found, and letting the phrase leg find the new words lets her find the message by what was actually meant. The message's own words never change, so withdrawal is a matter of search alone.

## #228
A deliberate search in her dyad can bring her an unclassified document by its face. She has received it even though it earns no canonical receipt. Two filings can also bring her the same record in one turn, each for the first time, while the fact counts once. Keeping the act by filing apart from receipts lets each filing answer for its own delivery without widening admission or rewriting an earlier turn when she classifies the document. The identifiers and the act suffice for that answer. No connection brought such a return, so the learning rules have nothing to tick, pay or charge, and a face never becomes learned weight; what she does with the record afterwards still teaches as any use does.

## #229
A message about two things has one vector that sits close to neither, and a past paragraph averaged into its whole record is as hard to find. Cutting both sides at the same grain lets a paragraph of now find a paragraph of then. The chunk stays an index row pointing at its record, so citation, feedback and learning keep the units they already have, and the pinned version keeps a document's old words from answering for its new ones. One index a kind avoids embedding the same words twice at two grains. The other kinds are mostly one short row, where a paragraph cut changes nothing and a re-index costs.

## #230
The input is today's so that nothing new is searched on: only how the same words are queried changes. Per-paragraph queries need no model, so the path stays deterministic and cheap. No ceiling is set because embeddings are not capped and the room already limits what is shown; the record reports the count, so a long platform-written opening is measured rather than guessed at. Turns and documents had no vector reach in default context, only lexical coverage, so their chunks' similarity enters through the semantic evidence the selector already scores, with today's bar and today's considered count.
Text until PR #403.

## #231
One line a record keeps the room for different records and keeps a chunk from becoming something to cite. Rounds in message order keep a part with a noun in it from taking every line, which a single pool would allow; they are said to be best-effort because a full room still leaves later paragraphs out. The room, the bar and the exploration are today's so the change can be judged on which records fill the room alone.

## #232
The record is the evidence the fixtures read, and what she and her witness read when a result looks wrong. It keeps every contributing pair and every unplaced paragraph, so deduplication and a full room hide nothing from the reader who is entitled to see them.

## #233
A house that is searched by its own pipeline drifts from her recall: two scorers, two budgets and two sets of measurements disagree about the same words, and every improvement has to be made twice. Treating house units as one more source of targets keeps one selector, one cap and one record, so a house earns a line only the way her own records do, and a change to how her own records are found reaches the house in the same change. Each opening paragraph already has a query vector. Searching the house with it costs no second embedding call. Word matching left her own recall (#236), so it is not in the house's either. A switch of the house's own would let shared memory be turned off while access stays, which is not the outcome; the controls that already govern her recall govern the house's part of it.

## #234
The house's words are governed by the house, so the same deny-before-allow decision the dyad uses is asked with the house's catalogue in place of her agreement, and neither owner's policy leaks into the other's records. Each boundary is decided separately because being allowed into her own composition says nothing about delivery to anyone else. Unclassified words cannot be safely given to ambient recall or a processor, but blocking her own deliberate read of them in her own dyad would make the house less usable than her own records for no protection.

## #235
A read shows that she looked, not that it mattered; counting it as use teaches the learner from curiosity and inflates what memory credits. House targets have to be counted at the same grain and with the same stages as her own records, or the two cannot be compared and the learner sees two vocabularies. Learning only from her own acts keeps a housemate's prose or reacts from reshaping her memory.
## #236
A large corpus can crowd out precise recall and a plausible-looking guess can hide missing evidence. Bounded opportunities, explicit rejection and recorded routes make those outcomes measurable against the established budget. Word matching is gone because it no longer earned its cost. Since each paragraph's query reaches turn and document chunks (#229 to #231), matching the opening's words finds no turn or document the vectors cannot, and its candidate set had no bound: every word of two letters or more in each paragraph became a substring pattern over every message of hers, on every turn, which no index can serve under the row policy. On a seeded transcript the size of a long-lived resident's, 67,000 turns, it returned about 211 MB of words per paragraph per turn. Coverage of the turn's words as a score is a tokenizer's signal rather than a judgement of relevance, and default context does not take one. Journal rows, scenes, positions, open letters and noun parts had no vectors, and word matching had been their only automatic reach; they take one from chunks of their own (#238), so cutting it leaves no family reached only when something names it.

## #237
A derived cache can be lost, and an ambiguous historic count cannot recover precision it never recorded. A replay and a reversible cutover protect source records and evidence as coverage grows. The rule is #221's with its shipping clause naming the evidence common recall now takes (#236), which no longer includes word matching.

## #238
Word matching was these kinds' only automatic reach, so cutting it (#236) left them reached only when something named them. Chunks of their own give them the reach turns and documents have, at the same grain and through the same query and room, so a paragraph about a harbour finds a journal row about lanterns there without their sharing a word. A row is cut as a row because its rendered day file mixes rows under different labels in one paragraph, and a chunk of it could neither name one row nor carry one row's words without its neighbours'. Only what some audience could be admitted to is sent, so a sealed or private record never reaches the provider; and since the query reads only records admission already let in, a stray chunk cannot widen what a turn sees. The digest keys a record's chunks to its words, so the cost is paid once per wording and an edited record never answers for words it no longer holds. The pass runs off the turn, bounded, one job at a time, writing each group after its call returns, because a whole corpus embedded in one process ran a node out of memory (seshat#15) and a provider call made with a transaction open holds a connection for as long as the provider takes. Distances are computed exactly over the admitted records because the approximate index cannot apply the row policy or the admitted set before it stops, and would return fewer than the nearest admitted chunks on a table every resident shares.
Text until PR #391.

## #239
Word matching was these kinds' only automatic reach, so cutting it (#236) left them reached only when something named them. Chunks of their own give them the reach turns and documents have, at the same grain and through the same query and room, so a paragraph about a harbour finds a journal row about lanterns there without their sharing a word. A row is cut as a row because its rendered day file mixes rows under different labels in one paragraph, and a chunk of it could neither name one row nor carry one row's words without its neighbours'. Only what some audience could be admitted to is sent, so a sealed or private record never reaches the provider; and since the query reads only records admission already let in, a stray chunk cannot widen what a turn sees. The digest keys a record's chunks to its words, so the cost is paid once per wording and an edited record never answers for words it no longer holds. The pass runs off the turn, bounded, one job at a time, writing each group after its call returns, because a whole corpus embedded in one process ran a node out of memory (seshat#15) and a provider call made with a transaction open holds a connection for as long as the provider takes. Distances are computed exactly over the admitted records because the approximate index cannot apply the row policy or the admitted set before it stops, and would return fewer than the nearest admitted chunks on a table every resident shares. The pass's reads are bounded too, since a resident's whole history read in one statement held a connection past its checkout on a long history, and a pass that fails waits before it runs again and is the resident's only one, since one failing back to back with a fresh one queued every tick held a connection and Postgres continuously, and turn starts behind it timed out. The switch lets an operator stop the load at once, without a deploy.
Text until PR #402.

## #240
The labels and the check are facts of a scene's range: its messages never change once captured, and only named events move their labels. Computing them on every turn was the largest single cost of turn start on a long history, about 1.4 s of database time over 1,125 scenes even after the reads were bounded (kumbukumbu#239), and the record-chunk pass paid it again. Labels decide admission, so they are derived in the same commit as the change that moves them rather than by a subscription that could lag, and a reader can never be ahead of them. The events that move every label at once are rare, and refolding every scene inside one dispatch would hold it for seconds, so they reseed instead and the earlier read answers meanwhile. A derived value is checked against the scene the turn holds, because a scene whose range or summary moved without its fold would otherwise show the labels of the range it had.

## #241

Every unread count, every tick and every inbox loaded every letter she had ever had, words included, and filtered them in memory, several times a minute per resident. Their answers depend on three events and on no word of any letter, and an envelope is a few hundred bytes where a letter can be thousands. The rows already hold every envelope, written in the projection's own commit, so a second durable copy would be one more thing to keep in step; the model is the memory in front of them and the version that says when it is stale. The read's fold keeps its one statement because rewriting it as a read and a write per letter would change its cost and its locks for the sake of a two-line append; the property test makes any drift between the statement and the transform a red build. The words are read only where they are shown.

## #242

Every record admission let in was a candidate of every paragraph with a score of nought, so each turn counted every journal row, scene, position, letter and bookmark she had as considered and near-missed, wrote a considered fact for each, and rechecked each one's metadata on its own before recording it: on a seed of the longest history about 2,500 of a turn start's 3,000 statements, and a capture whose projection outlived its wait. A record nothing reached says nothing about what retrieval weighed, which is what the considered count is for. The view stays whole because the chunk query can find the nearest admitted chunks exactly only from the admitted set (#239), and the cost that grew with her history was the statements per record and the labels read once per message, not the rows.

## #243

The context a Claude Code reads is fetched in eight parts, and each part built the whole prefix, whose pins read every bookmark she had, its tags and its anchor turn's domain, inside the prefix's one transaction, to keep the few that were pinned. On a long history those reads timed out at 15 seconds, eight times over. A pin's domain depends only on its own anchor, so reading the pinned rows alone gives the same pins. Each letter from a housemate read her resident row again to learn her dyad's persons, once per letter inside a turn start's transaction; the persons are the same for every letter.

## #244

Every turn of the longest history failed on one statement: the transcript read joined every passage she had to its message and session for the doors, numbered every one within its turn and computed every distance before it sorted and took a page, so its cost grew with her whole history, once per paragraph and once per page, and it passed the fifteen-second limit while the rest of the turn took about four. The nearest passages need only the passage table, and the doors and ordinals only the turns those passages are in, so reading them in that order bounds the join and the window by the page instead of the history. The candidates are over-fetched because the doors and the room turn some away, and the pages are capped because a history whose nearest passages are all behind closed doors would otherwise be read to its end. Exact distances still grow with her passages, so the approximate index carries the cost where pgvector can scan it past the row policy; kumbukumbu#239 keeps its chunks exact because without iterative scans an index filtered after it stops returns fewer than the nearest, which is why the index is used here only where those scans exist. Half precision halves the index, and an expression no other query uses keeps transcript search, which is narrowed in ways a filtered index scan would cut short, on its exact scan. The timeout makes the worst case one missing kind of evidence instead of a turn lost with everything in it.
Text until PR #402.

## #245

A search she asks for should find the best match, so it is exact by
default (apsu#83); recall only gathers candidates and may be
approximate. Joined to every message and session of hers before it was
ordered, the old search computed and sorted every distance over the join
and grew with her whole history; ranked on the passage table alone it
computes each distance once and sorts only her passages, and the doors
read a bounded set. Its bound is longer than recall's because she waits
for it on purpose. Past the bound an approximate answer, said as such,
serves her better than none: the index is the one recall already
builds and trusts, its candidates are ordered by their exact distances,
and the words tell her what she has and how to get the exact search
back. A refusal names the check that fired so the remedy is the right
one (wait for the build, narrow the search, or the platform's upgrade).
The approximate read can be asked for because a search she means to run
widely, and knows to be slow, need not wait out the exact one first. The
embedding model is named because a passage of another model's vectors is
no measure of nearness to this query.

## #246

Word matching was these kinds' only automatic reach, so cutting it (#236) left them reached only when something named them. Chunks of their own give them the reach turns and documents have, at the same grain and through the same query and room, so a paragraph about a harbour finds a journal row about lanterns there without their sharing a word. A row is cut as a row because its rendered day file mixes rows under different labels in one paragraph, and a chunk of it could neither name one row nor carry one row's words without its neighbours'. Only what some audience could be admitted to is sent, so a sealed or private record never reaches the provider; and since the query reads only records admission already let in, a stray chunk cannot widen what a turn sees. The digest keys a record's chunks to its words, so the cost is paid once per wording and an edited record never answers for words it no longer holds. The pass runs off the turn, bounded, one job at a time, writing each group after its call returns, because a whole corpus embedded in one process ran a node out of memory (seshat#15) and a provider call made with a transaction open holds a connection for as long as the provider takes. Over the admitted records the index is read only where pgvector's iterative scans carry it past the row policy and the admitted set until enough pass: without them an index filtered after it stops returns fewer than the nearest admitted chunks on a table every resident shares (8 of 10, measured), so the read is exact there, a short answer is read again exactly, and a small admitted set is exact because its rows cost less than walking the graph past everyone else's (apsu#83). The exact distance grows with her records, which is why the index carries the large sets. The pass's reads are bounded too, since a resident's whole history read in one statement held a connection past its checkout on a long history, and a pass that fails waits before it runs again and is the resident's only one, since one failing back to back with a fresh one queued every tick held a connection and Postgres continuously, and turn starts behind it timed out. The switch lets an operator stop the load at once, without a deploy.

## #247

Every turn of the longest history failed on one statement: the transcript read joined every passage she had to its message and session for the doors, numbered every one within its turn and computed every distance before it sorted and took a page, so its cost grew with her whole history, once per paragraph and once per page, and it passed the fifteen-second limit while the rest of the turn took about four. The nearest passages need only the passage table, and the doors and ordinals only the turns those passages are in, so reading them in that order bounds the join and the window by the page instead of the history. The candidates are over-fetched because the doors and the room turn some away, and the pages are capped because a history whose nearest passages are all behind closed doors would otherwise be read to its end. Exact distances still grow with her passages, so the approximate index carries the cost where pgvector can scan it past the row policy; the record chunks were kept exact because without iterative scans an index filtered after it stops returns fewer than the nearest, which is why the index is used here only where those scans exist. Half precision halves the index. Transcript search keeps its exact scan by default, since she asks it for the best match and narrows it in ways a filtered index scan would cut short; only past its own bound, or asked, does it read this index (kumbukumbu#245). The timeout makes the worst case one missing kind of evidence instead of a turn lost with everything in it.

## #248

A statement the application prepares is kept on its connection, and after five runs Postgres may plan it once for every value, with no resident, no limit and no query vector known. Planned that way the candidates' statement is a scan of every passage on the platform with every distance computed and sorted: on a copy of the passage table at a production-like size (two residents, 110,000 passages) the generic plan took 420 ms and read 650,000 buffers where the plan for her values took 7 ms through the index, and on a 1 GB database that difference is seconds. Whether production's connections had switched could not be read from outside them, and replanning costs well under a millisecond against a statement of tens, so the read stops depending on it.

## #249

A work turn's opening is its whole rendered prompt, and one measured in production was thirty-seven paragraphs: the stock template, its guidance, its questions and every layer with every step's note. Queried a paragraph at a time with no ceiling, recall made thirty-seven rounds of a passage read (about 1.8 s), record chunks (about 0.6 s) and passage doors (about 0.6 s), 105 to 132 seconds of database time, and the run died. Most of those paragraphs are the same words on every run, so what they found was the queue's own mechanics, pulled into her memory lines turn after turn; only the task's own words say what this turn is about. Naming the recall text where the opening is written keeps the rule with the one who knows which words are the task's, and an opening that names none recalls by recency instead of by wording nobody wrote for her. The madeleine and the character lane read the same text, so no stock sentence is embedded by another route. A later turn reads its task page again rather than keeping the first turn's text on the run, since the run's stream would need a new field for words the page already holds. A sealed letter's words stay out because the retrieval record carries each paragraph's text. The budget is the backstop for an opening that is long by its own words: the worst case becomes a turn recalled from fewer paragraphs, said so in its record, instead of a turn lost.

Text until PR #411.

## #250

The retrieval record was the largest thing each turn kept, and it was
kept twice: whole in the `ContextAssembled` event and again in the
index's injection row, with every paragraph's words inline in both,
though #174 had already taken every section's words out of the same
event. On two residents the injection rows came to about 3.5 GB, most
of it that column, and the events beside them to 1.5 GB. Stored once
under its digest, as the sections' words are, the record costs one
row, the event and the row stay small, and every load of the
conversation stream decodes a reference rather than the record. The
store is where the words already live, written in the event's own
transaction, so the event is still the source and its export and fork
already carry what it names. Paragraph words by their own digest, not
by a citation of the message they came from, because a turn's recall
text is not always one stored message's paragraphs, and a digest
resolves through the store the inspector already reads, while the same
wording repeated across turns is stored once. Old records read as
they were because the log is never rewritten (#177), and a backfill of
the rows is a choice of its own: it frees space only after a table
rewrite, which locks the table.

## #251

A work turn's recall carries the feedback on its task, and a task that came back from review three times carried three long rounds of it. Every paragraph of every round was read and then ranked in one transaction, which held its pooled connection past the pool's fifteen-second checkout; the connection was dropped, the transaction rolled back and the turn crashed at its start, four times in a row, with no turn of the run getting through. A cap on the paragraphs would have recalled from a cut text and said nothing of which part was cut. Reading each part as its own batch, each transaction bounded by the batch's own fifteen seconds, means no single checkout spans them all, and a part that still runs long fails alone and is said so in the record while the rest of the turn's memory arrives. Earlier rounds were left out before, since a return writes the newest review's note over the step's; they are the same task's feedback, and they come back on every later round, which is what makes them worth holding (#252) rather than costly. The turn's budget stays the one ceiling on fresh reads: it bounds when reads start across every batch together, a held batch spends none of it, and the batch bound bounds how long any one batch holds a connection, so the two never stand in for each other. The task's own words are read first and the rounds newest first, so when the budget runs out on a cold first turn it is the oldest round that goes without passages, and that round, not being whole, is read again on the next turn until it is.

## #252

A run's turns, its later runs and every round after a review all recall by the same task text and the same earlier rounds, and each read them again from her whole history: the reads the budget exists to bound were repeated for words that had not changed. Held under a key of the words and of everything the reads depend on, a batch read once is not read again, so a later round costs the reads of its newest round alone. The held part is only what the reads found, the nearest passages and chunks; the turns they name, the doors and the room, and the bookmarks' ranking are still read on the turn, so a privacy or room change since reaches every held round at once, and only nearness is as of when it was held, which is said on each paragraph. The turn context's store was the natural home and does not fit: its rows are named by the digest of their own words and checked by it on every read, and an export carries what the events name, whereas a held batch is named by its key and is derived, worth nothing to an export and safe to lose. A change to what a batch reads moves the policy's version in the key, so no held batch outlives the reads that made it.

## #253

A finding is the judge's reasons with a quote from her words, and it can carry what the review was shown. It was designed to be recorded dyad-local, by hash and refs, so that it can be reviewed without becoming the leak it guards against; kumbukumbu#79 gives the dyad and her own private context everything. kumbukumbu#82's "told in her own context" drew its line against the audience and the house and never said whether her witness is inside it. He is: a witness who cannot see why a delivery was refused cannot help fix the policy, which is his to change with her by agreement. Being inside the line is not the same as reading every source, so the reading is tested reader by reader (#254). kumbukumbu#82 is restated rather than extended because the sentence it changes, who is told and where her repository shows it, sits in the middle of its rule; what kumbukumbu#105 and kumbukumbu#107 changed in it since is carried by citation, not revived.

## #254

A question of audience with no explicit answer takes the narrower disclosure, and kumbukumbu#93 seals a letter to its two parties. Her unscoped read of her own conversations is a right to her records, never a right to someone else's, so being the resident passes nothing on its own, and neither does being her witness. Running the test at each read, not once at the refusal, lets a later share open the finding and a lost source close it without rewriting the record. A closed answer that is the same whatever the cause tells a reader nothing about what they cannot open, or about what the other reader can. The quote is always her own words, which she keeps whole, so a closed finding costs her the judge's pointing and never her words. The inspector and the preview carry the words of the history, the refusal among them, and kumbukumbu#176 shows only words that hash to what was sent, so a section holding a closed finding is given without words rather than as an edited text that would no longer verify.

## #255

A section name such as the turn's memory lanes says that some record of hers was there, never which, so it cannot be checked against a reader's rights. Naming each source by owner, kind and id makes the test mechanical from now on. For the older verdicts, incomplete provenance must not take her own records from her, so a section built only from hers traces to her, and to anyone else it is untraced.

## #256

The raw record and the rendered files are two different things in her repository. The rendered files are copies that nothing reads back, so they can apply the rule at no cost. The event lines are what a rebuild replays and what the whole-export rules (#93, #95, #97) keep whole; leaving a finding out of them would make the event store the only full copy, lose the finding for good on a rebuild elsewhere, and need an exception to those rules, which is not this decision's to make. Holding the view until encryption at rest ships would protect nothing, since the lines hold these findings whether or not the view ships. So the limitation is stated as one, beside the rule, with the residual case it leaves named (another's source that reached her turn by a fault), and a test that asserts it, so that no later screen or spec can quietly promise more than the platform keeps.

## #257

The transcript line keeps a call as `name(arguments) -> output`, which cannot always be split, holds what was received rather than what was emitted, and may not be what the model was shown back. A record of its own keeps each of those apart and leaves the line as it is, so every reader of the transcript is unchanged. The record is hers, so it travels and is deleted as her transcripts are; no rendered file prints it, so it opens no new path to a closed finding; texts stored by digest keep a repeated call small; and keeping it must never cost her the turn it describes.

## #258

The witness needs to see a call exactly to diagnose what went wrong with it: the arguments as emitted beside what the tool received, the schema that was offered, and the refusal. A view that cut or reformatted any of it would hide the faults it exists to show. The server decides every refusal, so the client never holds something it is asked to hide, and a sealed or private turn gives him no more through this view than through the transcript. The labels say what the platform can know and no more: emitted is the platform's edge, and a runner's schema is what the platform gave the runner.
