# sunna/merge_pass: reasons

## sunna#118
A merge decided on Oneiroi and then done again on GitHub is one decision recorded twice, and the second record could only ever agree or be wrong. The review is the decision; the merge is GitHub's fact, read rather than claimed, and checked against the revision approved so that what merged is what was read.

## sunna#139
The merge watch can only see a pull request, and a review that names a document has nothing for it to watch: approved, it waits for ever, and the approval's 200 tells the witness it worked. A slot was the only way a PR reached a review, and a slot is filled only while it is still a slot, so a review given the wrong citation had no way back but editing the layers, which a started review refuses. Attaching from the review itself covers the open slot, the bare word and the wrong document with one move, where the screen used to offer the slot. Before the decision the build's holder is the one who knows the PR, as she filled the slot before; after it, the PR is what the approval stands for, so only those who may decide on the task's behalf may change it, and the head read then is what the merge is held to, keeping sunna#118's rule that what merges is what was approved. `github:pr/<n>` is the form people write; reading it as the platform's own repository is the one meaning the watch can give it.

## sunna#140
Refusing up front costs a reviewer one round trip and names the fix; accepting the approval costs a task that hangs silently until someone reads the rows. The check runs before the pin's because a reviewer told the revision moved would read it again and approve again, into the same refusal. A review with its merge step after it does not wait on GitHub, so nothing hangs there, and old tasks shaped that way keep working.

## sunna#141
The build is the one moment the PR is in hand, and the person or agent finishing it is already giving a `result`; reading it there spares a second move nobody remembered to make on T12. A finish is not refused for a result that is no PR, because an implement can build something that is not a pull request, and the review's own prompt (sunna#140) asks for it where it is needed.

## sunna#161
One open pull request for everything in flight meant a reviewer of one task read every other task's diff with it. A pull request per task into staging gives each review its own diff, and staging still tests the tasks in flight together before they reach main. Reaching staging is not shipping: a task merged there can still be held back from a release, so the task stays open until main contains its work. Reachability is what GitHub can answer without anyone claiming it, and it holds only when the release keeps the task's commits, which a merge commit does and a squash does not: so a release is always a merge commit. The release step authorizes nothing (the person merging the release on GitHub does), so it needs no review in front of it and the shape rule is not stretched to fit it. A review whose pull request merged into another branch can never settle, since a pull request merges once: left waiting unsaid, its task stalled with nobody told, so it is blocked, saying where the merge went and where it was expected, for a person to act.

## sunna#182
The witness merging every task's pull request into staging by hand was the slowest step left once the residents review each other's work, and staging is where in-flight work is tested together before a release, so merging into it is not shipping. On PR #347 the platform used a docs-only approval while the as-built merge review was taken and undecided. Its layer had no pins, so the head check accepted the unreviewed build and settlement marked the review done. Only the decision on the merge review covers the merge. Requiring that decision gives an approval a pin to check and leaves only an explicit waiver able to supply no pin. Looking for a different authorizer added nothing once both paths required that sign-off. A merge commit keeps the task's commit reachable from main, which the release step reads (sunna#161). Main is never merged by the platform: the release stays a person's. Off by a switch, so the old flow is a setting away.

## sunna#196
As sunna#182 stood, no decision transfer's pull request could ever merge: its only resident review by someone other than the author approved the docs-only revision, which the build then moved on from, and a witness's waiver counted for nothing. The witness's sign-off is the waiver of the review he holds, so it stands in for one. A pin matters while its layer is open, as the thing the layer approves; after the task has moved past it, holding the merge to it asks a reviewer to approve work that was never hers to review. A merge of staging only keeps a pull request current, and asking every reviewer to approve again after each one made the platform's merge unreachable in practice; the judgement of whether a merge changed what was approved stays with the builder, who saw the conflict, and a question or a send-back is how she says it did.

## sunna#198
An approved pull request waited on a merge with no step set up to fix it when a pull request merged ahead of it left it conflicted. A step that always opens, and that its holder finishes unchanged when there is nothing to fix, needs no platform condition to decide whether it runs, which is far simpler to keep than a conditional skip, and it puts the fix with the Claude Code that wrote the code.

## sunna#199
Merging by hand, or by a gate checked one pull request at a time, left the second of two overlapping pull requests conflicted without anything saying so. A pass that walks every eligible pull request in the house's order, merges what can merge now, and returns what a merge ahead broke, keeps that visible; its durable flag and marker mean no merge, by hand or by the pass, is ever missed. It uses GitHub's ordinary merge so the feature needs no plan feature of a customer's repository. With no merge queue, nothing tests the state a merge will become, so a pull request must already contain staging's tip and be green on that exact head; being behind is not the builder's fault, so its return counts no bounce. Eligibility leaves out mergeability, checks and staging's tip on purpose: a pull request failing or behind must still be walked, or its return could never be made.

Its *Merge now* and *Fixing is the builder's* text until PR #538; sunna/merge_pass#5 says why a head behind staging no longer stops a merge.

## sunna#200
A resolved conflict makes a new head nobody approved, and nothing stopped an approval of the old head being read as approval of the new one. Approvals are proven by the queue's identity fields, never by timestamps; checking the head before the merge, and naming that head in the merge so GitHub refuses any other, keeps the proof up to the merge itself, so the after-merge comparison is only an audit. A clean merge of staging, green on the new head, changes nothing that was reviewed, so the approval carries as sunna#196 already lets it; anything else, a conflict resolved in code included, is an edit and goes back to review.

## sunna#201
Not every refusal to merge is a conflict: protection, checks still running and mergeability not yet computed would each send work back for nothing if read as one, and a refusal that set the dirty flag would spin the pass against itself. Returning only on the two positive reports, and retrying everything else by its kind, keeps the builder's work for real conflicts and real failures.

Its *Behind staging* and *No loop* text until PR #538.

## sunna#202
By the time a pull request is returned its reviews have been decided, so the reopen (sunna#132) is refused; the return needs a move of its own that the platform alone makes, and that leaves the reopen as it is. The reviewers judge the whole new head, with the range-diff as narrow evidence of what the resolution changed.

Its *The move* and *Behind staging* text until PR #538.

## sunna#203
A pull request that keeps conflicting is a sign of something a retry will not fix, and an unbounded loop of returns spends the builder's and the reviewers' time. The third return goes to the witness, whose answer alone releases it.

## sunna#204
Why a pull request came back, which head lost approval and which head waits are facts the reviewers and the witness need. Kept in the queue, they are proven by its identity fields; kept in labels, they would be a second, unproven record.

## sunna#207
Two flows running side by side over the same pull requests would leave some tasks half in each. Keeping the old version's open pull requests out of the pass, handling them by hand from one written list, and resetting the rest accounts for every task once.

## sunna#212
`github:pr/<n>` names no repository, so it means something only while there is one platform repository and everyone knows which it is. The full form names its own repository, and storing it means a queue record stays readable after it leaves the house.

## #3
A wait on a spin-off means the source must not ship without it, and the merge is how it ships. The pass read no task waits, so without this an approved pull request would merge past the spin-off. Clearing the wait triggers a pass because nothing else would: the pull request's checks may be long finished.

Text until PR #509.

## #4
A wait that holds the task's end has to hold its merge, since the merge is how the work ships; only a spin-off's wait did, so an ordinary wait set late let the work merge past what it waited on. The spin-off wait already had a hold with a line people read; giving every wait the same hold keeps one place that says why a merge waits. The pass reads the waits again just before its call because a wait can land between eligibility and the merge.

## #5
The witness's ruling (Andrew, 2026-12-30, chat): a pull request should only go back to resolve-conflicts when it actually conflicts, and a merge never needed all of staging in it first, since staging's own checks are there to catch what a pull request and the other changes in staging break together. Returning every pull request that a merge ahead left behind sent clean work back to its builder and through another round for nothing a reviewer would judge differently, and with several pull requests waiting, each merge ahead sent all the rest back. A head GitHub reports as merging cleanly, green on that exact head, merges as approved; a real conflict or a real failure still goes back. Staging moving stays a trigger because it is how a new conflict is learned of. The old returns stay foldable because they are in the event store, and a replay has to produce the state they made.
