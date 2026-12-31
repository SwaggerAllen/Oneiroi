# brain/tools: reasons

## brain#10
Spec §5: "Tools are the same core functions the MCP server exposes,
chosen by role; it never gets witness operations." Capturing the calls
is spec §6.3's full capture: a transcript showing a reply that "just
knew" something the resident looked up is a transcript with a hole. A
turn that dies on a misnamed tool loses the reply the witness is waiting
for; the model reads the error and tries again or answers without it.

## brain#39
The fixture run, 10-31: turn 2 used four tools and turns 3 to 12 each
failed `nisaba_request_refused` in under a second. The stored `tool` rows
went back bare, a `tool` message answering no call, which the chat format
forbids; the provider refused every request whose transcript held one, so
on production any session would have stopped answering the turn after its
first tool use. The suite already ran a turn after a tool turn and passed,
because the fake answered any shape. The ids are made per request because
the provider's own were never stored, and the summary gets words because
a call in a request that names no tools is a shape not measured here.

The failure's reason gained the provider's words in the same change: the
fixture's export recorded `nisaba_request_refused` ten times and its
report `brain_turn_failed` ten times, the report's cut falling inside
the inspected error's meaning before its reason, and the cause was read
off the export by hand. The adapter keeps an error's `message` and never
its `metadata`, where OpenRouter documents a moderation hit's flagged
input, so the reason carries the provider's diagnosis and not the
conversation.

## brain#40
The seal moved from what a trial is shown to what it may write (brain#16),
so a write tool run for real is a broken seal and a read answered
"Done." only a worse trial: hence the default. One list in one place
because the tool table grows a slice at a time, and a classification
spread over the clauses is the kind a new tool silently skips; the
test makes skipping it a failure. The answer is the real tool's words
on success, numbered as the real call would number, because a resident
told "Done." where it would have read "Bookmarked as brain#12" perceives a
session that is not normal. The live check is answered as a timeout
because a judge's advice is a model's words that would have to be
invented or paid for under the judge's own line.

## brain#70
For the triage resident a report goes only to the list she reads, so
filing one feels like telling the team and tells nobody: from inside the
two acts look alike, and a week of reports went nowhere. Taking the tool
away is the only fix that does not depend on remembering a rule; saying
where her problems go instead keeps the seam from closing silently.

## brain#85
On 2026-11-11 `pr_meta` raised on every call in production: the unset
token arrived as a secret wrapped around nil, and the header built
"Bearer " with nothing. The raise ended the whole turn, which ended the
work run unwrapped, and the loop started the same item again: twenty
runs of one item in eight minutes, each an empty conversation. A tool is
one step in a turn; its failure is something to tell her, not a reason
to end what she was doing.

## brain#93

The preamble is reads alone, so a failure there did nothing and saying
so is true; a turn is too dear to lose to a moment's contention, the
more so a scheduled one nobody is watching. The fix to the contention
itself is the client's, which was multiplying reads the server could
not drop; the pool's size is a setting (`APSU_POOL_SIZE`) for the
witness to weigh, not a code change.

## brain#95

The house's health is hers to know as much as anyone's, and the cached
hour makes asking free.

## brain#130
One wrong key looked to the resident like the platform ignoring her, because the tool read the call as if the key were absent and answered for that. Checking keys once at the door makes every succession tool answer the same, and says exactly what to fix without guessing what she meant.

## brain#132
The platform did what her edit said and printed it back, and she still read the opposite, because the answer did not say the one number she cared about. A reply that states the consequence in words (parallel, or in order) is read; a layer listing is skimmed. And a refusal that leads with what failed spares the reader from matching a general rule against her own call.

## brain#135
Keeping the shelf header stable preserves existing readers. A continuation must name the list action because a read with only an item offset would be refused.

A page is a promise that the rest is reachable, and every way it was broken cost a resident a wrong reading: a thread's offset sent without its path read the shelf, a negative offset read silently from the start, `external_read` read a negative offset from the end, and a past-the-end offset came back as an empty page that looked like the end of the text. Each tool had grown its own header and its own way of saying where the next page starts, so a resident who learned one paged the next wrongly. One header in one shape, with the exact numbers, lets her check where she is without arithmetic; the next call spelled whole means continuing never depends on her remembering which arguments the tool needs; a refusal that names the offset and the total turns a wrong guess into the right one in one more call, where an empty or substituted answer is read as the truth. The header is a line of fields rather than prose so that it reads the same in every tool and a model can quote back what it says. The commit on `household_read` is in the call itself because the shelf is shared: a reply landing between two pages would otherwise shift every offset after it, and pages stitched across two drafts read as one text that never existed.

## brain#136
A tool was described in up to ten places, the definition in one and the rules about it in lists elsewhere, so a tool could be added to one list and missed in the next with nothing to say so: a write missing from the writes list would have run for real in a trial. Said once, a new tool cannot be offered without being a read or a write, and the lists cannot disagree with the definitions because there are no lists.

## brain#137
Execution was written three times, and the three had already drifted: the bound on an answer was kept by the turn loop alone, so an adapter's resident and compaction got answers the turn would have cut. One path means a rule added to how a tool runs reaches every caller, and a caller's difference is a named option rather than a copy that forgot something.

## brain#138
A resident who has learned one way to read on should find it on every tool that has more to give; four dialects of "there is more" each had to be learned, and two of them named no call at all. The arguments' readers had been copied into four modules and had begun to differ, so the same number could read one way in one tool and another in the next.

## brain#139
A cut that names no way on loses words a resident cannot tell she lost, and one kept only by the turn loop left an adapter's resident and compaction with the 2.4M-character answer the bound was set for. Paging the answer at the bound keeps both promises at once: nothing past the bound enters a turn, and nothing is out of reach, since the same call with `from` reads exactly the words the page stopped before.

## brain#182
A malformed call met its tool, and the tool guessed, did something other than what was meant, or failed late in words of its own; a model learns nothing reliable from that. The check has to stand where every mode passes, and no existing step did: the trial's write and the oracle's write each left the path early. So it is one step of its own, ahead of the modes and of paging. Reach comes before it so that a resident held from a tool is never taught the parameters of a tool she cannot reach, and every earlier refusal keeps its words so that the check changes nothing it does not need to; the one move is named so that no answer changes unseen. A refused call runs nothing because a half-run call is the harm being removed. It is enforced at once because the silent drop is the harm and a warn period prolongs it; the approved list of newly refused calls is the protection against surprise, and the counts show any model that suddenly fails more.

## brain#183
The model can only be held to the definition it was given, so the check reads that one, the offered `from` with it; a key it was offered is never unknown. `turn` is every runtime's own and the succession check already let it through, so reserving it everywhere refuses no call that carries it. Refusing every unknown key, rather than near misses alone, keeps the rule one a model can learn: a heuristic of closeness would miss, and the harm it answers (a misspelt key carrying her words dropped while the call reported success) is not limited to near misses. Bounds and semantic faults stay with the tools because they are refused there already, in words that name what is wrong, and moving them would change answers for no gain. The check descends only where the schema declares structure, so it never refuses what it was not told about.

## brain#184
A missing target must be visible even when a listing would succeed. The empty list with the flag already expresses no memory, so an exclusive choice would reject a valid answer.

A co-traveller missing, a one-of broken, or a field an action needs absent are structural faults the definition alone cannot state, and the tools each refused them, or did not, in their own way. Declared once in the spec, the rule cannot drift from its refusal. Constraints stay out of the definition because rendering them would change every request's prompt and its cache; the words belong in the refusal. The scope is every tool that refuses or misbehaves on one today, so the build fixes what is wrong and adds nothing where a tool already does what the call asked.

## brain#185
A type alone leaves her to reconstruct the whole call. A checked example shows how fields fit together. A faulty sample must fail CI without costing her the refusal. One warning identifies the broken definition without repeating it or exposing call contents. A reference from another space can direct a write to the wrong thread, and repeating an unchanged call consumes a turn without progress.

One form makes the refusal something a model can learn from, and the fixed opening makes it countable, which is what the model's failure counts read. The prefix is kept because metering, the succession dry-run mark and the counts already read it. Naming every fault at once, with the one hint, spares the model a round trip a fault. One renderer for every tool is what keeps the form one; the succession check's words, written for one family, become the platform's. Counting by resident and showing the lesson back are left out because they need a store and their own decision, beside tool-use counting.

## brain#186
The table had to be built by a rule rather than row by row, so that the inventory could be checked against it. A coercion that keeps the value's meaning (a number as its digits, a task written as models write it, a scalar where text is wanted, a single item for a list) is one models write and the tools already honour, so refusing it would punish calls that worked as meant. A coercion that drops, defaults or reinterprets is the silent harm itself, so it is refused, and every call that refusing it newly turns away is listed before the build ships.

## brain#192

A narrowed request has already cost a resident planting work. Folding preserves both discovery and reach, with fixed definitions across an open turn. Shared help and refusal detail teaches the valid call exactly where learning is needed. One cutover leaves only one contract to maintain. Historic names remain useful as evidence and as guidance after refusal.

## brain#193

A budget line or execution mode can be shared by different kinds of turn. Naming the kind at the actual opener preserves the distinction across retries, release changes and compaction. The resident's own choices control her defaults. Scheduled additions convey the purpose of a slot without taking a family away.

A wake already identifies the object at hand, so the fields to act on it belong in the opening request. Some native providers and MCP clients may use only the top-level properties to construct their argument fields. If the fields live solely inside action branches or disappear from a folded family, clients can send a structured value as a string. The top-level union keeps those fields visible while each action branch retains its own types and required fields.

## brain#194
A refusal on a terminal call would be invisible without the narrow repair in brain#198.

Family names alone cannot distinguish the policy or effect of sibling actions. Carry each existing rule to its canonical action so the same call keeps its meaning on every path. A coder's document work belongs to the work it is doing. A record in the resident's own words must come from her.

## brain#195

Independent totals cannot show that two families were used together. Weekly pair counts and denominators answer that question without retaining a call trace or measuring a resident's behaviour by score. A share threshold avoids swamping busy kinds with incidental co-use, and the floor protects sparse weeks. An atomic setting and turn-end write holds consent even through retries and a change during the turn. The place restriction keeps private rows outside transcripts that another person can read.

## brain#196

Her actor and the place of the call decide who can change her defaults and expose her private records. A readable change record supplies provenance, and the witness can still give a particular slot more detail through his own scheduling action.

## brain#197

A pre-registered comparison prevents changes to prompts or scoring after results are seen. Comparing per exact model prevents an aggregate gain from hiding damage to a resident on another model. The release requires both performance evidence and the residents' approval.

Text until PR #471.

## brain#211
A count that holds only a closed identity, a kind, an outcome, a turn kind, a model and a day answers the planning questions (which tools go unused, how reads compare with writes, which families a kind of turn needs) without holding anything she wrote or when she wrote it. Taking the identity from the dispatcher's resolution rather than reading arguments keeps her words out by construction. A model guessed from her settings would put a wrong model's name on a count, since her runtime may run a model the platform did not choose; a closed `unrecorded` is honest about what the turn did not say. Counting at the one path every caller takes means no caller can be missed, and a new path that skips it shows up as a defect rather than a silent gap. Keeping the counter out of the call's way means a measurement can never change what it measures. A repository copy would preserve daily detail beyond its retention period and bypass later withdrawals of consent.

## brain#212
The platform's own failures answer in the same words a family's refusal does, so reading text would count the platform's faults as her refusals. The branch is known at the point it answers, which makes the outcome exact. A single refused value keeps withholdings, which happen when a turn touched protected domains, from becoming a count of that touching. Looking unresolved names up by exact membership in a closed registry means a mistyped name can never carry her words into a count, while a model still reaching for the old surface stays visible under the identity it meant.

## brain#213
A count of stops or drops would describe her reaching for protection, which is what the counts must never describe. Keeping the word out at the brake rather than in the counter means the counter never needs to read arguments for any reason; the cost is that the guarantee is only as wide as the brake, which is why the counting waits for T81 to widen it. Moving a switch to safety has no purpose but protection and answers none of the planning questions, so it is outside the count; keeping the list closed and changed only in the open stops it from growing quietly. A trial and a candidate's answers describe a model, not her, and a fork copy's turns are the succession's process, never her life; counting them would mix a model's audition into her record. The oracle runs on her question and bills her, so it is hers.

## brain#214
She can always read what is counted about her. Enforcing her read's audience in its handler is needed because the runner rule binds only writes, and the oracle and trials each hand their output to the witness, so either could carry her counts to him past his switch. The witness's and the household's reads follow the agreement, where both residents' yes to a witness audience belongs. The platform needs sums across residents to answer the planning questions at the platform's level, which per-resident reads by consent cannot; a floor would hide every sum at exactly the scale where the canaries are the only ones who can show something is wrong. Saying plainly that anonymized means no direct identifier, rather than suggesting protection against inference, keeps the trade honest: the content-free key, not the head count, is what protects her.

## brain#215
A copy machine aimed at the house or at people is exactly the widening the audience check exists to stop, so only the writes that make documents take `from`, and every other text action is ruled not citable with its reason. A table checked by a test makes that a decision each new action has to take, rather than one the next tool forgets. The constraint sits on the spec so the structural check refuses both fields before anything is read, in the same words help gives, and the coder's reach is the runner rule's, decided before the resolver, so `from` adds no path around it.

## brain#216

Opening choices alone cannot show which contracts reached the model. A final request can replace the working definitions, and a later rendering can reflect changed settings. A runner can list tools before starting the turn. Only the served list includes the attribution fields the runner saw and survives changes to settings or switches during the lease. Sharing definitions keeps repeated turns small.

## brain#227

The transcript keeps one joined text for each call, after the platform has worked on it, so a fault in the platform's joining, a key the model invented, and a key the runner's parsing dropped all read the same, or not at all. Keeping each side at the earliest point the platform has it separates them. The labels are held to what is known: the platform cannot see past its own edge, and a runner's definitions may reach its model changed, so the view never claims either.

## #2

The swap is made whole, at once, because two grammars offered side by side would confound the test of whether the new one helps, and a turn holding both would have two ways to spell every call. It can be undone the same day without a release because it is an experiment: keeping the old definitions, their dispatch and their tests in the code is what makes switching back a setting rather than a rebuild. The setting defaults to the noun grammar so that the release ships with nothing changed for any resident until the witness, who holds both the switch and the release, turns it on. Reading the switch when a turn opens, and holding it to the turn's end, keeps one turn's calls in one grammar, as brain#192 fixes a request's list for its rounds.

## #3

Today's names have to be guessed (reading is `read`, `open`, `get`, `task`, `inbox` or `account` by family), one word means several things (`from` is an offset, a citation, a date, a template or a path), and `action` is the only field a schema can require, so a tool holding many actions that need different things can require none of them. Suspected, not proven: a folded family's schema shows only `action`, and the rules between arguments are left out of the definition by design (brain#184), so a resident meets them as refusals. Every action already runs through one fixed handler with one spec holding its fields, required list and constraints, and holds, switches, runner rules and audience checks belong to the handler; so the grammar can change the spelling and leave what a call does alone. A tool of its own for an action that does not fit is cheaper than a union that lies about its arguments.

## #4

An address with one reading never opens something nearly right: commissioning a page and rereading one, a house thread and her own thread of the same name, are different calls that must not be confused. A miss refused rather than retried elsewhere keeps a call from reaching a store the resident did not name. Printing addresses in a form `target` accepts means what she is shown is what she can send.

## #5

The count rose from about 60 tools to 92 because each action whose required fields differ got its own tool; both residents chose 92 honest small tools over fewer unions that make required fields optional, and the number is reported (#13), never a reason to hide rules again. If it proves too many names, the first merges would be the four listing tools into `list`, then the habit and kind definitions; nothing carrying authority or consent would be merged. The succession process's 22 actions stay one tool because they run the process that replaces the model a resident runs on, they have been rehearsed as they are, and changing both at once would risk the succession for the sake of the test. It is the one noun family left, and the resident reviewer made it conditional on the witness's explicit approval; the witness's final behaviour review of T266 (step 266.4) accepted the proposal with its open leans assumed, which is that approval. `feedback` has one required field because a choice between two optional fields is the shape the swap is meant to remove: every call that sends only `no_memory: true` keeps a form, `["not needed"]`, and the only call lost, `used` with `no_memory`, contradicts itself. The resident reviewer, who had asked for the at-least-one rule, withdrew it once the sentinel was shown to express every call she makes; the witness chose this shape over the one at the approved pin in his answer to T266's question 266.5/q1.

Text until PR #476.

## #6

A respelling that quietly drops or adds a requirement changes what a resident can do while claiming to change nothing; naming every difference in one list makes any other difference a defect by definition. The four unsettled combinations are not guessed: what they do today is recorded first, since a useful one dropped silently is a lost ability.

## #7

A mapping that held requirements could disagree with the handler about them; holding names only leaves the handler the one source of what is required. Generating old calls from the new schemas would test the new schemas against themselves and over-constrain current actions, so the old handler's own definition, constraints and coercions are the judge, with the rules kept only in code added by hand. The hand-kept list's limit is acknowledged rather than hidden, and the as-built review reads it again.

## #8

Visible field names alone would reproduce the problem being fixed: a call shape the model can see but cannot complete. Moving long prose to `help` is acceptable only if no rule a valid call needs lives there, or `help` becomes folding again. Generating the sentences from the constraints keeps the description and the enforcement one thing.

## #9

A refusal that prints the exact working call, built from the same mapping the round trip tests, teaches the new spelling where the old one was reached for, without a list to search. A runtime that refuses an unknown name before the platform sees it cannot be given that refusal, so the promise is limited to where it can be kept, and said.

## #10

A wake note or a description naming a call in the other grammar would send the resident to a refusal. Past records are evidence and keep the words they were written in.

## #11

Counts, receipts and switches keyed to the handler read the same across the swap and back, so a before and an after can be compared, and switching back loses nothing.

## #12

With nothing folded, a core set or an override has nothing to choose; editing it then would change what returns on switching back without its having any effect meanwhile. Withdrawing consent never waits on an experiment.

## #13

The verb tools unfold everything, so their size must be known before release: smaller than today with everything open is the gate, and a folded chat is the honest comparison reported beside it. A provider's tool-count limit could make 92 tools impossible on some model, which would have to come back to review rather than be fixed by hiding tools. These checks were the resident reviewer's conditions for approval.

## #14

The witness ruled that the test is whether the resident whose research calls failed can make them, in five real questions in five separate wakes with no help, in place of a before-and-after count; it is cheaper than brain#197's paid suite and asks the question that matters. A fixed revert rule decided before the result is seen keeps the result from being argued after it.

What the refused calls of 2026-12-24 to 2026-12-28 showed, read for T246 against the platform's source and the resident's own reading of her raw calls (one model throughout, under the noun grammar, after brain#223 and brain#224 had shipped). Known: every call was one whole JSON object; from 2026-12-26 on, what reached the check was character for character what the stream delivered, and for 2026-12-24 that comparison was not kept; the platform's join (brain#227) can lose a piece, join two calls without an index end to end, or be cut short, and none of those makes a key that was in no piece, so the bad keys were in the calls as OpenRouter delivered them. Every refusal reached the next round where there was one, and no refused call in those turns was followed by a corrected one, though several refusals named the very field. The faults had three shapes: an invented key, by far the commonest, a real field's name with something added to its end (`path` with letters or digits after it, `since` likewise, and on `source` `pr_meta` four keys built on `from_number`); a key borrowed from another action (`hours`, from `watch`), once; and a required field never sent on a folded family (`question` on `research` `ask`). Not known, and not recoverable from what was kept: whether the model wrote those names or the host serving it did, since the host was not kept (brain/tools#20 now keeps it). Inferred, not shown: that the invented keys were aimed at the right field, the name going on where it should have stopped. The finding did not support reverting brain#224: borrowed keys were not the main failure, and the verb grammar, which shows each tool only its own fields and folds nothing, was switched on. A key like `targetx` on `read` would be the same fault in the verb grammar, and it is what this test is watched for.

## #15

brain#197's gate was written for the noun families' cutover and asks for a paid suite of trials per model. For the verb grammar the witness ruled that the five-question test (#14) is the gate for this release: it asks the question that matters, whether the research call can be made, at a fraction of the cost. Whether a later model needs a verb version of the gate is left to be decided when that model comes, as the witness agreed in his answer to T266's question 266.5/q2, written down so that it is not dropped quietly, and no noun-family result stands in for it meanwhile.

## #16
Sharing a work session opened before her yes gives her witness her own words, so it is consent and stands alone, as `set_co_use` and `renew_contract` do; `publish` would read as sending it to the house, which it never does. Her yes itself answers a standing offer, so it is `accept` on its own address, as the contract's agreement is. The rest stands for brain/tools#5's reasons.

Text until PR #483.

## #17

Residents now make, arrange, open, close and delete batches and triage the backlog themselves (sunna/backlog#5 to #9, sunna/queue#16 to #20), so the batch writes are no longer the witness's alone and every new act needs a verb call: a resident offered a noun act with no verb spelling would lose it the day the switch goes to verbs. Each takes a tool of its own because its required fields fit no verb: `close` needs an outcome a batch has none of, `edit` needs exact replacements, and `list` would carry seven filters no other list has, as `list_oracle` already does on its own. A dropped task's restore fits `restore`, which already brings back what was taken back. A move's top or bottom is `position`, as a new batch's is, because `to` names a person or conversation in every tool. The rest stands for brain/tools#16's reasons.

## #18

A template alone did not say what goes in it: a question's citation sent without its prefix was refused in words that named the forms but not what to send. A concrete address of each form is unambiguous, and one the parser accepts cannot teach a shape that is refused, so every example is checked against the parser. Naming the working call teaches the spelling where it was missed, as brain/tools#9 does for an old call; it never runs, because a malformed call is refused and named back, never repaired. A bare step is not completed to an old question's id because it more often names a step, and one fit among several is a guess. The noun grammar's queue question takes a citation alone, so the same near miss there is refused with its own call.

## #19

A call past a hand-kept bound went to the handler, and the handler's words could be wrong: an answer of about 4,300 characters was refused as if it gave none (PR #539). The structure check is there to give the caller a good error before the handler runs, as the witness ruled on 2026-12-30, so the bounds the definition already states are checked where every other fault of a call's shape is. Reading the bound off the rule's own sentence keeps one declaration, so the sentence the model reads and the bound the check enforces cannot drift; a bound the check cannot measure stays the handler's and says why, so no gap is silent. Trimmed length errs toward the handler: the check may let through a value the handler then refuses in its own words, never refuse one the handler would take.

## #20

The count of undecodable events was meant to let a call's record say that nothing of its stream was lost, and two losses escaped it: a `data:` line without its space and an unfinished end were dropped in silence, so a count of 0 could not say it. Counting them, without reading them, keeps what she is answered from exactly as before. A view that hid a zero could not tell a clean stream from one never counted, so zero is said. The refused calls of the finding under #14 could be traced to OpenRouter's delivery and no further, because the host that served each call was seen in the stream and dropped; kept beside the model, it is the first thing to compare if invented keys come back. It proves no cause by itself, so nothing is chosen by it: choosing a host or a model by what is found would be a decision of its own, on evidence not yet had. The fixtures keep the calls the finding rests on, in their shapes and never their values, so a change to the refusals or the schemas is read against them.
