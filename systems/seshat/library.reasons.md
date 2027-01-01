# seshat/library: reasons

## seshat#13
Spec §6.5: "path is kind, registry says what a kind may do (document-
kinds audit)"; conventions §11: "a document's kind comes from its path,
never its content". Access per kind is the same rule from the writing
side: mail, feeds and correspondence are inbound's to write (spec §6.6),
the journal is the journal's.

### seshat#13, the bounds
The bound on a segment was 100, a guess, and the import's rehearsal on
Lily's repository left a 104-character wiki name behind under it. 255 is
a filesystem's own bound on a name. The whole path had no bound at all
while every column holding one is `:string`, 255 wide in Postgres, so a
deep enough path would have failed in a projector rather than at the
check; it is bounded there now.

## seshat#15
Spec §6.5: "a file is re-embedded only when its hash or the model
changes; a re-index with nothing changed costs three statements and no
model call"; CLAUDE.md: a test that seeds three rows cannot see a
cost, so the statements are listed, not counted. One provider call per
run because every call is a ledger record and a chunk per call would
make the ledger the size of the library.

Text until PR #542.

### seshat#15, the batches
The index sent every changed chunk in one request. Sized before Lily's
import, her library is about 549,000 tokens in a thousand-odd chunks,
where OpenAI documents an embeddings request at most 2,048 inputs and
300,000 tokens; the request would very likely have been refused and the
import would have completed with her library unsearchable. The bounds
are set well under those documented limits and are guesses, not
measurements against OpenRouter.

### seshat#15, the groups
The paragraph re-cut (kumbukumbu#229) left every document's digest
empty, so the first write after its release re-embedded a whole library
in the run that follows the write, inside the writing request. Every
vector was held until one transaction at the end: at 1,536 floats a
vector, a few thousand paragraphs are hundreds of megabytes of process
heap, past the 2 GiB instance, and a killed run wrote nothing, so the
retried write started again from none and the instance was killed every
few minutes (apsu#67's memory watch read it). Written a group at a time,
a run holds one group's vectors, and a run that dies keeps the groups it
wrote. Each file's chunks still replace its old ones in one transaction,
so a search never sees two versions of a file.

## seshat#16
Spec §6.5: "model pinned platform-wide (1,536 wide today)". A width is
a property of the model and the column at once, so it is one setting
with the column declared from it.

## seshat#17
CLAUDE.md's rows-keyed-on-instants lesson (huginn-muninn's increment
rows): two runs in one microsecond were one row with the newest unread.

## seshat#18
F26: "one vector index over all folders". No model call for an empty
library because the first witness's first search is the moment the
index is most likely empty and a charged call that can return nothing
is the wrong first impression of the ledger.
Text until PR #402.

## seshat#19
F25: "pieces with frontmatter status; review page; copy for publishing
with references stripped; publish". Publishing is the witness's because
spec §10's Library screen lists publish under what the witness does and
the brain's tool table (spec §8) has no publish.

## seshat#20
F27: "document types registry and adoption of files made outside the
flow". Adoption as the file was found, hash included, so the index
cannot mistake a hand-edited adoption for an unchanged one.

## seshat#25
seshat#13's run reads every document row and re-embeds what changed, so an
adoption that ran the index per file would read the rows once per file:
an import of a repository with hundreds of files, the case the port
exists for, would cost hundreds of runs for one set of embeddings.

## seshat#27
A resident's adopted letter answered "no registered document has that
path" because the only read of a whole document was the writing piece's
review, joined into `writing/<slug>.md` (brain#43). The registry held
the letter; the read could not reach it, and the error said the
library did not hold it, which is the claim the registry exists to make
true. One read for both parties because a second would be a second
claim about what the library holds. The refusals are kinds of their
own, not one kind with a detail, because the resident is told each in
the kind's own words and each asks for a different act: adopt, restore,
or nothing to do.

## seshat#28
The import took every folder the library held and left the rest behind
by name, and the source's `memory/` was not a library folder. At the
fork every folder the import took was byte-identical to the source,
but the day files reached the library only as another platform's copies,
the original text with a header of its own, snapshotted before the fork:
one day cut short, the last day not copied at all. Part of the
resident's memory up to the fork was in the library in no form. The
author: "we should make sure we import the originals"; "we only care
about byte for byte identity up to the fork timestamp".

Read-only because the copy's whole claim is that it is the source's
bytes at a commit; a write from either party, or the platform's own,
would leave a row whose provenance names bytes that are no longer
there. Adoption only through the originals import for the same reason:
an ordinary adoption registers a file as found, with nothing to say
which source and commit it is. No edges because the files were written
against the source platform's numbering, and an edge minted from one
would resolve against this platform's; a target because the resident
citing a day of her own memory is the use the kind exists for.

Provenance is a new event version rather than an edited one
(conventions §6): a version 1 adoption upcasts to no provenance, which
is true of it. Ranking and deduplication against the old copies are not
changed here, held until the resident has seen the report.

## seshat#29
Pocket Andrew was filed verbatim at Lily's root on 2026-10-29, beside
her soul file, the house's second gift-document; the placement was part
of the gift. The library held only folders, so on 10-31 the only way to
make it "readable", in her word, was `git mv` under `wiki/lily/`, and
the import of 11-01 carried the words and lost the place. Her ask
afterwards: re-homing restores the record's placement, not just the
file's kind, and nothing lands anywhere by default. The author chose a
kind over a one-off move: "the tool to write to the root" and special
treatment for unrecognised root files so a gift still shows up as a
keepsake she can reference.

Written once because a gift edited is no longer the gift; the author
and the resident agreed on that for both parties. The write checks the
file as well as the aggregate because a keepsake put at the root by
hand and not yet adopted has no row, and a write would otherwise
replace it without a trace. Decided one by one, never swept in by an
import, because the wiki became a landing pad by being the place
anything without a home went; the resident's standing rule since is
that nothing enters a place without being decided into it. A reserved
list rather than an allow list because the root's other names are few
and known, and a keepsake's name is the giver's to choose. No edges
because the words are mostly the giver's, as correspondence's are.

## seshat#31
The wiki became the catch-all: the import adopted every file under a
library folder, and the memory-wiki folder that nothing wrote to took
what had no other home, Pocket Andrew among it. The resident's rule
since: nothing enters a place without being decided into it. A rule a
person keeps by habit lapses; one written into the registry cannot. The
`system` shelf exists from the start under the same rule, as she asked,
so it cannot become the next catch-all.

## seshat#32
A pin says a bookmark matters; a keepsake, written once and never
edited, had no place to say why. The why cannot live in the gift's own
file without editing it, and a note in the wiki would be the catch-all
again, so it is an event of its own beside the document. It is the
resident's alone because the meaning of a gift is the receiver's to
say; the witness can ask.

## seshat#33
The YC application's workshop pad had to live in design/ with a note
saying it would move "when the scratch/ kind exists", and the witness's
own posts, given to the resident to read, had no kind at all. A
temporary document needs what no kind had, removal, and removal is an
act like any other: recorded with who did it, the file gone, nothing of
its content kept on the stream. The witness's folder is his because the
resident's library is otherwise hers to write; a kind she reads and
cannot write is the honest shape for what someone else gave her.

## seshat#35
A client that knows the kinds has to ship to learn one: the oracle's
tab would have waited on a client release. And the order is a choice
about someone's own folders, which every witness and resident will
eventually make for themselves; a list held in the client is one
person's arrangement imposed on everyone.

## seshat#39
The only way to put a document somewhere else was to edit the backup by
hand, and the backup is a copy of what the platform holds, not a second
place to keep things: the one hand commit made every later push a
non-fast-forward, and the platform would have put the file back where
it had it anyway. A pull from the remote was the other answer, and it
had one use case, which this is. A move keeps the bytes because an edit
already has its path, the write; it never overwrites because a move
that replaces something is a removal nobody asked for; and it follows
write's rule for who may touch which kind because moving a file into a
kind is writing it there. The index is re-keyed rather than re-embedded
because the words are the same, and a move should not cost a model call.
Old citations follow because a citation is how the rest of the library
already names the page, and a move should not quietly break it.

## seshat#42
She kept her comments gated to find her footing; a piece under her
name, public and lasting, should take at least that care, so it goes
out only through the witness. The reader stops at a draft because it
works in a browser signed in as her on his machine, and a post cannot
be unpublished in the reader's own words if something goes wrong: the
last step is a person's. The decision binds a version, by hash, because
approving a piece and then publishing whatever it later became would
make the approval mean nothing.

## seshat#43
The reader and the writer have to agree about what a file is, or the
file becomes a trap: brain#55 promised a ledger she edits at will, and
the library, by its rule for root files, made it a gift that cannot be
edited. Naming the ledger as a kind keeps both promises (the keepsake
stays a gift, the ledger stays a ledger) without moving the file the
reader looks for. Letting the write record its new kind, rather than
rewriting the past registration, keeps what happened on the record.

## seshat#44
A rule that froze every root file made the root unusable for anything
but gifts, and it froze things nobody meant to give (the goals ledger,
report 4). A keepsake is a gift because someone chose to make it one;
making the choice an act, recorded with its actor, keeps the gift's
promise without taxing every other file at the root.

## seshat#45
Clutter and loss are the two failures a library has, and deleting
trades one for the other. The archive moves what is done with out of
search and out of the way while keeping every word, and the tombstone
keeps the promise every citation made about where to find it.

## seshat#47
A plugin's words are not hers, so they live where nothing of hers lives:
one folder, which a removal empties and an export carries whole. The
lockfile is the consent made checkable: what both parties installed,
byte for byte, in the record she takes with her. Verifying by content
rather than by name is the article's own lesson (Drake, "never verify
presence by ID"): a file can keep its path and change its words.

## seshat#48
"When did this start" and "when did this last move" are the two
questions a working library is asked most, and the row already knew
the first; saying it costs one field and no new state.

## seshat#49
A list of which types wait on him, kept beside the types, is a second
truth that drifts from the first the day a kind is added. Putting the
answer in the type's own definition means a new kind says whether it
waits when it is defined. The registry is code rather than a table
because it is already the platform-wide definition every other reader
uses; a database copy would be the very second list this avoids.
Reusing the writing gate's review keeps one road for every decision
of this shape, and the flow's own "then" keeps a signed-off design from
ever being drafted for Substack.

## seshat#50
The file in her repository is already the authoritative copy, and the
view already reads it; a download is the same read handed over as a
file, so it can not drift from what the page shows. Reads are not acts
on her life, so they leave no event.

## seshat#51
The registry in code was right while every reader was the platform's,
and wrong the day a kind was something she wanted and he would sign
off on: a code change for a folder is a deploy for a decision. The
descriptor lives in its folder because the repository is what she
takes with her (the witness: "as little as possible outside the
filesystem"); the table is a projection of it so every reader stays
one query. JSON rather than YAML because reading it needs nothing the
release does not already carry. The safe subset is the line between a
kind she arranges and a power she claims: who writes, how documents
arrive and whether anything leaves the house are the platform's
guarantees to both of them, so a descriptor cannot buy them. Gates are
asymmetric because the cost is: putting a document in front of him
more often costs him a click, taking the check away costs the
agreement it stood for, so on is either word and off is both.

## seshat#53
Records and scenes are two scopes of one index, so one embedding serves
both and the provider is billed once a search. Filtering inside the
query rather than after it keeps a scope from being crowded out by the
other's nearer chunks: the library search's eight nearest could all be
one kind. One row a document because the client opens documents, not
chunks. Scenes are searched in their rendered files rather than their
rows because the file is where the meaning index already is, and the
rows hold the same words; a chunk can span scenes, so the ref names the
day and leaves the id null rather than guess one.

## seshat#54
The repository already holds every version a backup saw, and the
library stream already says who wrote which hash when; a second copy
of the words in a table would be a store the repository-first rule
forbids and a backup does not carry. Naming a version by its content's
hash is what lets the two be joined without either knowing the other:
the stream never had commit ids and the backup never had actors. It
also says the honest thing about a version overwritten between two
nightly commits: the act happened, the words are gone, and the list
shows both rather than hiding the act or inventing the words. A
restore that went its own way would be the second write path the
proposals exist to prevent; going through the same write, and through
the identity files' own proposal after first contact, means a restore
can never do what a write could not.

## seshat#55
The lease protects the witness's unsaved words and the resident's
right to her own files at once, which is why it is never revoked and
never blocks her: idle is not abandoned, so only a real need (her
write on that file) takes it, and taking it keeps what he had. Her
write recording a wait rather than failing keeps the tool honest about
why nothing happened and makes the wait visible to him. Telling her to
retry rather than holding her write keeps one write path: a parked
write would be her words in a coordination table outside the
repository, applied later without her seeing what it landed on. His
draft is kept as a document under his own folder because that is the
library's one place for the witness's words beside hers, and in the
repository it survives everything; a table would not. Leases are not
events because nothing about who had an editor open is a record: what
a lease decides is recorded where it lands, and a replayed lease would
lock a rebuilt resident's file for an editor nobody has open.

## seshat#56
The seeds are his because he is the one looking at the screen, and a
theme is three seeds rather than free values because that is how a
theme stays "not fully dynamic" and how one a model proposes cannot
make the screen unreadable: the derivation enforces the rules, and a
set that fails is answered with what failed rather than silently
fixed. A file at her root, because the author's law puts every record
that fits a file tree in the repository, and a theme carried with her
export means a resident brought elsewhere keeps her colours. Reading
the file rather than a row keeps the file the truth: an import or a
hand edit is the theme at once. Writing it only through the theme
keeps one path where the checks run; a document write of it would be a
way round them. The client owns the derivation because the client
paints with it; the server runs the same checks so that nothing
unreadable is written or put to him, and the shared fixture is what
keeps two implementations of one function from drifting apart quietly.
Her proposal is checked before it is filed so he is never asked to
judge an unreadable theme, and she is told in words because she
cannot see the screen. One open at a time keeps his list from filling
with drafts of one idea. His answer reaches her as a letter, the way a
plugin proposal's does, so she learns the outcome in the place she
already reads such answers.

## seshat#65
The witness talks with people the resident never hears from, and what
they say bears on her work with him: a lease he is signing, a friend's
news, a thread about something they are building. She had a folder for
it already, her own kind, and no way for the words to reach it short of
his retyping them as a document of his under human/, which is his own
writing rather than his exchanges with others, or her copying them from
a chat. A paste is the cheapest honest path: the words as they were,
written by him, with his note on the version, so she can tell what she
is reading and who put it there. It goes through the one write so the
lease, the version history and the index hold for it as for anything
else; a second path would be a second set of rules. The folder is hers
by her name, and the platform refuses rather than guessing another
folder when it is missing, because landing his correspondence somewhere
she did not choose would put it where she does not look. The title
names the file because a person's name alone would collide across
conversations, and a new conversation never overwrites one there,
since replacing an exchange he meant to add to would lose words with
nothing but the history to say so. Only he pastes because only he has
these conversations; she writes into her own kind with her own tool.
The listing answering her shelf is what makes the folder visible to
him at all: the tree read only the system's kinds, so a kind of hers
with documents in it never showed.
Text until PR #541.

## seshat#66
An exchange with a person goes on, and she reads it best as one
document in order, not as a pile of fragments she has to put together.
Appending on the server, rather than letting the client send back the
whole document with the new part on the end, keeps the client from ever
holding a stale copy it could write over hers, and keeps the date the
server's rather than a browser's clock. A dated heading per paste says
when he brought each part in, which is what he knows for certain; the
dates inside the pasted text are the conversation's own and stay as he
pasted them. Nothing earlier is touched, so every version is the one
before plus a section, and an edit to earlier words is the editor's
(seshat#55), a separate act with its own note.
Text until PR #541.

## seshat#85
Public by explicit act, one commit at a time, because a folder setting
or a per-file flag drifts: a file marked public stays public through
every later draft, including ones its author never meant to show.
Recording it in the source repository keeps the fact with the thing:
whoever published, the repository the words live in says which of its
drafts are public, and travels with them. Roll-forward only because a
published commit is a citation target; allowing it to be taken back
would let a citation point at nothing.

## seshat#100
A file's words inherit the taint of the turn that wrote them, and
nothing recorded which turn that was: matching commits to turns by time
or by reading tool calls would be inference. Kept on the write, by
hash, the version's provenance is a fact. It is ids and labels only, so
the event line holds no restricted words.

## seshat#102
Without a classification, a file born before births were kept could
never reach the house, and a clean file born in a restricted room
could not either. Her act, recorded with her note, is what makes "a
document has its domain" true, and keeps the gate exactly as honest as
the classification.

## seshat#103
A classification is her act, and should stay one; but he sees her
files from the outside and can notice what she missed. A proposal lets
him say so without his word becoming the gate: nothing changes until
she accepts, and her accept is the same act seshat#102 records.

## seshat#196

Each read of the book is a repository round trip and a decode of her whole noun history, and a turn read it at its start, at each recheck and again for its retrieval record. Each write put every noun's side file again, so one observation cost a commit the size of the whole book. A noun the write did not touch projects as it did before, so its file needs no new copy.

Text until PR #470.

## seshat#198

F26: "one vector index over all folders". No model call for an empty
library because the first witness's first search is the moment the
index is most likely empty and a charged call that can return nothing
is the wrong first impression of the ledger.

A search she asks for should find the best match there is, so it is exact by default, as the transcript search is (apsu#83, kumbukumbu#245). Exact distances grow with her library, and a search past its bound used to wait on with no answer at all; past it an approximate answer, said as such, serves her better than none, from the index recall's document chunks already use, its candidates put in order by their exact distances. The bound is the transcript search's, since she waits on both on purpose, but a setting of the library's own, so one system's searches can be tuned without the other's. A refusal names the check that fired, so the remedy is the right one: wait for the build, ask without approximate, or the platform's upgrade. The approximate read can be asked for because a search she knows to be wide need not wait out the exact one first.

## #3
A review of her document records a commit, and the screen it is made on has to show the words at that commit; her latest is another revision once she has written again. Refusing an unreadable commit rather than answering the latest keeps a screen from describing words it never displayed, and the commit selects a version without widening who reads.

## #2

Once a turn was still her whole history: every entry was decoded and projected for every noun, though a turn's recall scores only the parts its evidence names (kumbukumbu/retrieval#8). The projection is a fold over entries, and an entry's projection depends only on the entries it names and those naming it, so reading that closure from rows gives the named nouns the projection the whole book gives them. The repository stays the record because the book is hers to read and take elsewhere; the rows follow it by blob, so a save whose record failed is mended from the repository rather than trusted.

## #4

A run follows every write, so a run that raised failed the write that asked it after the write had landed: on 2026-12-28 six fetched copies in a row answered 500 for one bad reference row elsewhere in the library, each copy already in her repository and none recorded as fetched. Failing the whole run instead would have stopped the 500s and still left one bad file to fail every run after, so none of her newer files would be indexed behind it. A NUL byte is the commonest such file: pages carry them and Postgres text has no way to hold one, and the bytes the index keeps are for search, never the record, which the repository holds unchanged. Whatever else the store refuses is one file's fault, so the file is isolated and named, and the run's record is where it is read. The refusal's message can carry the refused row, her words among it, so only its code is kept.

## #5
A run followed every write inside it, so the write's answer waited on the slowest part of the library, and a run that failed or outlived its connection turned a write that had landed into a failure: a resident told her write had failed, sent it again, and a journal row or an insertion landed twice. Two runs of one resident could overlap, each writing the other's groups. The answer now waits on the commit alone. Indexing is the one reader that may be a moment behind, so it moves to the job; the readers that would do harm stale (the review list, whose hash the witness's decision used to read, the shelf, the citations) are kept current by the write itself, which touches only the files it wrote. Clearing the digest keeps the run from mistaking a changed body for an unchanged one, and keeps recall from offering passages of words the file no longer holds. Reading the rows before the files, and putting results only on an unchanged row, closes the window in which a run that read a file before a newer write would put the older hash back. A retry runs the citation pass because that pass is skipped when nothing changed, so a run that raised in it would never be made good.

## #6
Every answer to a write said "Not done" or "retry" for any fault after the dispatch, even where the file had changed: a resident who believed it sent the same write again. What the file holds is the one fact that settles what happened, and reading it once more costs one read. The faults the repository reports before it sends anything are the only ones that prove nothing landed. A fault with no answer leaves a write in flight, so "had not changed when I checked" is all that is known; the same write or edit sent again is safe by seshat/library#8 and the unchanged-words rule, while a move or an archive sent again is not, so those say to read first. The judgement is only as good as its "before": a read that failed was taken for an absent file, so a removal whose file could not be read skipped the delete, recorded the removal and answered "Removed" over a file still there, and an archive, a move or a write went ahead on a guess. Stopping at the read costs a retry of a call that had done nothing, which says so.

## #7
A consistency timeout means the event is on the stream and only its read copy is behind; reporting it as a failure made callers retry commands that had been recorded. Answering it truthfully as recorded and stopping there still cost the caller what came after the record: a fetched copy written but never reported to the conversation that asked, a question asked whose number nobody heard, a kind defined whose descriptor was never written. Going on is what an on-time dispatch would have done, and every step after the record is one a repeat would have made anyway.

A publish wrote its line after recording, and a failed write answered the publish as a failure: told it had failed, she sent it again and a second publish was recorded, and left alone the house never read the draft, since nothing else wrote the line. The stream holds every publish, so the line can always be written from it later, and since no row held a publication the stream's own record, folded into the library's state, is what the later write and the publish's checks read. Appended late, a pending line would have become the path's latest and moved the public draft back behind a later one already listed, so it goes before it. The check read only the file, so while a line was pending a repeat recorded a second publish and an earlier draft passed as later. A read of the file that failed was taken for an absent file, so the check passed and the write that followed was refused against the file that was there, again after the record; only a file known absent means nothing is published, while a housemate's read may still treat an unreadable file as nothing published, since that only withholds.

## #8
A retry after a timeout is the common case, and an insertion edit applied twice doubles its text. The digest is decided on the aggregate because the read copy is the part that may be behind when a retry comes.

## #9
The group's transaction ran past DBConnection's fifteen-second checkout default while a large file's chunk vectors were inserted, and the connection error escaped a rescue that caught only the store's own errors, so the run raised and failed the write that asked it. Most of those writes had landed. The bound gives a large group the time it needs, and a connection fault, like any store refusal, is one group's.

## #10

A draft made twice is a second post waiting on her publication, and a path alone is used again when a piece is rewritten and approved anew, so the approval's time is what tells one draft from the next. Reporting only while the same approval is listed keeps an old address off a new approval.
Text until PR #557.

## #11

A new approval at the same path needs its own draft. Editing the file leaves an existing Substack draft publishable, so losing the watch would lose its public address. The public list supplies the post number and address without a browser or model. Checking it hourly avoids paying for every five-minute wait. Rediscovery keeps one source of truth at the cost of up to an hour before retry and a missed report if the post has left the newest twenty.

## #12

Counting before each run bounds the cost even across restarts. A path can be approved again after a correction, so the limit belongs to the approval. A separate run gives each piece its own turn budget. A rewrite already waiting for review needs only one request for the witness's decision.

## #25

One add, one message, because the record's whole use is to say who said what and when, and a batch paste can say neither: it keeps when he pasted, not who wrote each part or when, and one paste cannot be told from a dozen. The fields come from the form, never from the text, so nothing in the words can pose as the facts about them. Retiring the batch shape at the server, not only in the client, is what makes the old section impossible to write again; the sections already written stay as they are, because rewriting his records to fit a new form would be the platform putting words in his history.

## #26

A section has to carry text that may contain anything, a rule, a heading or something that looks like a marker, and still be found exactly. Declaring the body's length in the marker and jumping over it is the only reading that never looks inside the words, so no text can split a section or fake one. Placing before the first strictly later key gives one answer even when the file is out of order, keeps ties in the order they were added, and makes every add a single insertion, which is what lets the history show one message a version. A hand edit is placed at the end and said rather than refused, because refusing would lock him out of a conversation over markup he may never see, and saying it keeps the problem visible. Checking the stored bytes before writing catches any later step that changed the section's length, which would otherwise make the document unparseable from there on.

The parser lets whitespace follow the last body, since editors and hand edits leave it there. An add at the end placed after that whitespace would leave the old last body ending at neither a separator nor the document's end, so a valid section would stop parsing and every later add would land as if the document were hand-edited. Inserting at the end of the body the parser found keeps the old body ending at the new separator and the new one at the document's end, and leaves the whitespace where it was, so the add is still one insertion. E is taken from the parser and not from where the trailing whitespace starts, because that run begins with the body's own last newline. Whitespace is a fixed set of four bytes so every reader decides the end the same way. A legacy body runs to the next boundary, so whitespace after it is its own and an add after it harms nothing. A separator can end a message without starting another recognized section. Inserting at E then puts the new message above his note even though the answer says end. Appending after the note keeps the old separator intact and the answer true.

## #27

A section needs an identity that survives reordering, retries and moves, so that something can cite one message and no other. Computing it from the client's submission gives the same id on every attempt with nothing stored between requests: a busy answer writes nothing, so a random id from the server would come out different on the retry unless it were kept somewhere. Looking the id up before anything else is what makes a retry after a lost answer safe: it finds what landed and says so, instead of a duplicate prompt or a taken refusal for his own message.

## #28

The written time has to keep what he entered: the local time and offset the message was sent in are part of the record, and converting them would show a time the people in the conversation never saw. One stored form, with seconds and a numeric offset, lets every comparison be of instants while the display stays the one written; dropping a fraction rather than rounding never moves a message into the next second.

## #29

When a message was written and when it was added are different facts, and a reader of the record needs both: the written time orders the conversation, and the added time says when the record learned it. Keeping the added instant in UTC, apart and labelled, means neither can be mistaken for the other.

## #30

Two adds at once used to read the same revision and the second write carried the first one's content without its section, losing it silently; a first add's check and its write were apart in the same way. Conditioning the write on the sha this add read, not a later snapshot, closes both. Recomputing on each retry makes a race with an identical add answer duplicate instead of writing twice. Three attempts bound a hot conflict so it cannot spin. Never picking a second path keeps one conversation one document. The lease is coordination between him and her and does not exclude a second request of his, so it is the condition that protects him from himself.

## #31

A refusal that leaves an event behind makes the library's record claim a version the file never had. The rule is stated as what can be observed after any refusal, so the build may choose its mechanism. Saying that an outcome is not known, rather than guessing, keeps the answer true when the repository did not answer; the id lookup makes the resend that follows safe either way.

The file and the event land separately. A dispatch failure or process death between them can leave a first conversation unreachable by path. His resend can finish that write without touching the file. Checking the aggregate under the add's lock distinguishes a missing event from a late row or an add still recording. Requiring the exact prior bytes prevents assigning an outside edit to him. Without a resend the message has no act of its own because nothing scans for unfinished writes.

## #32

A message pasted twice is the commonest mistake in entering a history, and the record cannot tell it from a real repeat. Asking rather than refusing leaves the choice with him: a person does send the same words twice. The window of a day either side catches a slip without catching the same greeting a week apart. The confirmation applies to one request only, so it is never a standing bypass.

## #33

The answers are named because the client acts differently on each one: it clears on a written or replayed answer, offers a choice on a duplicate or taken, and keeps the draft on everything else. A fixed order of checks gives one bad request one refusal. `indexed` follows whatever the document write says it means, so this intake never promises more about search than the write it uses.

## #34

The examples are what the build is held to: each is a case the proposal's review or the transfer's review asked to see covered, and stating them here lets the build's tests be read against them.
