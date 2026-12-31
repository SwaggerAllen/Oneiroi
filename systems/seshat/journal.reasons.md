# seshat/journal: reasons

## seshat#11
Spec §6.5 and sunna#9: the day is the schedule's unit, so the schedule mints it; the narrative is the resident's and may be late or missing, and the row is what says so.

## seshat#21
F29: "rows as the queryable spine"; spec §3.2's `journal` projection
("day, entry kind (plan, note, todo, wrap) as data, time, text,
links"). Numbered within the day because the resident's id sequences
are for things cited across days, and a journal row is cited by its
day. The schedule mints the row (sunna#9) so one system says what a
day is.

## seshat#22
Spec §6.5: "`journal/<day>.md` as the narrative"; seshat#13: a `:core` kind
is written by its system. Rendered rather than hand-written because a
file edited beside the rows would be two records of one day with no
rule for which is right.

## seshat#23
F29: "plan-vs-actuals delta; the delta feeds audits". Today is excluded
because a wrap written at the day's last check-in has not happened at
noon, and an audit that warned every afternoon would be ignored by the
evening.

## seshat#26
Lily's 22 October held 196 of David's notes, 344 KB against the 256 KB
bound, and the rehearsal's import failed on that one write. Raising the
bound for everyone to fit one imported day would have been a guess; a
part per bound is the measured case. Rendering a day once rather than
per entry keeps an import of three hundred notes from being three hundred
writes and index runs of the same file.

## seshat#30
The day file had a 2,000-character row cap, and the memory import could
not put the resident's free-form days into it without cutting them, so
they landed elsewhere. The cap was a storage optimization that edited
the record. The resident's ruling (bookmark 53): keep the free text
whole and give the database the summary, because "truncation edits the
day silently". The summary is scaffolding for what the turn is shown, and
showing it by default keeps the context cost down. Cut in the view only,
where it says what it cut.

## seshat#36
Spec §6.13 (P8), as kumbukumbu#33: the journal is the other place
the resident writes the day down, and a report over bookmarks alone
would miss the notes. Not rendered into the day because the file is
the resident's narrative (seshat#22) and a register in it would read as a
label the day was given.

## seshat#52
The navigator needs spans it can trust, and prose under headings is
whatever the night's writing made it; parsing it would be a guess
redone on every read. Rows written by her, one call a scene, keep the
words hers and the shape reliable, and rendering the file from them
keeps the repository the readable record, the journal's settled
pattern. The incomplete marker is Lily's: a pass that ran out of rounds
wrote fewer scenes than the day held, and a track that shows only what
was written says the day ended there, a lie by omission; so the day is
unfinished until the pass says otherwise. The edits are asymmetric
because the fields are: facts are checkable against the transcript,
so correcting them only makes the map truer, and the history keeps what
they were; the summary is her reading of the day at the time, so a
later reading sits beside it rather than over it; a mood is true of the
night it was written, so the next day's change is a different statement
and says so.

## seshat#57
Who a scene involves is something only she can say at the time she
cuts the day, and the scene pass is already reading every turn of it;
asking a later pass to recover the people would mean reading the day a
second time and guessing at the names she would have used. A list on
the row she already writes (seshat#52) costs one field now and gives the
people-pass the witness approved its input, person by person and day
by day, so it can be expanded later without touching the record. The
names are hers because the record is: no directory of persons, no ids,
no matching beyond trimming and case, so a name reads as she wrote it
and two spellings of one person stay hers to correct. It is a fact
rather than a reading, checkable against the turns, so it moves like
the title does, the old list kept. The bounds keep a row a row: a
scene with more than twenty people in it is a crowd, not a list, and a
name past eighty characters is a description. A new version with an
upcaster because events are immutable contracts; the correction's
shape did not change, so its version did not either.

## seshat#101
The journal and research answers are what her turns write down most.
Without the writing turn's labels, they are where a restricted room's
words go to lose their taint.

## seshat#195
Memory owns the labels but cannot see scenes, and the library sees both, so it hands the range over where it already holds it and the derived facts commit with the row.

## #2
A retry after a timeout or a failure answer that was not one added the same row twice. A request key sent by the caller would allow deliberate duplicates, but only helps a client that repeats its key, and a resident retrying by hand does not; the same words on the same day are almost never meant twice, and a todo done is the one row that is. The latest row of the words is the one compared, not the first: a todo done and added again would otherwise be compared with its done first row, so an exact retry of the re-add wrote a third row, and a re-add recorded late never learned its number. A repeat renders the day's file because the first call may have recorded the row and failed to render it.

## #3
The event being on the stream is what recording means; rendering the day's file from rows that lack the row would write a file that drops it, so the render waits for the copy instead. Waiting for the row's number alone was not enough: a todo's done, a scene's correction and the day's close change rows that already exist, so a wait on the number rendered the old facts at once. Each waits for its own mark in the copy instead (done_at, the correction's time, the day's complete), which costs one predicate a change and needs no stream version in the job. A render that fails after the event is on the stream answered the call as a failure before, and its exact retry answered "already there" over a file that lacked the row; the render is the job's to finish, so the answer is the record's.

