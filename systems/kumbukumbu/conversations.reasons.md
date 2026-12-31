# kumbukumbu/conversations: reasons

## kumbukumbu#14
Commanded holds one aggregate per stream and a session is the unit that
grows at turn volume; keying on the content rather than the ref is what
makes a retry from a spool harmless, since the adapter that lost the
first send cannot know the ref the core gave it.

## kumbukumbu#15
Spec §6.3 names the policy on `message` and `session` as the enforcement
and the client as never it; a both-ways scope is the one `projection/3`
already writes.

## kumbukumbu#16
Spec §6.3: capture is loud on failure and resolved by an event with its
actor; a failure that only logged would be a transcript with a hole
nobody can see.

## kumbukumbu#18
Measured in the test suite, where the clock is fixed: ordering by
`sent_at` then `role` returned every assistant reply ahead of every user
message, `["assistant", "assistant", "user", "user"]` for two turns. The
store's event number is the one order the log itself asserts, and it
costs nothing: the projector already has the metadata.

## kumbukumbu#26
Spec §8: "`turn-start` reporting the session so the next tool calls are
attributed to it." Measured, not inferred: `OneiroiWeb.AdapterTest`'s
first run crashed `Projectors.Conversations` with `:utc_datetime_usec
expects microsecond precision, got: ~U[2026-10-26 12:00:00Z]`, and
every later test in the run lost the repo, because a projector that
dies takes Commanded's handler tree with it. A wire value is never
trusted to fit a column.

## kumbukumbu#23
Spec §5: "a summary that never deletes history." The watermark is the
store's sequence (kumbukumbu#18) because it is the one order the log asserts; a
message count would move when a capture failure is retried. The join
rather than a second read: the capture-cost test (conversations_test)
budgets `recent/3` at four statements, and a constant extra read would
spend that budget on nothing that grows.

## kumbukumbu#37
Lily's David sessions came across with their original instants (sima-qian
kumbukumbu#19), and the nightly pass reads messages by instant across every
session. Without the exclusion, a night inside the pass's window would be
judged a second time on a platform that did not hear it, and the judge's
spend would follow her whole history. Refusing the kind at the client edge
keeps the exclusion from being a door: a session a client could open as
`imported` would be a session no judge ever reads.

## kumbukumbu#28
Spec §6.3: "while it holds, a solo session lists as a locked row (kind,
parties, no open), the resident may still share one (`SessionShared`)";
"enforced as the RLS policy on `message` and `session`, not in the
client". Keying the messages away is the policy doing it; the refusal
on the read says the same thing in words.

## kumbukumbu#29
Spec §6.3: "revealing it grants read on the earlier sessions, locking
it does not". Every earlier session, because a witness who handed over
no longer witnesses and the wall is all or nothing (spec §6.12).

## kumbukumbu#40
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

## kumbukumbu#41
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

## kumbukumbu#42
"Open" cannot be read from the protocol: a runtime that quits says
nothing. A turn in flight is certainly open; a turn or an opening
lately is probably still being worked in. The window is a guess at a
working session's pauses, and saying "last spoken in N minutes ago"
beside each keeps the guess from reading as a fact.

## kumbukumbu#47
The session's memory (its recent refs, its running turn, its queue) is one process's, so a deploy's overlap of two instances, or a session process restarted mid-turn, leaves a retry under the same ref unseen, and the turn runs twice.

## kumbukumbu#50
The order of a conversation is needed to read it and an instant is
needed to store it, so a message without one gets the one before it.
That stand-in is honest at the storage layer and a lie anywhere a
person or a resident reads a time, so the record says which instants
were placed and every view that shows a time says so.

## kumbukumbu#57
A scrubber over months cannot load months to draw a screen, and a jump
to a spot has to land there without reading up to it. The unpaged
shape stays because a client that has not changed must not break; the
paged one follows the transcript's own (`more` in the direction read)
so the client learns one convention. A date means her day, because the
navigator is drawn in days she lived, not in UTC.

## kumbukumbu#58
The track needs to know where the weight of the record lies before it
loads any of it; one count per day per kind is the least that draws it.
Every day of the range is answered, zeros included, so an empty day is
a fact the server states rather than a gap the client infers.

## kumbukumbu#60
The client placed a session on a day by its opening or its last turn,
so the Oneiroi chat, spoken in every day, showed on two days of a month.
Grouping the messages by day under the witness's own scope puts each
session on the days it was lived, and the scope keeps every count to
what he may already read. A locked session's messages are not his to
count, so it keeps to the two instants its row already shows him,
rather than a per-day count that would say more than the session list
does.

## kumbukumbu#67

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
witness's query keeps kumbukumbu#59's privacy in the query itself; hers does not
need it, her reads being whole.

## kumbukumbu#68

A reader who remembers when something was said, and not its words or
its bookmark, had no way in but paging back. The instant is answered by
the nearest message on the later side, because a reader asking for
"Tuesday at 3" wants what was said from then on; past the end it falls
back to the last message so a time after the session's end still lands
somewhere rather than refusing. It reuses `around` instead of a new
route so the client's one window read, its anchor and its paging
forward and back all hold unchanged.

## kumbukumbu#71

The decision whether citing moves to the night too turns on use, and
the tool messages already hold the evidence; reading only the name keeps
the count from becoming a read of what she wrote.

## kumbukumbu#73

A day's shape without its words, so a note can point her at what to
read rather than carry it.

## kumbukumbu#75
A count, not a page: the badge needs a number, and reading the messages
to count them would load what nobody asked to see.

## kumbukumbu#94
Memory should scale with what is shown, not with how long the
conversation has grown. A page is what a reader can use; the whole is
what a search finds its way through, and finding the place is cheaper
than reading to it.

## kumbukumbu#114
Counting well-formed tool calls needs every resident's calls, and her solo sessions are private as to their words (the agreement). Counting in the query, with the failure texts passed in, means the words never reach the caller: the platform learns how a model behaves, never what anyone did with it.

## kumbukumbu#115
The encounter is hers and the nominee's; her main chat is shared with her witness, and a thread of its own, private like free time, keeps it between them while it still lands in each one's memory.

## kumbukumbu#116
"Work" alone says nothing of which work; the run knows its task and activity when it opens the session, so the session can say so.

## kumbukumbu#117
The packet is sealed by design; writing it in her main chat would put its words where the witness reads them, and free time is hers for other things.

## kumbukumbu#118
A judge's reasoning over another resident's candidates is hers until she shares it, and reading it in her main chat let her witness see what the judgment was before it was given.

## kumbukumbu#119
"Open" was always "spoken in lately" because a runtime that quits says nothing; an open turn was the one exception with no clock on it, so the conversations nobody would ever finish piled up in her context as company that was not there.

## kumbukumbu#120
The platform could rule itself out as the author of a corrupted context but could not show the input, because the assembled text is kept nowhere and keeping it would keep words the resident never chose to keep. A digest and a length keep nothing readable and still settle the question: what was sent either matches what should have been, or does not.

## kumbukumbu#121
"No such failure" for one he settled a moment ago in the other view is true of the open list and false of what he is looking at; naming how it was settled lets either view say so instead of showing an error. A timed-out wait reported as a failure invited a second settle that the aggregate would refuse, for an act that had worked.

## kumbukumbu#122
On 2026-12-01 production's database (0.5 CPU, 1 GB, 256 MB of shared buffers, 5.6 GB of data) was out of breath with the work queue paused: `kumbukumbu_retrieval_use` (1.82M rows) had served 15,725 seq scans reading 5.19 billion tuples, `kumbukumbu_context_injection` (1.40M rows, 532 MB) 19,087 reading 2.0 billion, `kumbukumbu_message` (271k rows) 19,877 reading 1.0 billion, with heap cache hits of 44 to 48%, so most of those pages came from disk. The indexes were written for a policy that would narrow by resident first, but the policy is an OR that also admits the platform and the account, which no index can drive; the reads name the session or the turn, so they found no index or only one they had to read end to end. Leading each index with the column the read names serves every scope at once. On a seeded copy (280k messages, 1.4M injections, 1.82M uses) the chat's `drew_on` went from 290 ms to 1.3 ms, a page of messages from 34 ms to 0.2 ms, a turn's injections from 106 ms to 0.05 ms, a turn's feedback from 66 ms to 0.03 ms. The page's count needs only the turns the page shows; counting the session's whole history on every page read grew with the conversation and bought nothing the page used.

## kumbukumbu#132
A conversation only grows, so a check that read its whole history to answer a question about the session got slower every day until it crossed the pool's timeout. Her main conversation crossed it the morning after her cutover. The session row answers the question at a fixed cost.

## kumbukumbu#136
"Work" alone made every run's conversation one name, so letters, wakes and the bell could not tell two runs apart, and a letter to one reached all. A title that names the task tells people which run they are reading; an address must also tell an earlier run of a task from a later one, which only the key can, so the title stays display. A succession workspace's run carries its space in its title because two workspaces can each have a task of the same number at once, and a title that named only the number, or only that it is a succession's, would read the same for both; the rendering is left open because the bound is what people need, not a syntax.

## kumbukumbu#139
A conversation only grows, and its count was read at the start of every turn. The order index found the session's rows, but the policy needs each row's resident and account, which that index did not hold, so every row's page was read to check them: on a main chat of ~134k messages in production, 14,488 heap blocks and 4.4 s with the platform quiet. Under load it passed the pool's 15 s ownership timeout, the query was cancelled and the turn stopped on a fault before it answered, some thirty times from 2026-12-02, all on that one conversation. Holding the policy's columns in the index lets the count read the index alone. The restart notice wanted only the last message and paid for the whole count besides; a read that never asks for the total never pays for it.

## kumbukumbu#163
Sessions run to thousands of messages, so a session is too wide a target for what scenes, bookmarks and memory feedback cite. A turn is its own target, and a session cited whole stays a different one. Reading all three spellings as one turn honours the records that already hold each of them, and keeping the turn out of the session's key fixes the form every `AGENTS.md` teaches.

## kumbukumbu#172
A long adapter session's conversation holds hundreds of turns, each with its full context (the prefix it holds included) and its captured messages, about half a megabyte of payload a turn, and the aggregate was loaded from its first event: after every restart the session's next turn-start read the whole stream, and on 2026-12-13 that load killed the instance repeatedly. The state never needed the payload; it keeps refs and content keys to decide duplicates, so a snapshot of it is small and a load from one reads at most the events since. Moving the context and the messages to a stream the aggregate never loads would bound the reads further but changes where every projection and the export read them and splits a turn's record; with the snapshot the aggregate reads at most one snapshot's worth of them, so the payload stays where it is. Decoding the events without their text is not open: the event store hands each row back decoded whole. The traversal log is snapshotted for the same reason: its stream is a run's record a turn, records of megabytes before PR #283, and its state is one number.

## kumbukumbu#174
Production was killed for memory 6.5 seconds after a turn started in a days-long adapter session, after kumbukumbu#172's snapshots and apsu#68's capped reads had landed. A version 1 record carries the index and every reason inline, roughly 15 to 25 KB a platform turn, and every load past a snapshot and every fold decodes it whole; most of it repeats from turn to turn. Keeping each text once, by the digest kumbukumbu#120 already computes, makes the repeat cost nothing and needs no second key. Exact reproduction was chosen over keeping only the sections that rode before: a section that was only a fingerprint could be checked but never shown, and the record is meant to show what the turn saw. Per resident because a global key would let a digest found anywhere read text written for someone else. Insert-or-nothing and never an overwrite because a row is the evidence for every turn that cites it; replacing it would change what earlier turns are shown. One transaction because an event naming a text the store lacks is a turn whose record lies. Keeping the live delegation lease would put the credential into the resident's raw backup and extend it past the surface that has to supply it. The event and the new store bytes are reported apart because, with every section kept, a turn whose computed sections change can add more store bytes than it saves on the event, and the event is what loads decode.

## kumbukumbu#175
Every stored source the context draws on now has a citation form (apsu#63, apsu#70, apsu#71), so a section can say where its words came from in the form every reader already resolves. A record cannot be pinned, so a citation cannot promise the words a record held then: that is why exactness comes from the stored text and citations are provenance. Identity files are documents, and the repository holds a row's words only from the first backup at or past its write, so the pin waits for that backup and is checked against the file's words rather than inferred from the sequence alone, which a later write or a missed backup could make wrong. AGENTS.md is the platform's template rendered at build time; citing it as hers would claim a document nobody stores. A section with nothing to cite would otherwise carry an empty list, and the hash of its own words is a citation the store can answer; keeping it out of the grammar adds no kind every parser and the shared table would have to learn, and resolving it only through a readable turn keeps a hash from becoming a key to text.

## kumbukumbu#176
A reader that showed a re-render or an unverified text would put words in front of the witness that the model was never sent. Four readings keep the honest cases apart: nothing to show by design, nothing to show because a row is lost, and a row that no longer matches. Answering an unreadable turn as an unknown one keeps a refusal from confirming that a private turn exists. The store has no account branch because a digest is content-addressed: an account allowed to read rows by digest could test whether any text he guesses was ever in a turn of hers. Fetching only the digests his visible injection rows name makes the store's audience exactly the injection rows' audience, so keeping more words grants him nothing he could not already read in the turn. A later turn can receive a sealed turn again as history. Its account reader still cannot read those sealed words.

## kumbukumbu#177
The event log is immutable and a rewrite of every conversation stream is close to irreversible, so old events are upcast, never migrated; their size stays, bounded on load by kumbukumbu#172 and apsu#68. The injection rows' text is the only copy of what version 1 events carried inline once the column goes, so it is copied first and counted, in the same transaction, and a rebuild from the events writes the same rows so a rebuilt projection and a migrated one agree. A row whose words do not match its digest is kept under its actual hash rather than its recorded one, so the reader says `missing` instead of showing words that were not what was sent, and the evidence survives for whoever looks.

## kumbukumbu#216

The opening precedes the requests. Recording the references at capture preserves what was offered through replay without repeating definitions in the conversation stream.

## kumbukumbu#257

The transcript line keeps a call as `name(arguments) -> output`, which cannot always be split, holds what was received rather than what was emitted, and may not be what the model was shown back. A record of its own keeps each of those apart and leaves the line as it is, so every reader of the transcript is unchanged. The record is hers, so it travels and is deleted as her transcripts are; no rendered file prints it; texts stored by digest keep a repeated call small; and keeping it must never cost her the turn it describes.

## kumbukumbu#258

The witness needs to see a call exactly to diagnose what went wrong with it: the arguments as emitted beside what the tool received, the schema that was offered, and the refusal. A view that cut or reformatted any of it would hide the faults it exists to show. The server decides every refusal, so the client never holds something it is asked to hide, and a sealed or private turn gives him no more through this view than through the transcript. The labels say what the platform can know and no more: emitted is the platform's edge, and a runner's schema is what the platform gave the runner. A wake answering a sealed letter has no message of its own, so when it fails nothing in its transcript carries the seal; its failure does, or a failed turn would open to him with the letter's words in its calls.

## #3

A rerun needs the parties, not only the mark: the forward out of a sealed turn finds its receipt's addressee from them (kumbukumbu#98), and a rerun sealed to her alone would lose that for every failure. A column rather than a read of the event when a retry is pressed keeps the retry off the main chat's long stream, and the event already carries the parties, so a rebuild fills the column with no new event. Two different seals on one turn cannot happen by design; failing closed to her alone keeps each housemate's words from the other and from him, and keeping it so stops a later failure from undoing that.

## #5

The open makes the conversation's key itself, so a caller told the open failed had nothing to go on and gave up work whose first part had landed: from 2026-12-29 to 2026-12-30 free-time slots were recorded failed, each open taking the dispatch's five-second wait with the conversation recorded on the log. Going on at once would be no better: the turn reads the conversation's kind, privacy and audience from its row, and a row not there yet reads as no conversation. Waiting for the row, bounded, gives the caller what an on-time open gives.
## #6

An open recorded with its read copy late was answered as a failure, so the kit, which keeps a key only from an open that answers, opened another conversation at its next hook, and each opening moved every binding and letter of her coder to the new one: the load that made the next open late too. On 2026-12-31 fourteen conversations opened in twenty-two minutes that way. The key is the open's own, made before the dispatch, so the answer needs nothing the read copy holds; a turn on a row not yet folded is refused once and the kit keeps the key, where a wait for the row could outlast the kit's own request timeout and start the loop again. The slot taking already has a retrying reaction on the opening, so a taking that cannot finish in the request is not lost. The kit's pause covers what the server cannot answer at all, a request that timed out or a platform down: without it every hook opens again, and doubling keeps a long outage to a few attempts an hour.
