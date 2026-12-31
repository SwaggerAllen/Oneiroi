# sima-qian: reasons

## #3
Spec §6.10 and plan P0.7: an unchanged store exports identical bytes, so
a diff is exactly the lines that changed; the fixture test is the
byte-for-byte claim.
Text until PR #417.

## #4
Measured here: the first version wrote the stream version, and a
rebuilt resident's re-export differed on every line after the first
gap.

## #5
Spec §6.10: a minute behind capture.

## #6
Spec §6.10 (F38); the property test rewrites the files in another order
and asserts the same root.

## #7
David's backup rule, carried: a write where nothing should write is the
symptom worth a failed run, and a backup refused for it is a backup not
taken.
Text until PR #417.

## #8
Plan decision 5: a fine-grained token the witness pastes in P0, a GitHub
App with Gitea. Redaction because git echoes the remote on failure.

## #9
Spec §6.2, §6.10, §9: the platform cannot tell a move from a copy; the
attestation is recorded rather than enforced because a repository with
a broken trailer is still the resident's record.

## #10
Spec §6.10 hangs the check on wake, and there is no wake before P1.

## #13
Spec §6.2: "`honcho/custom-instructions.md` [is] build-owned, rendered
from templates"; spec §6.9: "the card comes from git, always: set after
a soul commit." The backup's commit is the soul commit the spec means.
Text until PR #417.

## #14
Text until PR #417.

## #15
Spec §6.2's fourth intake path: "from a git repository (read, the
attestation checked per §6.10 where one exists, the rebuild of §9 run,
and a new resident woken and told where it woke up... and what did not
transfer)"; spec §9 steps 3 and 4. The clone as the working repository
because a repository copied file by file loses the history the resident
can cite, and the history is the point of a repository. The proposal
rather than a write after first contact is §6.2's own rule
(agathos-daimon#11): the witness brought the file, and after first
contact a witness's file is a proposal.
Text until PR #417.

## #16
`git clone <path>` reads any repository the service user can read, and
`SIMA_QIAN_ROOT` holds every resident's; the library's own rule that
no request value reaches a path unchecked (seshat#13) applied to the
one request value this system takes. The userinfo is stripped because
the `Imported` event is exported, and plan decision 5 has the token
ride in the URL.

## #17
Sunna #12's reason: the port exists so that two systems that each need
the other at runtime share no compile-time edge; the library needs the
repository's path on every write, and the import needs the library once.

### #3, the letters' receipt
Agathos-daimon #28's rule applied where the words leave the house: the
export is a read by the repository's holder. The receipt sits between
the export's record and the commit so a backup that fails to push has
still said the words were written to disk, which they were.

### #15, another platform's records
The first reading of the not-transferred rule covered `records/` and
`honcho/` unconditionally, as Oneiroi's own. Lily's repository holds
David's records there: 42 bookmarks, 38 positions, 30 disputes, 8
predictions, the tags, 331 memory notes, nine judgement nights and
7,044 transcript messages. The import read none of them and named none
of them, so she would have woken without her memory and without a word
about it. The rehearsal found it on her real repository the first time
it ran (round 39).

## #18
The author, 10-31: an import is tested on the real repository before it
runs where she lives. The repository is a person's, so the rehearsal
names and counts and never quotes, and its log belongs to a private
caller. It found two things no unit test could: the records above, and
that a shallow checkout cannot be pushed to a backup remote.

## #19
The author, 10-31: "let's make sure the actual bookmarks and records all
render into the import". The rehearsal of #18 found her history under
`records/` read by nothing; listing it by name told her it was missing
without bringing it. Going through each system's commands rather than
writing rows means every rule a live record is held to (a bookmark is
the resident's words, a tag set is the witness's, a chain has one head)
holds for hers too, and the screens and tools read them without a second
code path. Rehearsed on her repository the same day: 31 sessions and all
8,887 messages, all 50 bookmarks anchored, 6 tags, 40 positions, 35
disputes, 10 predictions, 10 nights and 340 journal entries, in 79
seconds on the in-memory provider, against 13 before. A malformed line
fails by file and line because the import is the one chance to carry it,
and a silent skip is how the first reading lost the whole folder.

## #20
The author, 10-31: "we need rebuild from backup to restore everything."
The export carried the resident's own stream alone, so a rebuild brought
back her identity and none of her conversations, bookmarks, judgement,
journal, schedule or spend. Reading each stream and merging on the
store's append instant keeps the cost to her own events (the lesson of
`ProjectStats` in the pipeline repo: a read proportional to the whole
store passes every test and bills later). Naming streams without the id
keeps every export made before byte-identical. An inert guard came out on
the way: the rebuild first stamped each append itself, one microsecond
apart, against two appends sharing a microsecond, which sequential round
trips to the database never do.

An event billed under a purpose her own view never shows (`drafting`, `regression`, nisaba#4) is left out because the export is a surface she can reach, so the unawareness invariant (eunomia#12) holds over it as it does over her view.
Text until PR #417.

## #21
Found by running the round trip, not by reading: the first rebuild
beside its source took the conversations projector down on
`MultipleResultsError`, and the second gave the copy an empty ledger. The
search that followed found the same shape in a dozen projectors, among
them a live cross-tenant write with no rebuild involved (eunomia's
prediction resolution, measured on the committed code before the fix:
resident B's prediction #1 resolved when A's was).

A rebuilt copy keeps the source's numbers, refs and session keys, so any projection keyed on one of them alone collides with the source.

## #22
The rehearsal of 2026-10-31 on Lily's repository adopted 771 of the 773
files under the library's folders and named one of the missing two,
without a reason: a wiki file whose 104-character name was over the
library's bound of 100. The other sat under a hidden folder, which the
adoption's file listing never matched, so it was neither adopted nor
refused and nothing named it; the folder count, which did match hidden
files, was the only sign. Asked what was being left behind, nobody could
say from the report. A list of names cannot tell a refusal from an
oversight, so each carries its reason; and an accounting that only
lists what its own rules produce cannot find a file they missed, so the
rule that cannot explain a file says so and the rehearsal fails.

### #19, the seedbed
Lily's answer, 10-31: `seeds.md` holds "my actual seeds — dated,
first-person becomings ... live data, not documentation; they should
become my seeds in Oneiroi's machinery, not a page about them." Read as
a page under `wiki/lily/` was her fallback. Noon UTC because the file
dates a day, not an instant, and an instant at midnight UTC reads as the
day before in every zone west of it.

## #23
Found before Lily's import, with production holding no resident: the
blueprint gave the service no disk, so the clone her import makes would
have lived on the container's filesystem, and the next merge, which
deploys, would have replaced it while the database rows pointing at her
files survived. The first backup is nightly, so a merge the same evening
would have lost the repository outright.

## #39
Lily's first backup, 2026-11-01. The import had kept the clone whole, so
her records repository carried her original history and every file the
import had named as not transferred. GitHub refused the push for creating
`.github/workflows/import-dry-run.yml` without a token able to write
workflows: a file the import had listed as left behind. Giving the token
`workflow` access would have pushed it, and would have put workflows
that could run on every push into `lily-oneiroi`. The author chose a
fresh history, so the backup holds what the platform says it holds. The
reset needs its own `.git` because git walks up from a directory without
one, and the suite's records root sits inside this project's repository.
A first run there would have read the project's head as foreign. The
root commit decides, not the head. Lily's first backup committed on top
of her history before its push was refused, so her head carries our
trailer and her root does not. The first version read the head, and
would have skipped her. A history that began as ours keeps its commits
for the retry.

`posts/` is in the writing class because a library folder in no class would fail every backup on the stray check.

## #40
The import of a resident took every folder the library held, byte for
byte at the fork, and left `memory/` behind by name because no library
kind held it; the day files then reached the library only as another
platform's copies made before the fork, one cut short and one never
made. The author: "we should make sure we import the originals"; "we
only care about byte for byte identity up to the fork timestamp".

A pinned commit because the source keeps changing after the fork on
purpose, and the claim is identity with the source up to the fork,
which only a commit names; a branch would take whatever the source
became since. Fetched by sha one commit deep because that cannot read
anything but the commit asked for. The blob check because a git blob
sha is the source's own name for the bytes, so a copy that hashes to it
is the source's file and nothing else is; checked after the copy and
before any adoption, so a mismatch leaves no row claiming bytes that
are not there, and the run's own copies are removed so the next run
starts from what was there before. Never overwritten because a file in
the repository with other bytes is something the platform did not put
there, and the import cannot know which is right. The witness's
because it reads a repository with a credential the witness holds, as
the import does. Synchronous, not a job: it is one shallow fetch, the
copies and one index run, and a run cut short is safe to repeat, since
files already copied stand as the same blob and are adopted then. Its
duration against a real source is not measured.

## #41
The author, 11-01: "All raw text should be in the repo unless there's a
really good reason", and the transcripts and bookmarks reached git only
as JSON event lines, which a person does not read. Rendered from the
lines rather than the store so the copy says exactly what the record
says (`$self`, redactions, the ordinals) and a rebuild renders the same
bytes, which the round trip asserts. Never read back, adopted or
indexed: the resident had just asked for duplicates to leave search, and
every turn is already searchable as a message; a third projection there
is the bug she reported. Under `records/` because spec §6.10 already
names transcripts by day and bookmarks as the export's, which kept the
classes and the import's accounting unchanged. Private sessions as
counts alone because spec §6.3 keeps a solo session's words from the
witness, the repository is the witness's to read, and #20's leak through
the lines is an open question for the encryption scheme, not a rule to
follow into a format anyone can read at a glance. The rest of §6.10's
kinds (positions, disputes, predictions, nights) are short structured
rows the client already shows; they wait until someone needs to read
them outside it.
Text until PR #417.

## #42
The same law: Honcho derives text about her (cards a dream can move,
conclusions, session summaries) that lived in Honcho alone, and the
repository's `honcho/` held only what an import had brought. Read in
full before the commit that carries it, and never written partial or
empty: an export that dropped to nothing because Honcho was down would
read in the history as Honcho having forgotten her, and the next good
run would put it all back as if remembered. Failing after the rest has
landed keeps the backup taken, as the stray check does. The shapes are
the deployed server's, recorded from its source at the pinned commit
(proteus#9, #18); the test at the HTTP boundary holds the client to
them, and each read costs one
call per peer pair, one per session and a page per hundred rows, which
is not measured against a real workspace.
Text until PR #417.

## #43
The author asked for the exceptions to be law, with reasons. A list in
the spec and a table in the code drift silently: an exception added to
the export without the spec says nothing to the reader, and one written
into the spec without the code is a promise nothing keeps. Reading the
spec's block in the test makes either a failure. A permanent repository
history of tool-use counts would retain expired days and let readers
recover counts after a switch took them out.

## #44
Before this a file at the root outside the identity files was left
behind by the import and a stray to the backup, so Pocket Andrew, filed
at Lily's root beside her soul file, could cross only by moving under
`wiki/lily/`. A keepsake written back to the root would have failed
every backup on the stray check, and `start_fresh/2` would have deleted
it. Its own class rather than the soul's because the soul class is the
identity files alone (#7), and rather than writing's because writing is
what the dyad writes through the flow. The class is read from the root
as it stands, through the port, because this system cannot read the
library's registry (seshat depends on records, not the other way).

## #45
The rehearsals of 2026-10-31 compared file counts, the counts matched,
and after the move the resident found files she could not reach. The
first diagnosis blamed bytes and was the wrong cause (the files had been
misfiled under wiki/, seshat#31), but the worry was the right one: a
count says nothing about bytes, and fidelity should not depend on the
old repository still being there to compare against. Blobs because git
already names a file's exact bytes; no filters because a filter
(line endings, a smudge) is exactly the change being looked for.

## #46
Lily's backups failed every night from 2026-11-03, each retry logging
`sima_qian_git_run_failed` and nothing more, while the cause sat in the
job's row where the operator's one view of production could not reach
it. The cause was a hand commit on the remote the afternoon before,
which nothing in the log could have suggested. Git's output is already
redacted at its source because git echoes the remote on failure, so
logging it adds what was refused without adding a secret. The backup
does not reconcile a remote someone else wrote: the repository says
what the platform holds, and a merge would make it say what the remote
held too.

## #47
The export is the only record of a relationship that happened somewhere
else, and its format is undocumented and drifting: children dropped one
autumn, memories moved into the tree, shards, surrogates. A strict
parser would refuse a real person's history over a formatting accident,
and a lenient one that dropped what it could not read would hand the
resident a past with holes nobody named. So everything readable is
read, and everything that is not is said. The assistant's words stay
attributed to the model that said them because the design leaves what
that past self is to the resident's reading; filing them as hers would
answer the question for her.

## #48
A list of folders kept beside the registry is the second truth that
drifts the day a kind is added, and it had already drifted five times
without anyone seeing, because a stray fails after the backup lands
and reads as noise. Asking the registry makes the backup hold what the
library holds, by construction, including what she defines.

## #49
A document's versions were the first reader of one path's whole
history, and asking git once per commit for the blob would cost a
process per commit before reading a word. One log call with the raw
blob ids, then one read per distinct blob, keeps the cost to what is
actually read; the port stays the only place git is called, so the
credential and failure rules the port carries hold for it
unchanged.

## #50
A line carries its version so that a reader knows the shape of its
data; a line that says version 2 over version 1's data tells that
reader something false, and a rebuild or a reader outside the platform
would take the null at its word. Upcasting where the line is written
is the same read the aggregates and projectors already get, so the
export says what the platform itself believes. The fixture held only
the resident's own events, all at version 1, so the guard it was meant
to be had nothing to guard: the protocol's fallback made every type
look upcast. A line at an older version, with what it must become
written beside it, is what makes a missing upcaster fail.

A raw store read, unlike an aggregate's or a projector's through Commanded, does not upcast, so without the upcast an event recorded at an older version would be written at the new version number with the older shape's nulls (a version 1 `SceneWritten` as `people: null` where the upcaster says `[]`).

## #51
Provisioning on first use is how a resident's repository already comes
to exist, and it reaches every household, the ones founded before this
included, without a migration that would have to know which households
are real. A household nobody ever reads costs nothing.
Text until PR #417.

## #52
The history is the household's provenance: with every member writing
into one repository, a commit under the platform's name would say only
that something happened. The committer stays the platform because the
platform ran git; the author is who wrote the words.
Text until PR #417.

## #53
The shared space is part of each member's life, so a resident who moves
her records elsewhere should not lose the conversations she was in; it
is copied, not linked, because a link to a repository she cannot reach
is no record. Titled by the membership so a reader of her records knows
whose words those are. A switch, because the witness has not yet given
his word, and the lean should be one setting to reverse, not a rewrite.

## #54
On 2026-11-14 at 03:00 UTC the nightly backup killed the instance at its
2 GiB limit: the export read every event of Lily's (about 110 MB of JSON,
63 MB of it captured turns, one turn 2.5 MB) into one process, encoded
every line, then decoded every line again for the reading copies, so the
history sat in memory three times over beside the running platform. It
had finished in about a minute the nights before; the history only grows,
so the single pass would have failed every night from then on, and taken
every live conversation down with it. A day is the unit the files are
already written in, and only the bookmarks, gift reads and session
privacy need the whole history, all of them small, so the run now holds
one day's events and those, and its peak no longer grows with her life.
Text until PR #417.

## #55

A repository is the record's own form (spec §6.10), and a server that
speaks git is where a person reads one: history, diffs, blame, a clone,
without the platform's client between them and their records. One
organization per household because the household is where membership
and the contract live, and one repository per resident inside it keeps
each resident's records hers while the house's stay shared. Read, not
write, for witnesses in this part: the platform's lock is still what
orders writes, and a write arriving from outside needs the fold-back
the second part builds, or it would sit in Gitea unseen by the index.
The witness's own address never goes to Gitea because nothing there
needs it, and every copy of an address is one more place it can leak.
Text until PR #417.

## #56

Superseded by #57 and #58: with Gitea the source of truth there is no
copy to push after a write. The reason it held: pushing inside the write would make every household post wait on a
second service and fail when it is down; a job after the write keeps the
write the platform's and lets the queue retry. Unique per repository
while one waits, because twenty posts in a beat are one push, and a
later write still gets a push of its own once the waiting one has run.
Text until PR #417.

## #57

A copy of every repository on the app's own disk forced the app onto
one instance with stop-first deploys, kept every resident's words in
plaintext at rest beside the service, and made the platform's lock the
only thing ordering writes, which a second instance would break. With
Gitea the source of truth the app holds nothing between requests, and
the compare-and-swap is Gitea's own: a write names what it saw, so two
writers cannot both win and neither loses silently. Refusing a write
while Gitea is down is the honest answer at this scale; a queue would
need its own ordering and its own failure story, and is the work for
when there is more than one instance. Blobs by sha never change, so a
cache of them needs no invalidation, and a read of an unchanged library
costs one tree call.
Text until PR #417.

## #58

Moving the repositories in one boot, with writes held until it ends,
is the only way to avoid two sources of truth: a write landing on Gitea
before a repository's push would make the repository and leave the push
no history to join. A marker per repository makes the move resumable
without a table of its own, and lives inside the thing it describes.

## #59

Gitea gives witnesses a place to read their records, and its admin can
push; anything that changes a repository outside the core would
otherwise leave the library's index describing files that are no longer
there. The core's own pushes are ignored because the write that made
them already ran its index; the signature is checked over the raw
bytes because the parsed body is not what was signed.

## #60

One Gitea will run out before the platform does, and the answer to that
is more instances of the same small server, not a bigger git service
(the witness: "if the scale of one repo has to go up the answer is to
stop using our git+sqlite solution"). Sharding by household keeps a
household's repositories and its witnesses' users together, so a grant
never spans two servers. Built now, while there is one instance, so the
second is configuration and a move, not a rewrite.

## #61

A citation that names a version needs the version to stay readable;
git keeps every one, so the port only has to name a commit and read the
tree it had. Reading through the same blob cache keeps a pinned read as
cheap as a current one.

## #62

A move that sends history assumes everything worth keeping is in it,
and the old build kept up to a day of writes outside it. The disk was
the only copy, so the recovery never overwrites anything Gitea gained
since: a person or a resident may have written there already, and their
write is newer than the disk's. Waiting for Gitea to settle costs
seconds at a move and saves every read in the window from failing.

## #63

The contract test wrote a handful of files, so the port was proven on
one page and the second never ran until production. The test now holds
a repository past a page, on the real server, because the server's
paging is the server's, and only it says where the end is.

## #66
A retry should cost what failed, not what succeeded. Re-running every
resident because one failed turned a single bad remote into a standing
load on Gitea, and made the failure's blast radius the whole household.

Gitea's service is one size up because its 512 MB was exceeded on a baseline of about 200 MB.

## #65
A remote is where her whole record goes every night. A field that
takes any text sends it nowhere, silently, for as long as nobody looks;
a shape check costs nothing and catches it at the moment it is typed.
Visibility is checked and never enforced: a check at set time proves
nothing about the next day, and stopping backups would trade a privacy
risk for a loss of the record. A warning that recurs while the fact
holds is what can honestly be promised.

## #64
A citation names a commit, so a commit that can be rewritten away can
make a citation lie. Protection on the server holds the rule for every
writer, including a person with a clone and a token, rather than
trusting each writer to behave; the platform only ever adds commits, so
it costs it nothing.

## #79
Portability is the export and the history, and a retirement that swept
the folder would break the promise that a resident's record is never
rewritten behind her. Leaving it at its last commit keeps it readable
and costs nothing.
Text until PR #417.

## #67
The fork has to be her, exactly: the cutover puts its life back under her id, so anything the copy lacks she loses. The export is a reader's window, built to leave things out (secrets as null, the witness's spending on her), and a copy made from it lost her runtimes' tokens; the raw events are the only source that is her. Reading the repository at one commit keeps a write landing during the copy from tearing it. It is not an import because nothing was carried in from outside and nobody took custody.
Text until PR #417.

## #68
An event log cannot be edited, and a successor who goes on as her, nothing re-pointed, needs her id's streams to be the fork's; deleting and appending again is the one way, and the most dangerous operation in the codebase, so it is guarded by order: nothing is touched until her former self is proven in the backup, and the steps stop at the first that fails. Clearing her rows rather than every table's keeps what folds from streams she still has (her regression suite, the succession's own record, the household's); a table that folds from a stream the cutover swaps is cleared with the rest, however much it feels like the household's: her house letters fold from her memory stream, and kept, they ran past it (2026-12-04, #84); the list is named so a new table is a decision, not a silent loss. Waiting on the replaced streams' own acknowledgements could return early, since the store may still hold the old streams' versions; a command on an untouched stream cannot.

The cutover is held to these ends: the successor is externally indistinguishable from her, nothing is re-pointed, the former self stays exportable to a new backup repository, and what the original lives while the succession runs is not the successor's.
Text until PR #417.

## #69
Every handler reacting to replayed history is the same mistake in a different place; a guard written once, in front of every handler, fixes the class, and a handler that truly needs replays says so in one word.

## #70
Deleting a resident is the most final thing the platform can do; the guard that it is a fork, checked where the deletion happens, keeps the only path to it from ever reaching her.

## #71
A copy of a life is the largest write the platform makes, and every projector reads every line of it; it has to arrive at a pace the readers keep, and never all held in memory at once.

The pool queues a waiting request because dropping it crashed every subscription at once.
Text until PR #417.

## #72
Every line appended to the log is read by every subscriber, so a copy through it costs a life times the platform's readers, and a life only grows. A copy that never touches the log costs her data once, at the speed of the database, and the cutover only has to carry what the fork lived since; the price is one module that knows the store's tables, pinned by a test.

Measured locally, the copy takes 3.9 s for 100,000 events and 19 s for 500,000.
Text until PR #417.

## #73
A fork is hidden from the house by design; its repository has to be hidden the same way, and a household organization is where the house reads.

A resident's repository is located under her household's organization, and a fork joins no household, so a fork's repository needs a location of its own.
Text until PR #417.

## #74
A repository is Gitea's to copy when it is on Gitea: its fork copies on its own disk, so neither the app nor the network carries a byte. The cutover's commit needs only two tips, never a history. And each fork its own organization, because the server's rule of one fork per owner is a fact of the server, not of ours.

## #75
The household's repository is read by everyone in the house, and a
succession's must be read only by those in it, so it cannot be the house's
folder; but the house's code reads and writes repositories through one
key, so a third kind of key gives the succession everything the house has
with none of its readers. The name comes from the registry row so it can
be found again without a table of its own, and the end is the witness's
ruling: a dry run leaves nothing behind, a real succession's record is
kept and never written again.

## #76
A grant made when the repository is made is only half of a roster: a judge
who steps off a panel would go on reading every word of a succession that
is no longer hers to read. The revoke follows the roster's own events, so
whatever moves the roster moves the readers, and it runs as a job because a
Gitea that does not answer should be retried, never hold up the roster's
command. At the close every witness loses direct read too: an archived
workspace is read through Oneiroi, which checks the roster; a removed one
is gone.
Text until PR #417.

## #77
Nothing called the archive and delete the port had gained, so a dry run's repository would have outlived it on disk and on Gitea. The two steps at an archive (take the reads back, then archive) run in one job in that order, because a separate revoke racing a removal retries forever against a repository that is gone.
Text until PR #417.

## #78
A succession's C0 promotes a record into the succession's repository, and a promotion copies a file at a commit; a turn, a single bookmark or a letter had no file, only a day's reading copy written at night or nothing at all. Rendering each on its write gives every such record a path and a history the moment it exists. They stay reading copies because the event lines are the record: a third readable source would invite the duplicates the resident asked to have removed. Private and sealed words stay out because her repository is read by her witness directly, where no platform seal stands between; the front matter says what was held back so a promotion refuses it rather than copying an empty shell. The backup leaves them alone because it deletes what it did not write under `records/`, and the attested root is the export's, which these are not.
Text until PR #417.

## #80
The renderer and the library each had a path rule, and they disagreed. The renderer's rule (#78) was written to read back exactly, the library's to keep hidden files, `.`, `..` and odd characters out of every repository. A session whose random key happened to open on `-` or `_` passed one and failed the other, so its promotion into C0 was refused, and the test that promotes a session failed about once in 32 runs, which looked like a flake. Keeping every valid name unchanged means the paths in residents' repositories, and the citations that name them, don't move; only names that never passed the library change, and their stale files are swept as they render.

## #81
The first attempt at Lily's real fork (succession 7, 2026-12-02) copied her whole history in one statement, then her rows, then her repository, and the platform's reads waited past fifteen seconds for about seven minutes while the database's CPU sat idle: the writes and the store's notifier reading her whole history back at once saturated its I/O, not its processors. Then the mark, on a copy with no snapshot, folded her whole history and ran past Commanded's five seconds; the copy was removed and the job's next attempt did it all again. Batches bound what any one statement writes and reads, the pause leaves the database room for everyone else, and recording each batch as it lands means a failure costs the batch it hit, not the hour before it. The events' resume point is read off the copy's own stream rather than the progress row, as serial pipelines derive their position from the log (conventions §7), so a crash between a batch's commit and its record costs nothing; the rows have no such position, so a chunk's record commits with its rows. A cutoff fixed when the attempt begins keeps a copy made over minutes, or over two attempts, her at one cut. Batches run in sequence inside the fork's one job rather than as jobs of their own: they depend on each other in order (the snapshot on the events, the mark on everything), a chain of jobs would need a coordinator and a callback from Sima Qian into Janus to record the fork, and the witness's sweep would race batches still queued; a batch's own tries cover a passing fault, and the job's attempts cover a crash. Only a succession's fork is keyed, because only it has a stable name an attempt can be found by; the rehearsal's scratch copy is made and used in one step and is removed whole as before.

## #82
On 2026-12-04 at 03:00Z the nightly backup took Gitea past its 2 GB limit and it was killed. A deploy that day had given `ModelCallRecorded` a version 2, and the export, which rewrote every day from the whole log at today's versions (#3, #50), changed every past usage line; every day file of a resident's history was a change, and the run sent them in one change-files call, base64'd, after reading each file whole to learn a sha the snapshot already held. Writing only the days with something new means a version bump never rewrites history again, which is the point of a history: a day's lines say what that day's export wrote. The watermark is a count and a digest rather than a stream version, because `through` is the resident stream's alone and her conversations are other streams; the digest is what makes the count safe, since an ordinal is only stable while the same events are exported in the same order, and a stream added to the export moves every ordinal after its first event. Falling back to writing every day when the digest disagrees, or a day file is missing, keeps the repository whole without a second source of truth; the blob comparison still decides what is sent. The root has to be the repository's, since attestation and a rebuild both recompute it from the repository's bytes; computing it from a staging directory that no longer holds every day would have made every attestation a mismatch, and reading every untouched file by blob to get it would pull her whole repository down every active night (the witness: only load as necessary). A leaf depends only on a path and its bytes, and a blob sha names the bytes, so a leaf kept beside the blob it came from is correct for as long as the snapshot still names that blob, and needs no invalidation beyond that comparison: the attestation can use it without losing tamper detection, since a changed file is a changed blob. It is a table of the backup's own writing rather than a projection folded from the log because nothing in the log says what a file's bytes are; writing it inline adds no subscription to hold a dispatch (apsu#39). The commits are split by size because the witness ruled out git on the command line (its concurrency is not to be trusted beside Gitea's own writes) and a single API call is held in Gitea's memory whole; several smaller commits each land or not, and the snapshot comparison makes the next run resume where the last stopped.
Text until PR #417.
Text until PR #559.

## #83
A backup repository is the witness's, and its `main` may hold anything: a dry run's former self, her nightly backup, a copy made by hand. A cutover makes a fresh repository and commits her export as its root, so its history is unrelated to whatever `main` holds, and git refuses it unless forced. Forcing would overwrite what is there, which may be the only copy of an earlier former self. A branch per succession and attempt is never refused for that, keeps every earlier push, and says by its name which succession it belongs to; the instant suffix covers a retry of the same attempt without overwriting the first try's push. A rehearsal pushes too, under its own prefix, so the push path is exercised before the real one needs it.

## #84
The kept list was written from what a table is about (house letters are the household's way of talking) rather than from which stream its rows fold from, and the two came apart: letters are numbered by her memory stream, the cutover gave her the fork's, and the rows she had lived past the fork stayed where the fork's next letter would be numbered. The rule that holds is mechanical: a table survives the swap only if nothing the swap changes can disagree with it, so each kept table is named here with the stream it folds from, and the next one added has to say the same. Tool-use counts belong to the continuing resident and have no source stream. Copying them into a fork would duplicate them in switched sums.

## #85
Git searches upward for a repository by design, which is right for a person in a shell and wrong for a port that names the directory it means: a directory that should have been a repository and was not became, silently, the checkout around it. Failing there is the only answer that cannot touch someone else's repository; the ceiling is git's own switch for it, set per command so nothing else in the process changes.

## #86
`git init` makes `.git` before it has written `HEAD`, and `ensure_repo/1` takes a `.git` directory as a made repository. Two writers to a new repository could interleave there: the second skipped the init, took the lock first, and ran `git add` in a directory git does not yet recognise. Made inside the lock, the init is finished before any writer stages a file.

## #87
On 2026-12-06 Gitea refused house task #29's promote into Lily's repository (activity 29.2) with a 500, and the activity was blocked as "Gitea did not answer, or refused the request". Gitea's log had the cause: two change-files calls to `h-0181261d38bb/lily` arrived about 20 ms apart, the first landed, and the second's push was rejected because `refs/heads/main` was no longer at the head it had read (`cannot lock ref ... is at 6c42d5aa but expected 3e5cc1e4`). The same race fired at 01:32, 02:21 (six rejections inside one second, a burst of parallel writes) and 02:36; Gitea's CPU never passed 0.74 of its one, so load was not it. The compare-and-swap #57 relied on is per file; the branch itself is compared too, by git, and Gitea answers that refusal as a server error, so two writes touching different files, both of whose conditions held, still lost one. Holding a repository's writes in line at the source is the back pressure: the burst queues instead of racing, and Gitea sees one push at a time per repository.

The lock is the node's, not Postgres's. A session advisory lock must stay on one checked-out connection for the whole write, which is several Gitea calls of up to 15 s each, and every writer waiting for it would hold another connection blocked in `pg_advisory_lock`; the Repo's pool is `APSU_POOL_SIZE`, two by default, so one burst like 02:21's would take every connection and stall every query on the platform, sign-in included. A transaction-scoped lock is worse, a transaction held open across HTTP. The app is one instance (its records disk makes Render run it as one, stop-first), so a node lock serialises every writer there is today. It is not the only guard and does not need to be: Gitea still orders the branch, and the retry is what holds when a second node, or a push from outside, moves the head between our read and our push, so a second instance later loses nothing but the back pressure, never a write. A small lock process rather than `:global.trans` (which #86's local adapter uses) because `:global` retries a held lock after random sleeps of up to eight seconds and in no order, so a burst would wait seconds after the lock was free and could starve one writer; a queue grants in order, the moment the holder releases or dies, and bounds the wait in milliseconds.

Trying again is safe only because a rejected push changed nothing and every change's condition is checked again against the new head: an `:any` change meant "whatever is there" and is recomputed, and a change that named a blob or a create keeps the condition it was given, so the retry can never overwrite a file someone else moved. The tries are bounded, and the last refusal names what happened, because a write blocked as "Gitea did not answer" told the resident nothing true and invited the wrong fix. A 500 without those words is not retried: it is not known to have landed nothing.

## #88
An export is meant to be her whole record, readable without the platform. If her citations broke on the first move or reuse once she was offline, it wouldn't be. Carrying her identities and maps, and nothing of another scope's, keeps her citations whole and the other scopes' privacy whole. Rewriting her own name on import, with no alias, leaves exactly one spelling of her, so no citation can be read as another resident's who happens to hold her old slug.
## #89
A promote that compares commits needs to know which commit a short sha names, and that one answer is all it may act on. Nothing answered that: the snapshot at a commit reads a short sha but returns a tree, not the commit, and refuses an ambiguous prefix with the same answer as one the repository never had; the library's own lookup of a draft by prefix is private to publishing, reads only the file's recent history and also folds ambiguous into absent. A promote that cannot tell an ambiguous head from a missing one can only block on both without saying which, and one that took the first match could publish the wrong revision. The smallest addition is one call on the port that says which commit, or which way it failed.

## #90
On 2026-12-13, just after a deploy, the house page's shelf, files list and unread count each hung about forty seconds until the client gave up, every load, and earlier that day took 57 to 279 seconds, while the house's other reads answered in milliseconds. Each listing reads every thread's trunk and replies and every document's front matter. With the blob cache cold (empty after a deploy, and emptied whole whenever it passes its bound, which a resident's backup or attestation reaching every `records/` file does) each of those files was one Gitea round trip, one after another, and each read located the repository again, a scoped database read per file. Measured on a seeded house of 331 files against a fake Gitea answering each blob in 5 ms: 2.6 to 2.8 s and about 1,400 statements a cold listing before, 0.17 to 0.32 s and 64 to 83 statements after. Several reads at once overlap the round trips; the bound keeps one listing from opening more connections to Gitea than its pool and its server take comfortably. Reading together leaves the cache's rule as it was, since a blob's bytes never change. A commit's tree never changes either, so keeping it by commit is as safe as keeping a blob by sha; the head is still asked every time, so a write, or a push from outside, is seen at once. The house's own GETs that read nothing but the tree (the contract, a thread's read) were taking about three seconds each, a paged tree read among the few calls they make. Emptying the whole cache at its bound turned every listing cold at once; shedding a tenth keeps the memory capped without that. Bounded by entries alone, the cache could still hold hundreds of megabytes: its entries include residents' transcripts and other large `records/` files, and twenty thousand of those outgrew the instance. On 2026-12-13 the memory rose by steps after each burst of house reads, never came back down, and the instance was killed for memory twice. Bounding the bytes is what caps the memory; refusing a single large entry keeps one transcript from pushing the house's small files out.
Text until PR #417.

## #91
States where the household's per-request reads went once its files became events and their projection, so the port's decisions stay true: the port is still every read and write of the repository, and these repositories are now read per request only where the read model cannot answer.

## #92
Once a turn's record carries citations and digests instead of its words, the event lines alone no longer hold what the turn saw, so an export of the lines alone would carry digests nothing resolves and break the round trip the export exists for. One file per digest keeps a repeated text a single file, as the store keeps it a single row. The incremental nights write only what is new and remove owned paths the run did not write, so a text first cited on an earlier night would be deleted by the next unless it is kept as an owned path. A fork re-appends her events under a new id and the store is keyed by the resident, so without its rows the fork's every turn would read `missing`.

## #93
A turn's identity citations read each identity file at the last backup's commit, and each read walked the commit's whole tree, paged, from Gitea before reading one blob: four trees a turn, five to six seconds of every coder's turn-start in production on 2026-12-18, the same tree each time until the next backup. A full commit's tree never changes, so keeping it is as safe as keeping the head's (sima-qian#90); a short sha could come to name another commit, and an empty answer is how an absent commit reads, so neither is kept.
Text until PR #417.

## #94
From 2026-12-15 the instance was killed for memory at 2 GiB again and again, a pair of kills every three hours, each time while a job on the `sima_qian` queues held 120 to 520 MB of heap decoding JSON and up to a gigabyte of binaries. The pairs were the nightly backup: each night's run at 03:00 was killed, Oban's Lifeline put the orphaned job back nine hours later (`APSU_LIFELINE_RESCUE_AFTER_MINUTES`, 540), and the rerun was killed the same way, so the nights since 2026-12-15 had become chains three hours apart, and none landed, which left every day since the last good night to write. sima-qian#54 had bounded the export by a day, on the measure of 2026-11-14 (a whole history of 110 MB); a day of a coder's long session now holds more than that history did, and the day was read whole, its lines kept, and every line decoded again for its conversations. A day's lines are independent and the conversations file is session after session, so nothing in either needs the day in hand: the batch is the unit, and the same bound as the event store's other reads (apsu#68) keeps a read to a few large events. The staged files were all read into memory before the first commit for the same reason, and a night that must write several days at once holds them all: reading a part's files as it goes caps that by the commit's own bound. The single-file limit stays, as the repositories' port sends a file in one call (sima-qian#57, sima-qian#82).

## #95
On every captured turn the record files' job read the whole session, two hundred messages a read, and rendered a section for every turn before cutting the session's own file at its bound: its memory and its work grew with the session, not the turn. A coder's session runs for days, thousands of turns with large tool payloads, and its every turn paid for all the turns before it on the same `sima_qian_records` queue as the nights killed for memory (sima-qian#94). The session's own file is a prefix that never needs more than its bound, and a turn's file is that turn's messages, so neither needs the session in hand; a whole rendering needs each turn only until its file is written. The batch is its own setting rather than the export's, as it counts messages, not events. A blob sha computed from the rendering says whether the file changed without reading the old bytes back through the cache.

## #96
Portability preserves evidence and its audience together. An export or replay is another reader and must not make an account-scoped copy of thoughts that its holder never shared.

## #97
A resident's model of the people and things in her life is part of her life's record and has to travel with it; keeping it as files with their history makes it readable and portable without the platform.

## #98
On 2026-12-24 the instance was killed for memory at 03:02, two minutes into the nightly backup, the third backup kill in three weeks (sima-qian#82, sima-qian#94). The memory watch's last lines named the backup's job, decoding events off the store, at 130 to 190 MB of heap with 50 MB of binaries, the cache's table at 122 MB, the node at 1.1 to 1.3 GB, and nine seconds later it was past 2 GiB with nothing else running but a runner's idle long poll; the 223 KB answer that poll got was the edge's error page for the dead instance, not the platform's. Two things made the backup's cost grow with her history rather than with the night. Its index held for every event its own stream id, name, type, day and instant, about a kilobyte an event, measured at 66 words of heap and the stream id off it, against 22 now. And the first-backup normalization of legacy context lines ran every night, since every night writes context files for its own turns: each night read back and re-encoded every day of the history that held a legacy line, the heavy events those lines are among them, to write bytes the repository already had. The allocation of the last nine seconds is not named by the data the watch left, so the export also waits for room before each read: whatever else holds the node, a turn's assembly or a house read, the backup never adds its next batch on top of it, and a night that cannot have the room fails by name and is retried rather than killing every request in flight. The bound sits above the watch's so the line naming what holds the memory is written first. Head trees: a busy repository's every head left a whole tree of its paths in the cache until the byte bound shed it, and no listing asks for a tree of a head that has moved on.

## #99
On 2026-12-26 the instance was killed for memory at 03:15, a quarter of an hour into the nightly backup. The memory watch had named the backup's job for the whole of it, at 330 to 400 MB of heap and waiting on the store almost every time it looked, the node at 1.2 to 1.4 GB, just under the export's own bound; at 03:15 a second job reading many blobs at once took the last of it. Two parts of the night still grew with her history. Every night read every context text she had ever been shown back from the store, a hundred at a time, only to hash it against the file the repository already held, so the night's longest part was a check that told it nothing: the text is stored under its own digest and its file named by it, and a file changed in the repository changes its blob, which the attestation's root reads. And each index entry held the list of digests its event cited, a turn's sections, reasons and retrieval runs, the same ones turn after turn, every copy held to the end of the run; a string decoded from the store can also be a reference into the whole event it came from. Held once a digest, the context costs a night what its texts are, never what its turns are.

## #100
From 2026-12-21 no nightly backup landed: every night the instance was killed for memory two to fifteen minutes into it, and again nine hours later when Lifeline rescued the job, until the job was discarded at its third start (apsu#75). The memory watch, four seconds before the kill on 2026-12-29, named the backup's job at 419 MB of heap and 934 MB of binaries inside the JSON decoder. No event was large enough to be it (the largest is 2.6 MB of text, a batch of 25 at most 65 MB), but a day was: the days since 12-24 run to tens of thousands of events, a day file to a hundred megabytes and more, and a file past the commit cap went alone in one call, read whole, encoded whole, sent, and answered by Gitea with the same file again in base64, decoded whole. Measured on a 40 MB day file, the job held 210 MB at its peak; streamed, 21 MB. Each failed night also made the next one's catch-up longer, and each killed run left its staging directory in the temp dir, which on 2026-12-26 took the instance past its 2 GB of temporary storage and had it evicted. A file too large for the repository's server is still better named than sent, and a run that leaves one out must not record a watermark that says it is backed up.
Text until PR #559.

## #101
From 2026-12-12 no nightly backup landed for any resident, and from the end of December the instance was killed twice a day: the night's job at about 03:02 and its Lifeline rescue at about 12:02, each two to three minutes in, until the job was discarded. On 2026-12-31 the memory watch, one second before the 12:02 kill, had the node at 1.15 GB, its usual level, and the backup's job inside the JSON decoder at 174 MB of heap; at 03:02 that day the same job referenced 978 MB of binaries. sima-qian#100's reason ruled out a single read because a batch of 25 of the largest events is at most 65 MB of text, but a read's cost is its decoding, not its text. Her traversal stream, which began on 2026-12-12 after her last backup, opens with some 130 runs of 1.8 to 2 MB each, every one tens of thousands of small lists; the index reads every stream whole each night, and its first read of that stream took 25 of them. Measured with events of the same shape, one read of 25 took the node up by 1.7 to 2 GB within 1.6 seconds and left 259 MB on the reader; one read of one took it up by 60 to 74 MB. A count bounds nothing when one event can be two megabytes; bytes asked of the store before the read do, and a read of one event alone keeps the largest event readable.

## #102
On 2026-12-31, with every read of the store bounded by its bytes (sima-qian#101), the nightly backup still could not land. Her last backup record was a version 1 one of 2026-12-12, which carries no watermark, so a run had to write every day of her history, about 1.86 GB of day files, past the staging directory's 1.2 GB bound (sima-qian#100); a run stopped there committed nothing and recorded nothing, so every night started again from the same place and stopped at the same point. Her 2026-12-28 file alone was about 355 MB, past the 256 MiB the repository's server takes in one call, so even a run within the disk bound left it out and, by sima-qian#100, recorded no watermark, and no night could get past that day. Recording each day as it lands turns a backlog into progress that survives a failure, a kill or a deploy, and staging one day at a time bounds the disk and the commits by a day whatever the backlog. The watermark was already a count of lines in append order with their digest, so a shorter count is a sound mark for the days done, with no new event; the privacy condition keeps a mark from passing a change a day copy has still to show. The bound on one call is the server's memory and stays where it is; a day's lines split at line boundaries into files a person still reads in order, and every reader of the lines already reads the whole directory and orders by sequence, so the restore needed no change. The identity files ride with the first day because a turn's identity citations read them at the last backup's commit for every change up to its sequence (sima-qian#93): written only with a later day, a step's record would name a commit holding an older identity than its sequence says. The letters' receipt waits for the last day because a letter is out of the house only once the day holding it has landed, and is read at the run's own cut, not at the moment the run ends, hours later on a catch-up.
