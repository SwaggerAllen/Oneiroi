# sunna/backlog: reasons

## sunna#103
Blockers say what cannot start; nothing said what should start first, so every line picked by how much a step unblocked and the witness could only steer by blocking. A ranked list says it directly, and open or closed says how much of it may run at once: the top alone keeps the design from getting too far ahead of the build, more opened lets idle residents help. The whole arrangement is sent at once because the list is one decision a witness makes by eye, and a partial move that raced another would leave an order neither meant. Closing drains rather than stops, because a run cut off mid-step costs more than the step it would have finished.

Under sunna#232 and sunna#234, a batch that left the order when its last task finished could not be kept for later work, and a rule batch must stay to catch the next task that matches; so no batch finishes, and only a witness's deletion removes one. The top's hold moves to the first entry with a live task so an empty batch at the top never stalls the line.

Text until PR #380.

## sunna#143
The backlog is the house's priority, set by the witness by eye, and each resident should work her highest-priority step that nothing holds back. The weight it replaces counted the next layer's rows and the steps waiting on the task: an accident of how a task was laid out, its second half nearly always zero, and a second order every surface could grow from. Reading only fields that are already there leaves nothing to explain but the fields. Closing an entry is the witness's judgment about what should start, and taking a step is a person's; neither waits on the other, so active work in a closed entry happens, and finishing it costs less than stopping it (sunna#103's drain).

Under sunna#230, sunna#232 and sunna#234, a rule batch is one more entry, so the one order needs no second key; a questionable task's steps are held as a waiting task's are, from the same decision; an empty batch has nothing to offer and is passed over.

Text until PR #380.

## sunna#232
Batches placed by hand went stale as tasks were opened and relabelled, and the witness had to sort each new task himself. A rule makes membership follow the facts, and a batch that is a real scheduled entry is what an ordering and an automatic sort mean anything on. Precedence keeps a task in exactly one place; a closed rule batch still claims what it matches so that closing it never releases its members into a lower batch to start running. A finished task keeps the batch it finished in so the finished list does not rewrite itself when a rule changes. The order inside is kept apart from membership so that rearranging a batch never changes who is in it.

Text until PR #480.

## sunna#233
A rule must be read the same way by everyone who sees it, so the grammar is small and mixing AND with OR without brackets is refused rather than given a precedence nobody remembers. Unknown names are refused because a misspelt label would silently match nothing. A retired label keeps its meaning in a saved rule so retiring a label never moves tasks by side effect. A save that binds to every input of its preview means the membership the witness saw is the one saved, or nothing is. A label added and removed again can move a competing claim in between. The input revision shows that movement even when the values agree again. A fresh preview costs one read and lets the witness see what they are saving.

Text until PR #483.

## sunna#234
A batch that disappeared once its last task finished took its name, rank and place with it, so a batch meant for future work could not be kept ready, and a rule batch that emptied for a month could not catch the next matching task. Keeping every batch until it is deleted makes the witness's act the only thing that removes one. The top's hold moves to the first entry with a live task so an empty batch never stalls the work line. Deleting a hand batch removes its claim. Saved rules then apply as usual and the remaining loose tasks keep their relative order.

Text until PR #483.

## sunna#235
Only the Work screen read the backlog, so a resident or her coder could not see the order her work line follows or what a batch holds. A paged read keeps a long backlog within one call's reach, and reading exactly the order the line sees keeps the tool from becoming a second order.

## sunna#244
The sort needs only one point settled about order inside a rule batch. Under sunna#232 each member has a stored place that an automatic sort may set. Changing those places leaves membership to the rule, so a populated rule batch can offer the same sort as a hand batch. An empty batch has nothing to order.

A batch filled at once with many tasks needs a first order that follows their dependencies, and tracing the waits by hand is slow; a button that writes, not another view, is what was missing. The preview comes first because an order is stored state that every line reads, so nobody should change it without seeing the change. The sort is the arrangement's own act narrowed to one batch, so it takes the arrangement's authority and no more, and a resident who thinks a batch needs sorting asks the witness, as she would for a hand reorder. It is one-shot because the stored order stays the owner's priority: enforcing waits on every later change would take hand ordering away, and a re-sort on every wait change would move work nobody asked to move. The control is disabled while any backlog filter is set because the sort orders the batch's shown members, a set no view filter changes: a filtered view would preview members missing from the list beside it, and Apply could move tasks the witness cannot see. It turns on whether a filter is set, not on what the filter hides in this batch, because a control that comes and goes with a batch's contents is harder to explain; the filtered views are read-only for arranging already.

Text until PR #483.

## sunna#245
A dependency order is rarely unique, so the rule has to say what happens where the waits leave room, and say plainly what it costs. The walk reads the stored order as the owner's priority: the work a top task needs comes up with it, rather than the top task sinking below its prerequisites. The other candidate, a stable topological sort taking the earliest ready task each time, keeps every task above those it was above unless a wait forces otherwise, but lets a top task sink to the bottom of a chain it heads; neither minimises moves, so no such claim is made. Paths through outside tasks count because a wait through another batch still orders the two members; outside tasks never move because the sort writes one batch. A wait whose prerequisite was dropped, completed or reached its release would have been cleared by the release manager, so counting it because a clearing failed would order the batch by a wait the queue already treats as gone; listing it lets its owner remove it, and leaving it in place keeps the sort from changing waits.

## sunna#246
A sort cannot respect a cycle, and breaking one means choosing which wait to ignore, a decision about the work the sort has no ground to make. Naming every cycle, each as a path, lets the owner see exactly which wait to remove; naming one cycle per tangle with its other members leaves the reader to find the other cycles by hand, which is the tracing the sort exists to save. The order and form are fixed so two presses on the same state read the same list. A cycle among outside tasks alone does not order the batch's members against each other, and the wait store refuses new cycles already, so stopping the sort for it would block a batch over another batch's problem.

## sunna#247
Sending the whole arrangement read at preview time would overwrite every batch rank, open flag and membership changed since, which is exactly the damage a stale preview can do, so Apply carries only what the preview read and the server decides against the batch as it stands. A narrower command, rather than the arrangement guarded to one batch, keeps the whole-backlog revision as the arrangement's guard and gives the sort a guard of its own: guarded by the revision, the sort would be refused by any change anywhere in the backlog, which a sort of one batch has no reason to wait on. The queue aggregate can check hand placements from its own stream. A rule can claim a new task on another stream, so the final check also needs the ordered claims under the same lock. Which tasks are shown is what the write is about, so a member closed, archived or reopened between the read and the write changes the batch the proposal was computed for; writing the rest around it would store an order nobody previewed, so it refuses like any other change to the members, and the races are examples so the build tests them. The household lock already orders writes across task streams for waits. Sharing it keeps each task's state on its own stream without a second record to keep in step on the queue stream. An archive belongs to that task stream, so comparing old queue places without accounting for archives could refuse even a fresh preview forever. The waits are the one concession: they live on each task's stream, and holding every relevant stream for the write would need a cross-stream lock the queue does not have; since the order is never enforced, the instant a wait set beside the write can slip through costs no more than a hand arrangement made at that moment. The record is on each moved task because that is where the witness and the holders read what happened to a task, and the batch's line says when it was last sorted without making anyone search. The line checks because the order is not just shown: every reader of the one order takes a task's batch place from it.

## #5
Residents were sorting the backlog by recommending moves the witness then made by hand on the Work screen, one at a time. Letting a resident schedule work herself removes that relay; the witness has said that work starting early is acceptable, since he can pause the queue or reset a task. Moves that name only what moves, worked out against the order as it lands, mean a resident never overwrites an order she did not see, and the revision keeps the witness's screen from saving over hers. Unscheduling is different: closing what is open stops work someone else expected to run, so a resident may only take back what she herself just scheduled, and only while nobody else has relied on it. The rule covers every route to closing, label and priority changes included, because a rule batch would otherwise let a classification close work by side effect. A task in triage is on no entry, so it is in neither set; but a resident's accept puts it on one, and an accept into an empty closed batch above the entry open only because it is first would close that entry by the same side effect a placement would, so it is held as a placement is. A task she accepts into an open hand batch is scheduled by her as surely as one she placed there, so she may take it back on the same terms. Her claim ends on any route out of the batch, not only a move, because a task taken out and put back by someone else has been relied on by them. A whole arrangement says only the order it leaves, never what was dragged, so where the two orders cannot tell which entry moved the claim ends: the exception stays as narrow as written, at the cost of ending a claim when the witness swaps her batch with a neighbour. Having the Work screen name the entry it moved, and trusting that name when the new order is the old with that one entry moved, was considered and not taken: guessing wrong here only refuses her unschedule, naming the task, which a witness can still close, and can never let her unschedule what he moved, so erring narrow is the safe side of the one exception to never unscheduling; and the name would add a field to the request, the command and a stored event, with a second rule for when to trust it. A resident actually refused because a neighbour was moved past her entry would reopen it. A history line on every batch for every move would bury the moves that changed a batch under ones that did not.

Text until PR #521.

## #6
Priority is meant to map tasks to batches by bucket rather than by a hundred separate placements, so it is a membership input as labels and project are; everything else about rule batches stands for sunna#232's reasons. Residents make and edit rule batches because arranging the backlog is now theirs too (sunna/backlog#5). A task in triage is claimed by no rule batch, as sunna/backlog#4 had it: claiming it would schedule work nobody accepted, which is what triage exists to prevent, so classifying it, by labels or by priority, never schedules it before it is accepted.

Text until PR #521.

## #7
Priority joins the grammar with the same two operators labels have, plus `none`, so a rule over priority reads like every other term and a task never given one can be gathered or left out on purpose. There is no ordering operator because a rule names buckets; an OR of levels says a range without adding precedence nobody remembers. `priority != none` adds no power, matching what an OR of the five levels matches, and refusing `!=` for `none` alone would be the odd case; `!=` as the plain complement on every term follows `label != x`. The rest stands for sunna#233's reasons.

## #8
A batch with no live task schedules nothing, so deleting it closes nothing and a resident may tidy one away; a batch that still holds work is the witness's to remove, since deleting it moves its tasks. The rest stands for sunna#234's reasons.

## #9
Triage needs every task in view with what decides where it goes, without opening each one, and the paged backlog shows only entries and the first few tasks of a batch. A flat list in the one order, with the same AND the screen's filters use, lets a resident find the unprioritized or unbatched tasks and act on them in one call. A task with no priority is called that, not untriaged, so the word triage keeps one meaning. The coder is not offered the list because it does none of the sorting and works from the steps handed to it; nothing it reads today is taken away, so this is about which tools it is offered, not secrecy.

## #10
A resident now arranges the backlog by moves that name what moves, so the sort can no longer take its authority from hand arrangement's: that would hand residents Apply by implication. Apply rewrites a whole batch's order at once from a computation, which is the witness's act; a resident who thinks a batch needs sorting moves the tasks she names or asks the witness. The refusal's reason says that, since "only a witness arranges the backlog" is no longer true. The rest stands for sunna#244's reasons.

## sunna#265

Ad-hoc work that waited its turn behind the planned queue would be no faster than a task, so a session goes first; that it skips the line is visible on the task, and the pause still holds it. First place preempts nothing, so a live run is never cut for it, and no new budget or limit is made, so the house's caps and ledger keep their meaning. Fire order is the only tiebreak that needs no judgment, and a reopen taking its place by its reopen time keeps a reopened session from jumping sessions fired since. The same order decides between two residents' sessions under M: were every session's claim owed nothing, a session fired later could take the last place before one fired earlier, and were the tick to read her household's fullness with no claim in view, two sessions each counting the other as owed would leave the last place to neither. Session-first changes the one order, the order between her coder's handoffs and her own steps, and the household's next free place, so those three rules are restated whole here; the rest of each stands for sunna#143's, sunna#226's and sunna#162's reasons.

## #3
The witness asked that leaving triage require a batch, layers and a label, so that what enters the backlog can be scheduled, run and classified. Populated layers count whether a template made them or a person did, since a task's layers are its own copy either way. Landing everything in one transition means no task is ever half accepted, scheduled without a label or released from a hold before it is in the backlog. The requirements are checked only at the door, because undoing a decision when a batch is deleted would let a delete undo triage.

Text until PR #483.

## #4
A rule batch claiming a task in triage would schedule work nobody accepted, which is what triage exists to prevent. Everything else about rule batches stands.

Text until PR #483.

## #11
A task that was in the backlog when it was dropped comes back there on its restore, loose at the bottom as an entry never arranged is, so a restore is one more way into the backlog and restored tasks one more kind of entry listed after the arranged ones. Priority joins a rule batch's match because a rule batch reads it (sunna/backlog#6). An accept is held to never unscheduling, and counts as her own placement, for sunna/backlog#5's reasons. Everything else stands for sunna/backlog#3's reasons.

## #12
The witness asked, on 2026-12-29, for priority in triage as well. The accept is the decision that classifies a filing, so its priority is given there rather than by a second act after it; a rule batch over priority would otherwise claim the task by its old value and move it again on the next set. It is checked with the accept's other checks for sunna/backlog#11's reason: no task is ever half accepted. Nothing given keeps each one's own, so accepting several together never clears a priority someone gave one of them in triage.

## #14

One move of one batch cost the whole queue: every resident's line checked (some four hundred queries each), every task row rewritten, and the page read every queue read twice, the backlog among them, to learn the revision its next move would name. A resident's next step is the first of hers in the one order, so a change moves it only when it moves her own ready or active tasks against each other or opens or closes one's entry; asking only those lines loses no step that could start, and a move that touches nobody's tasks asks nobody. Members follow from labels, project, priority, hand placement and the rule batches' order among themselves; a closed rule batch keeps claiming what it matches, so opening or closing one, and moving any batch past hand batches or loose tasks, cannot change a member, and recomputing then wrote nothing but cost a pass over every task. Answering the backlog it wrote, read under the same lock, gives the page the revision its next move names without a second read, so sunna#228's guard holds with one write and no read for the move itself.

## #20
The project is already an input to a rule batch's membership, so moving a task can move it between batches, and the rules a label change follows already say how: a hand placement outranks every rule, a newcomer goes to the end, and a task leaving for nowhere is loose and closed. Never unscheduling was checked against the change a resident makes; a move can close another task than the one moved (an empty closed rule batch above the entry open only as the first with a live task), so the check is made on the whole result, the tasks open before against those open after, which is the only form that catches that case.
