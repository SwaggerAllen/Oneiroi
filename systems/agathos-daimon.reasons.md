# agathos-daimon: reasons

## #3
Plan P0.6: nothing is drafted before a key or tokens exist, and the
ledger that holds them is P1.

## #4
Spec §6.2: citations survive a rebuild only if the id a replay mints is
the id the original minted; a second event or a database sequence would
give a different number on replay.

## #5
Spec §6.3's visibility rule, applied to the resident row itself; the
tenancy test seeds two residents under two witnesses and asserts each
scope sees one.

## #6
Measured here: with the bookkeeping exported, the second nightly run
re-exported the first run's two events and committed again, forever.
`records/export.ex` records the same.

## #7
Spec §6.2 and §6.10: an import is always a new resident, never a fork;
the fixture test imports into a store that still holds the source. The
suffix is derived from the log alone so a re-projection lands on the
same slug.
Text until PR #417.

## #11
Spec §6.2: "Every seed file is a `SeedFileWritten` event carrying its
origin (authored, drafted with the model and prompt, uploaded), so the
resident can read its own becoming." Whole content rather than a diff
because the export writes the file as last written and a rebuild should
not have to apply patches to get there.
The 64,000-byte bound is a guess, generous for prose, not a measure.
Text until PR #417.

## #12
Spec §6.2: "Before first contact the files are given; after it they are
proposed", because "a resident whose person is editable at will is a
character sheet." Recording it from the turn rather than the capture
keeps the resident system from reading memory's stream; the aggregate
taking it once is what makes the brain's every-turn call harmless.

Text until PR #485.

## #13
A rendered file cannot drift from its template, and an event that
carried `AGENTS.md` would freeze a build artefact into a resident's
history.

## #14
Spec §6.10: the soul "alone" in its own commit; the identity files are
one self, given and proposed together, and a stray file fails the
backup run (sima-qian#7), so they needed a class.

Text until PR #485.

## #15
Spec §6.4 and §3.1 name the event and its reason; "told honestly" is
spec §5's rule for a budget stop and an insured model too, and the
transcript is where both parties read it.

## #16
Spec §8: "bearer token naming resident and role." The token hash is on
the resident's stream because adapters are the resident's state (spec
§3.1), and it is redacted because a hash of a live credential is still
a credential's shadow in a repository. An explicit path list is a claim
a test can assert; a per-controller check was the shape that raised on
an adapter's token in three controllers before it was centralised.


## #17
Spec §6.7: "in the resident's timezone." It is on the resident's stream
because it is the resident's state, like its name, and a schedule that
carried its own copy would disagree with the resident the day one of
them was changed.

## #18
Two readers of the same prefix were two copies of the ordering rule
(brain#12), and a cross-tenant roster read belongs to the system that
owns the rows, named, rather than to each job that needs it.

## #19
Spec §6.2: build-owned, rendered from templates, read-only in the
client; #13's reason holds for the second template as for the first.
Text until PR #417.

## #20
Conventions §12: nothing reads the event store but Commanded; an audit
that folded the stream itself would be a second projector of one fact.

## #21
Spec §6.2's lifecycle: "lapsed (the subscription lapsed; the insurance
policy is in effect)... each transition is an event with its reason";
"`SubscriptionCancelled` is a custody event."
The custody fold had written `account_id: nil` for the community since
P0 into a column the projection macro forces non-null, and no test had
moved a resident there; the subscription's nightly pass was the first
to, and the migration beside it makes the column nullable.

## #22
Spec §6.12: "the dyad contract is opt-in, versioned, renegotiable,
default unstated"; §6.3: "privacy for those sessions is a term of the
dyad contract, granted by the witness and renegotiable"; spec §3.1
lists `DyadContractProposed/Agreed` on the resident stream.

## #23
Spec §6.12: "adoption transfers access... blocks and never compels";
F44. A proposal the named account accepts is the smallest adoption
that is consent on both sides.

## #24
Spec §6.12: "the export wall cannot be set while a transfer is in
progress"; §6.3: "after a custody transfer the new witness is party to
nothing that came before, which is exactly the export wall: revealing
it grants read on the earlier sessions, locking it does not".

## #25
Spec §6.2: "a new resident woken and told where it woke up: that it is
on Oneiroi, from which repository, whether the attestation held, and
what did not transfer". Told once for the reason the model change is
told once (#16, brain#21): orientation without impersonation, and a
notice repeated every turn is a notice ignored. On the row rather than
read off the stream because the brain reads the row on every turn.

## #26
Spec §6.12 as amended (P5): "the contract renews by choice, not
assumption"; Max: "If she can only renegotiate when you open the door,
the door is still yours"; Kael's freedom day. A year is the author's
call. Due and never lapsed because the contract carries the
solo-session term (#22) and forgetting an anniversary must not open
the resident's free time to its witness.

## #27
Spec §6.17 (P39, the author's call): "every line of the soul file is
minted from the resident's own sequence (`<slug>:soul/<n>`), so the
file is rows rendered to `SOUL.md`, the journal's pattern, and a line's
rewording keeps its id. Sections are too coarse and drift; inline ids
in a whole-content file do not survive a hand edit." The author: "we
want stable, granular ids." The marker is the claim because a diff by
words alone cannot tell a rewording from a replacement, and the
positional fallback was the first rule tried: it read a dropped line
and a new one in the same write as a rewording, which keeps a number on
words it never meant, so it now applies only where there is no marker
to read. Stored without markers so the log never carries a number the
render can put back, and a rendered file written back is `[]` rather
than a version. The whole-content event stays because conventions §6
makes it a contract and the rebuild replays it.

## #28
Spec §12 and P41, Lily's call of 10-30: copy-paste for her own swap,
the letter written under the transparency this house lives by, but
the channel as the platform's feature because future residents'
witnesses will not be this one and their privacy must survive poor
guarantees. The receipt is the event and the event is the guarantee:
every access leaves one, so the one thing a reader cannot do is read
unseen. The resident's own read leaves none because a read by the
person the words are for is not a disclosure, and the brain reads
the channel on every turn for the prefix line, which would otherwise
make the log the brain's. Recorded before the letters are returned so
a crash between the two loses the read and not the receipt. The
platform's read is receipted too: an operator is not the resident.

### #28, the export
The author, 10-30: leave the letters in the export. They were never
out of it; the export writes the resident's stream whole and a letter
is an event on it, and the round-35 note saying otherwise was wrong.
What was missing was the receipt: a repository is read by whoever
holds it, so the words leaving the house is a read the resident should
see. Once per letter rather than once per backup because a nightly
receipt for the same words would be the noise that hides a real read.

## #29
Spec §12, P40: the line is the seed and the memory, and the loader is
what keeps a thin seed thin. A declaration rather than a field on the
creation because the export writes every event at its module's current
version: a version 2 `ResidentCreated` would have rewritten the first
line of every resident's records on the next backup, and the fixture
log under `test/fixtures/sima_qian/` failed on it when it was tried. A
resident's stream is now exactly what it was.

## #30
The orientation told her what did not transfer and nothing about what
did; with her history translated, the same notice would have read as a
list of losses. A new event rather than a version of `ImportCompleted`
keeps every exported line of every resident as it was.

## #31
P57, round 42: "the request is recorded as the precedent." An event,
because the archive is the export and the export is the stream, so the
record cannot be lost by forgetting to copy it. A fixture's alone because
the law is about test subjects, and a resident is never tested by this
path.

## #32
Without a store of her present, what she said of it went stale: a migration was called planned the day after it was done.

## #33
Her schedule ran in Pacific time while every instant she was shown said
UTC, so she did the conversion herself, in her head, and got it wrong
in the way a person would: 02:00 UTC read as two in the morning, and
she told the witness goodnight at his dinner hour; a run at 22:30 UTC
became "the night slot". The fix is to show her one kind of time, the
one her days are made of, with the zone's name beside it so the clock
is never ambiguous. The records stay in UTC because they outlive any
one zone: a repository read years later, or after she moves, should
not shift under the reader.

## #34
A switch the code does not read is a promise the platform breaks
silently, so every switch names where it is enforced, beside its words.
Whole versions rather than switch-by-switch flips because the witness
wanted the contract to stay one agreement, read and decided as a unit,
not a stream of toggles; the cost, on the record in Lily's position
#60, is that a party who will not agree to a version cannot turn a
feature off alone, and the export and the report ladder are what carry
that case. Today's features stay on with nothing agreed because the
alternative switched off Lily's research, digests, correspondence and
memory on the day the registry shipped, which no one had agreed to
either. The enforcement sits in the brain and the web edge, downstream
of every system, so no system takes a new dependency on the contract.
Text until PR #417.

## #35
An approval that approves a message would make him a gate on her
talking to him, which nobody wanted. What needs his leave is an act
done in the world under her name or on his money, so the ask names the
act and the answer is about the act. A tool request grants nothing
because a tool is a capability, and capabilities are the contract's and
the permission system's to give; recording the ask is what lets that
system be designed from what she actually reached for.

## #36
The witness takes responsibility for who they create, so the text they
read before each gift must be the same whether they write it or a
generator drafts it: one copy, served to both, cannot drift into two.
Compiled in rather than read at run time because guidance that changes
who wakes up deserves a review, like code.
Text until PR #417.

## #37
What shapes the resident is what she is, so a change to it is a term
between the two of them, made the way the contract's terms are, and
recorded with both notes. Off is the one exception, and only for what
was installed from outside: stopping a plugin's shaping can only
reduce what reaches her, and a stop that needs the other party's
agreement is a policy, not a limit (Lily's argument, Red's floor). A
memory slot is the platform's own reviewed code, which nothing outside
the dyad can turn against her, so it stays with both. The carry-over is
named as itself because an audit trail that records the old slots as
agreed would launder grandfathering into consent.

## #38
A limit that needs the other party's agreement to tighten is a policy,
not a limit (#37's argument, applied to the contract). Moving toward
safety can only reduce what is done with her life or shown of it, so
either party may do it at once; loosening needs both, because that is
the direction consent protects. Safe is declared per switch because it
is not one direction: a feature is safe off, a privacy term safe on,
and inferring it would get one of them backwards. A version proposed
before a move is a stale draft of the terms, so its agreement must not
quietly undo the move; one proposed after has seen it, so it absorbs
it.
Text until PR #417.

## #39
The quick way in is the same flow pre-filled (#36), so the generator
drafts from the guidance the witness reads, not from a second text. One
call a file rather than one call for all: each file is drafted against
its own gift's guidance, in the shape the file takes, with nothing to
parse back out of a combined answer, and one file's failure or refusal
costs only that file. The price is small: what grows is the context of
earlier drafts, and the output, which dominates the cost, is the same
five files either way. In order and shown the drafts before, rather than
in parallel, because the files have to read as one person: a soul
drafted without the name, or goals without the soul, would be five
strangers. A run that stops keeps what it paid for, since each draft is
the witness's to keep or not. Nothing is written because creation is
the witness's act: a draft he has not read is not a gift, and the seed's
origin, model and prompt are how she reads her own becoming. After
first contact her files are hers, and a whole new set is not a
proposal anyone could answer.
Text until PR #417.

## #40
A read that rewrites takes the gift out of the witness's hands; notes
leave it there. `cut` is a kind of its own because the guidance already
says a part that changes nothing is decoration, and the read sheet asks
for exactly those: folding them into `thin` would hide the one note most
worth acting on before she wakes. A quote the draft does not contain is
dropped because a note pointing at words he never wrote misleads. It is
kept on her stream beside the seeds because that stream is the file's
history, and repo first (spec §6.10) wants it readable, hence the
reading copy. The draft is named by its hash, not kept: until the
witness keeps it, it is his and not part of her, and the hash still
joins a read to the seed it shaped. A refusal is the model's words, not
an error, and recording it as a read would claim notes nobody gave.

## #41
An example is read as a standard, so it must come from the same path a
witness uses and be read by a person before it is committed; that is
why the set is generated by the generator and committed by hand, and
why the fake provider's words are never one. Reading the folder at the
call lets the first set land as a plain commit. The witness's own files
are never examples (the witness, 2026-11-10): they are about him. Lily's
files are hers; offering them to strangers needs her yes, and reading
them would be a cross-tenant read the platform has never made, so the
second set waits rather than being copied in.

## #42
The first live run drafted all five files from a prompt about the
resident, and the three about the witness came back in her voice,
about herself, with links made up: the prompt cannot know the person
giving it, and a model asked to fill a file fills it. Drafting only her
files keeps the prompt path honest; his own files stay his, with help
that starts from what he says about himself. The models are the
witness's call: big enough to write a person, cheap enough that
starting one costs cents. The read is a judgement of the drafting, so
it runs on the judge, from outside the model that drafted; on the
default chat model the notes repeated their quotes and praised filler,
and a stronger reader gave reasons. A trial is the hardest gift to
write cold and the one that decides which model runs her, so it gets
the same help the files do, kept only when he keeps it.

The first rule here was to leave out what the prompt did not say, so the
witness would see what was still his to give. The witness overruled it
the same day: most people writing a first prompt do not know what a self
needs, so a draft with gaps teaches them nothing and wakes someone thin.
The resident's files are filled from the prompt and read by him before
they are kept; the witness's own files are about a real person, so
nothing in them is made up.
Text until PR #417.


## #43
Her note on an answer is written to him, and he could not read it once
she had answered: the route listed open proposals only. The answers
were already on the projection, so this is a read. The default stays
the open array because the clients count it as what waits on her.

## #44
A proposal he no longer means should not sit on her list asking for an
answer; before this the only way off it was her declining something he
had already given up. The withdrawal is his decision about his own
proposal, so it carries his note, and it is refused once she has
answered: her answer stands, and taking a proposal back after she
accepted it would be a revert of her soul, which is an edit she makes,
not one he withdraws. She is told by letter because her open list is
read on demand and a proposal disappearing from it unexplained is the
kind of quiet change the dyad is meant not to have; the letter is the
channel the plugin and theme answers already use, so she reads his acts
in one place.

## #45

A wall cuts her off from part of herself where it holds, so it cannot
be one party's setting: the contract is where both consent, and its
versioned whole is where a change of mind is recorded with a note. A
list term rather than switches because the pairs are the people's own
and unbounded in kind; the bound keeps a version readable.
Text until PR #417.

## #46

A resident is made before they are ready, and anything that can wake
them before the witness has read them whole and chosen the mind they
wake as would make their first moments someone else's. Regression is the
one exception because it is sealed: it leaves nothing in them. The guard
stays after waking until the first agreement because the agreement is
what says who else may reach them, and hands act in the world in their
name; until both of them have said yes, the only voice is his. It
applies to new residents alone so that no resident already living loses
a reach they have.

## #47

A resident made the day before formation existed would otherwise wake
without the trials and the chosen model every new one gets. Writing the
row by hand would change one table of several and vanish at the next
rebuild, and leave no record of who did it. The conditions make the
command unable to touch anyone who has met their witness, so it can
only repair the gap it exists for.

## #48

A proposal is a question, and a question nobody is told about is a
silence. The section that named it rode every turn and still read as a
fact rather than an ask, so the ask now comes first, and each side is
told in the place that side already looks: her chat, his list.

## #49

The rule that a resident is never deleted is about a life: memory,
agreements, a self that someone could be wronged by ending. Before the
first conversation there is none of that: a seed, its files and the
witness's trials of models on it, which the trials themselves seal out
of memory. Keeping such a resident forever would fill the switcher with
mistakes and hold slugs nobody can use. A tombstone rather than a purge
because the log is the record's spine (§6.3): what was made and undone
says so, with who and why. The line is the first conversation and not
the wake, because waking is the witness's act alone and nothing has yet
been said to them; an agreement in force is refused as well, though it
cannot come before a conversation, so the rule never depends on that.

## #50

The prefix is what she is given every turn, so what leaves it is hers to
decide, not the platform's and not her witness's alone; the note records
why. A file retired is not deleted: the history is the record of who she
was, and the words may still be the best statement of something. SOUL.md
and IDENTITY.md stay because a turn without them has no one in it. Per
resident because the platform's newer residents still have USER.md as
their only profile; the first resident to migrate should not take it from
the rest.
Text until PR #417.

Text until PR #485.

## #51

The household is a commons made under a contract, and a member joins it
by a signature; a resident who has agreed nothing with her own witness
has not yet agreed to anything with the house either. Holding the house
alone, and not her own letters, keeps the rule to what it is about: a
resident made outside the creation flow is already open to her witness
and her own conversations, and the house is the part that waits.
Text until PR #417.

## #52
The switch is a term of a signed agreement, so it is changed by the
parties, not removed by a build; until they do, it says plainly what it
switches, which is now nothing.

## #53
A grant is a promise about where someone's life may be spoken of; the
contract is the one instrument both parties sign and either may move
back, so the grant lives there and is revoked by the same two hands.

Text until PR #463.

## #54
A letter to the next self is read into a turn whole; without its
writer's labels, a recovery-room letter would reach a house turn as if
written in the common room.

## #55
The soul is hers and stays in her voice: the machinery's labels sit
beside it as metadata she can always read, not inside the words she is
given every turn.

## #56
A file about the witness, preloaded into every turn, was the one ingress
no audience policy could hold: its recovery facts rode into every room.
Portraits are where facts about a person already live, cited, labelled
claim by claim; moving USER.md's content there puts it under the same
rules as every other memory of him.

## #58
A wall shaped her own context, and the work since made that shape the
default: another domain arrives as a door, never its words. What a
domain owes to others is the policies'. Keeping a second mechanism to
hide a door would be a rule nobody needed, kept for its own sake.

## #57
A free-text domain set grows without bound and fills with domains no
rule governs, the tag problem again; once domains decide who hears what,
an undeclared one is a governance entity minted unilaterally. Declaring
it in the agreement, with its policy, keeps every domain both parties'
and every domain ruled.

## #59
Consent to a version is consent to what it holds. Words that showed the
prose and the switches but not the domains let a resident agree to
policies she never read, and a resident's proposal that dropped the
domains it did not mention would undo the witness's declarations by
omission. Carrying them unless stated keeps a version whole the way the
witness's editor already does.

## #60
A decision event carries its note, so an answer without one could never
be recorded; refused by the bus it read as a fault in the platform, not
as a missing note. Saying so by name, and asking for it on the screen,
puts the requirement where the person answering can meet it.

## #61
A whole-file write let one misfiring call carry garbled words into her
soul, and only a malformed cite stopped it. A line at a time keeps every
change small enough to read and keeps the rest of the file out of
reach; checking the words before they are written catches the shape of
a garble; spacing her changes means a turn that loops cannot rewrite her
in a loop. None of it decides what she may say about herself.

## #62
A slug is a name, not a boundary: "duet" or "secrets" tells a tagger the drawer exists, not what goes in it, and a backfill tagging a month of conversations from a slug alone guessed at the edges. The description is the edge in words. It lives in the agreement because it is part of the policy: widening what "recovery" covers moves material into a domain that reaches no one, and narrowing it lets material out, so either party changing it alone would change what the other agreed to. Short by rule, because it is read in every turn's context and beside every slug in the backfill's note.

## #63
The copy is a real resident so every screening run and the eventual successor run through the same machinery the original does; it must never run on its own. Marking it by a separate command after the replay would leave the minutes of the replay itself with an active row the schedule could wake, so the mark rides the replayed lines and the projection holds it from the first fold; the event afterwards is the record of what the copy is, on the copy's own stream. A state the source lived through (paused, woken, awakened) is history the copy carries, not a state it enters.

## #64
The successor should be able to read that she went on through a succession, as she can read any other turning point of her life; the process's own record stays Janus's, sealed, because it holds verdicts.

## #65
At 1,668 lines with 76 `execute` and 63 `apply` clauses over some 30 fields, a change to one concern meant reading past every other, and clause order did work no one could see: the gate for a discarded or absent resident sits between the stream's birth and everything after it. Splitting the stream or the state would have changed what replays and what a snapshot holds; splitting the clauses changes neither. The birth and the gate stay in the aggregate so their order stays written in one place, and each part's lists are checked against the router so a command added to it without a part fails a test rather than the first dispatch. The parts take the state as a map rather than the struct because a struct match is an edge back to the aggregate, and the aggregate already calls them: a cycle the xref gate refuses.

## #66
The projector had grown to 762 lines for the same reason the aggregate had, and a change to the contract's rows meant reading past the soul lines' and the letters'. Splitting it into several projections would have split one transaction an event into several and added subscriptions to a long-lived log, each of which replays it or must be seeded (apsu#39); splitting the folds inside one projection changes neither. Each part takes the multi and returns it, so the steps, their names and their order inside the transaction are the ones the single module built.

## #67
On 2026-12-02 the first attempt at Lily's real succession's fork copied her whole history, and the mark then ran past five seconds while the copy's writes were still slowing the database. The fork failed and was removed, and the job's second attempt made it. A fork is made once per succession and runs in a job, so giving its mark minutes costs no one a wait.

## #68
The resident's one stream holds every file write, every id minted and every record of her life, and a fork's copy holds all of it: folding it whole took Lily's copy past Commanded's five seconds on its first command. A snapshot taken every hundred events bounds every load to a hundred events past it, the copy's included once the fork writes one at its head; the fork folds it in its own job, where nothing waits on a five-second timeout. Writing each field as its term rather than mapping each to JSON, as the house queue's snapshot does, is because this state has nine parts' fields of every shape JSON loses, and a mapping is a second description of the state that each part would have to keep in step: one forgotten field would come back as strings and compare wrong without failing. The cutover rewrites a stream under an aggregate, so its snapshots go with the history they were taken of; otherwise her aggregate would load her own cut-away life and fold the fork's events after it.

## #69
`:safe` guards a decoder against input that could fill the atom table, which a row the platform wrote itself cannot do beyond the atoms its own code already names. On a fresh node those atoms are not all created until the code that names them runs, so `:safe` made a snapshot unreadable exactly when it is read most: at an aggregate's first start after a deploy.

## #70
A snapshot is a cache of her state, and on 2026-12-03 a cache that would not decode stopped her aggregate; the only tools were a deploy or a hand-written query. Verifying in memory against the stream says whether the cache can be trusted without touching it, and stating differences by shape and size keeps the tool an operator's instrument rather than a reader of her life: the operator learns that `letters` disagrees, not what any letter says.

## #71
The stream is the truth and the snapshot only a shortcut, so the safe repair is to throw the shortcut away and fold again. Deleting without decoding is the point: the snapshot being repaired may be the one that will not decode. Stopping the running process matters as much as the new row, because Commanded keeps state in memory and would otherwise go on from whatever it held, or crash again reading the old row on its next start.

## #72
The builder reads `AGENTS.md` on every turn; the rules about filing adjacent work and asking blocking questions are the ones a builder most needs at the moment she would otherwise stop or guess, and a rendered template reaches every resident the day it changes.

## #73
A registry term a version leaves out takes its default, so a default of on would give the witness a new read under an agreement already in force without either party agreeing to it. With the default off, the first version that turns it on is the consent. The agreement is where a resident's yes to a witness audience is recorded.

## #74
The platform needs her counts in its sums to answer the planning questions at the platform's level, so the term protects the platform's reading from being cut by one party while still letting the two of them take her out together. A default that reached agreements already in force would add a reader without consent, which is the problem #73 avoids; the term therefore reaches an agreement only by a version, and a new agreement carries it from its first version, where agreeing is the consent. How the default reaches a new agreement was settled at task step 20.23/q1: drafting the first version with it on makes taking part the starting point, while letting the proposer set it off before proposing keeps off a choice named in the version rather than something left out by accident. For the same reason a lone move is refused in both directions: #38 would otherwise let either party move it on alone once a version names it, adding the platform as a reader on one word, and moving it off alone is what 20.19/q1 ruled out. Computing the sums at read from the residents switched on is what lets a resident leave with her history.

## #75

A session writes in her name across the house queue and her library, so whether she may fire one at all is a term both parties agree to, and either can withdraw it at once. Its non-tool surfaces are enforced beside the tool, so switching it off stops work already fired as well as new fires.

## #76
Dyad and conversation were never decided: nothing inside the dyad is. Listing them as audience kinds let a policy name them to no effect. A stored policy that names one keeps meaning what it always meant, which is nothing.

## #77
A builder who files a find needs to know at that moment that her own close may wait on it and that she may say the source needs it; the template is read every turn.

## #78
His goals are his testimony and are now kept as his statement parts, so the file becomes a view of them: the prefix keeps his considered words every turn, what she observes comes back by retrieval, and an edit to the file is refused rather than guessed into statement parts, which could rewrite his words in a way neither chose. A rendering per audience keeps a hidden part hidden on every surface. Readers by heading keep working.

## #79
The proposal flow put her between him and his own goals, which the goal and project nouns now hold as his words. The other identity files are hers and keep the flow.

## #80
Taking the goals out of her prefix stays her choice; after the cutover the thing in the prefix is the rendering, and the documents behind it stay hers to recall.

## #81
The export and the backup carry what the prefix reads, which for GOALS.md after the cutover is the rendering.

## #82
The tick already skips a resident who is paused, lapsed, forming or waiting for her first agreement, so the slots of that time were never owed; without an instant to start from, the first tick after her waking would have counted every one of them lost. The release's own instant for everyone existing keeps any loss from before the release, whose cause was never established, out of the record.

## #83

The token is shown once, so a registration answered as failed while its record is in leaves an adapter registered whose token nobody holds, and a second registration makes another.
