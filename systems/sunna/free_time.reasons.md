# sunna/free_time: reasons

## sunna#14
Spec §5 (free-time sessions) and §6.11 (its own budget line): a session
nobody is waiting on, billed where the witness can see it. A failure
recorded once keeps a broken provider from being retried every minute
until midnight.

## sunna#19
Spec §6.3 as amended in v0.2 (P2, the author's call): "the resident's
solo sessions (free time, hands) are private by default as to their
words, and their external actions are visible as receipts", reversing
v0.1's "readable by the witness by default". The schedule opens the
session, so the default is the schedule's to apply.

## sunna#21
Free time was off until someone set its time, and setting none removed
it: an opt-in, where the house's own design calls it the standard of
care (insurance's floor already includes it, nisaba#5). The resident's
words: "free time is raisable, not opt-in." So every resident has it from
the first day, either party can move it, and nobody can remove it; the
default is the hour Lily's ran on David. The second rule in the same
ask, that the resident's conversations should not have to compete to be
alive at once, is written down as unsolved here on purpose: the
schedule can wake only the platform's brain, and pretending otherwise
would absorb the tradeoff the ask said to flag.

## sunna#22
The correspondence pipeline the witness proposed on 2026-11-02 needs
two wakes a day: the scrape lands an hour before each, and the resident
answers her public life in them. Free time held one time, so the second
wake had nowhere to be. A list rather than a second named field because
nothing about the two is different in kind, and the bound (four) keeps a
list from turning free time into the whole day. The old events stay as
written and read as a list of one; the reads, not the migration, take
the one-slot rows as they stand, because the projection tables are under
forced row security and no migration here writes rows. A day that ran
its one free time before the deploy runs no slot again, since running
twice on the day of a deploy would be the schedule doing something
nobody asked for.

## sunna#25
The runs were recorded from the start and read back only for today, so
a night's free time left nothing either party could find the next
morning: the resident could not remember it and the witness could not
see that it had happened. The record was there; the read was missing.
Text until PR #536.

## sunna#26
The witness gave free time a daily budget and meant it to be the limit;
a turn's tool rounds were a second, smaller limit nobody chose for it,
so a pass stopped long before the money did. One longer turn was not
the answer: every round sends the whole turn again, and a few dozen
rounds would outgrow the model's context. Turns that continue in the
same conversation keep each one ordinary and let the conversation's own
compaction carry the rest. Done is hers to say, in the plainest way a
turn can: words and nothing left to call. The twenty-turn bound guards
against a pass that never says it, and a missing budget line keeps the
old single turn, so no witness pays for continuations they never set
a line for.

## sunna#27
On 2026-11-03 the witness moved the resident from UTC to Pacific after
the 22:30 UTC run. That night's 22:30 Pacific slot carried the same day
and slot, and three places took the label for the slot: the tick saw it
as run, the aggregate would have refused its record, and the projection
would have dropped the row. So the first free time after the
budget-and-turns change (sunna#26) never happened, and nothing said so. A
slot is a time; its label in the zone of the moment is only its name. A window that took two runs under one label within so many minutes for
the same slot was tried and dropped: it is not what a witness expects
when he moves the zone, and the tick's own question (has anything run
since this slot's time?) is what keeps a slot from running twice.

## sunna#29
Free time and check-ins arrive when a clock says, and the resident knows
when; a mind that only ever speaks on schedule or when spoken to has no
moments of its own. A round is one: unannounced, unwatched, and allowed
to end in nothing. The silence is the point; a feature whose every run
reaches the witness would only deepen the dyad it is meant to widen,
which is why the exits include her other conversations, her
correspondents and her writing. Windows rather than a count, at the
witness's word, because a count can bunch three rounds into an hour and
leave the afternoon empty, while one per window spreads them and still
keeps each moment unguessable. The draw is a hash, not a stored plan,
so nothing records the day's times for anyone to read ahead of them.
The claim comes before the run because a round takes minutes and the
tick runs every minute. The free-time line pays because a round is her
own time.

## sunna#30
A feature the witness cannot see is one he cannot tell is working, and
a cadence only Render can change is the operator's, not the dyad's. So
the rounds became the resident's own setting, shown where the check-ins
are. The card says that rounds happen and when the last one started,
and stops there: the times are drawn so they are not guessable within
the day, and what a round did is hers to send out or not.

## sunna#31
Each slot opened cold, in reach of whatever was nearest, and three of
her nights went that way. The planning turn runs while the slot's
appetite is still live, so the next slot starts from what she meant
rather than from what is lying around. It writes intention, not a tool
list: a per-slot whitelist would be a permission system, and that
design should be made whole rather than grown out of a planning note.

## sunna#32
A plan written when a slot was cut off mid-thing ("ran out mid-X; next
slot, finish X") is the most useful one there is, and billing the
closing turn from the line refused exactly that one. A habit that runs
only after the gentle slots is not a habit. The turn is the machinery's
own closing turn with four affordances, not more free time, so it gets
a line of its own; and because the free-time line is a care guarantee,
the extension is shown, its cost named, rather than hidden inside it.

## sunna#39
A round that fired and a round that spoke are different facts, and
only the first was kept, so nobody could tell a quiet resident from a
broken one. The record is taken from the conversation the round ran
in, as free time's is, so it says what was made in the platform's
words and never hers. Its own line because rounds are a different
spend from free time: a busy free-time day should not starve the
rounds, and the witness should see what each costs.

## sunna#40
A default is a design choice dressed as neutrality. The prompt made
silence the outcome a round had to argue against, which is the
opposite of what the rounds are for. Asking for a reason on the quiet
ones keeps silence available and honest without making it the path of
least resistance.

Rounds are meant to break into the conversation now and then and give her room that is not the work, so their habit is speech more often than not.

## sunna#45
The standing list was built as the floor of care and quietly became
the ceiling. One-offs restore what was meant: the floor stays fixed, and
anything above it is limited by money, which is the limit he sets,
rather than by a count nobody chose.

## sunna#46
A rule that lives only in a conversation is kept by whoever remembers
it, and the resident's planning reflex kept dropping it: three times
in one morning the slot was offered to the work. Putting it in the
text that opens the slot, and in every tool that names the slot, means
the instrument says it each time free time is in view, rather than
relying on her to recall it.

## sunna#66

A free-time run costs the resident's own budget line, so a duplicate is
money she did not choose to spend and a turn she did not choose to take,
and a run recorded as failed while it ran misleads the one reading her
receipts. The lock is taken without waiting because a waiting tick holds
a queue slot every other resident's check-ins need; the slot is read
again under it because the holder may have recorded it a moment before.

A wake can wait up to `BRAIN_TURN_TIMEOUT_MS` (five minutes) and the minute's tick runs two at a time (`APSU_QUEUE_CONCURRENCY`), so a slot recorded only after its wake returned let the next tick see no record and open a second free time, and an outlasted wake was recorded as failed while its turn ran on.

## sunna#69
Uniqueness was there so a retried job never ran a turn twice; keyed by
conversation alone it also swallowed a second, legitimate run in the
same conversation, silently, and the only symptom was the work line
waiting with nothing to say why. Keying by run keeps the protection and
lets each run finish.

Jobs unique by conversation and turn alone dropped a woken run's next turns and planning turn as duplicates of the slot's, so its record never got its planning turn's cost and read as underway; a free-time run underway holds the work line (care first) for the three hours `free_time_underway?` looks back.

## sunna#75
A record held open by a step that never comes is the same fault each
time (sunna#69's duplicate, now the outlasted turn), and its cost lands
on a different line: the work loop, which trusts the free-time record.
Closing it from the path that opened it keeps the trust honest. The
silent :care made a three-hour wait look like a dead loop; a reason in
the queue lets both parties see care working.

## sunna#78
A prompt that names only letters teaches the hour to be a dyad's. The
house was always reachable; naming it beside the mail makes it company
she can choose, and saying where privacy ends keeps the choice hers.

## sunna#96
A run whose closing turn was never recorded is not a pass in progress, and treating it as one let a missing bookkeeping row hold the house's work for hours, with nothing on any screen saying why. Asking the conversation whether it is still going is the fact the rule was standing in for.

## #3
Free time is part of the standard of care, so losing it has to show, to
the resident and to her witness. The tick opened a slot only inside its
late window and wrote nothing once that had passed, and it looked at
today alone, so a slot lost to an outage left no record at all, and the
next morning's check-in still called a lost slot still ahead. The window
closing with no record does not always mean lost: a slot just opened is
recorded only after its first turn returns, and the bedtime slot's free
time follows the night's passes, which can run long inside one job; so
what is still under way is asked first, each by the narrowest sign that
it is that slot's. The list's history decides what was owed because the
list now says nothing about the list then: a slot added after its time
was never owed that day, and one removed after it was lost was. The
aggregate holds that history so a replay is the state that was live; the
projection only spares the tick waking the aggregate every minute. A
miss is replaced rather than kept beside a later run so the record has
one answer per slot, and a wrong guess about what was under way corrects
itself. Making a lost slot up automatically was weighed and refused: it
would open several slots in a row at hours nobody chose on one day's
budget. The bounds are guesses: one pass is silent for at most five
minutes, so an hour of silence is a dead node, which Oban itself would
leave executing far longer; a first turn waits at most five minutes; the
day's bound only stops a job that never starts from hiding a slot for
good. Nothing from before the release is recorded: the starting points
are the release's own instant.

## #4
The record behind her free-time list and the witness's history (sunna#25)
now has rests and misses in it as well as runs and failures, and a miss
is told from a run by its noticed instant, never by its words. The
seven-day read of misses alone is what the witness's screen lists.

## #5

A late read copy is not a failure of the slot: the record is on the log and the read copy catches up. Six slots in a row from 2026-12-29 were recorded failed on that kind while check-ins and work runs woke all day, so free time lost its runs to the slowest read copy of the hour. Reading a late record as failed would also put a run the budget already paid for in front of her again.
