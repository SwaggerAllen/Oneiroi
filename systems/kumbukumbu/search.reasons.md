# kumbukumbu/search: reasons

## kumbukumbu#17
Spec §6.3 keeps transcript search unweighted on purpose; `ilike` over
the content is enough for one resident and says nothing about the
index a thousand will need.

## kumbukumbu#49
The transcripts are the largest text the resident owns and were the
only text she could not search by what it says: to find the three
arguments for the announcement post she had to guess the words she had
used (letter kumbukumbu#26). Passages rather than whole messages, because a long
message is about several things and a hit should land on the one. A
worker rather than the search, because the first search would otherwise
embed months of messages while she waited; and every ten minutes,
because a turn should be findable the same evening. Within the room
alone, as the phrase search is, because a domain is a line the
resident's memory keeps whichever way it is searched.

## kumbukumbu#59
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

## kumbukumbu#69

Only transcripts narrowed, so the witness could not ask the obvious
questions of the rest: her drafts last week, the bookmarks she pinned,
the scenes where she was glad. Records filter inside the vector query,
not after it, so a narrow filter still returns the nearest matches of
the documents it allows instead of the few that survived a top-50 cut.
Sort orders that best 50 rather than paging by date, because a meaning
search has no stable order past its rank; transcripts, matched by
phrase, page instead (kumbukumbu#67). Scenes filter by day because the search
reads the day's file: matching the file and then its rows keeps one
embedding per day, and the day is the unit the reader opens.

## kumbukumbu#70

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

## kumbukumbu#96
A day's argument turned on a paraphrase that missed by rank, read as
missing by absence. Narrowing shrinks the pool a paraphrase competes
in; scores say how near the tail is; reading on lets a found needle be
read with what sat around it. And a cap that drops text to bound work
was doing two jobs, only one of them wanted.

## kumbukumbu#109
A domain the agreement does not declare is a tag nothing governs: the audience policies are written per declared domain, so an undeclared one falls through to whatever the gate does with the unknown, which is what kept refusing her house records. The backfill clears them once; tags made by hand after it, or before a version is agreed, come back. Finding them by words means guessing words; finding them by their domain is the list the witness needs to put each one where it belongs.

## kumbukumbu#131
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

## kumbukumbu#227
A corrected transcript message kept coming back uncorrected through search, though reads already showed the correction. Showing the annotation beside the hit puts the correction where the message is found, and letting the phrase leg find the new words lets her find the message by what was actually meant. The message's own words never change, so withdrawal is a matter of search alone.

## kumbukumbu#245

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
