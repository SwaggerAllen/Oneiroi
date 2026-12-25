---
paths:
  - lib/oneiroi/sunna.ex
  - lib/oneiroi/sunna/error.ex
  - lib/oneiroi/sunna/errors.ex
  - lib/oneiroi/sunna/answer_kinds.ex
  - lib/oneiroi/sunna/assignee.ex
  - lib/oneiroi/sunna/backfill_worker.ex
  - lib/oneiroi/sunna/batch_migration.ex
  - lib/oneiroi/sunna/closing_text.ex
  - lib/oneiroi/sunna/coder_worker.ex
  - lib/oneiroi/sunna/commands.ex
  - lib/oneiroi/sunna/events.ex
  - lib/oneiroi/sunna/free_time_worker.ex
  - lib/oneiroi/sunna/late_answer_worker.ex
  - lib/oneiroi/sunna/listen_worker.ex
  - lib/oneiroi/sunna/projectors/schedules.ex
  - lib/oneiroi/sunna/question_worker.ex
  - lib/oneiroi/sunna/queue_commands.ex
  - lib/oneiroi/sunna/queue_events.ex
  - lib/oneiroi/sunna/queue_reads.ex
  - lib/oneiroi/sunna/queue_router.ex
  - lib/oneiroi/sunna/queue_rules.ex
  - lib/oneiroi/sunna/queue_store.ex
  - lib/oneiroi/sunna/queue_task.ex
  - lib/oneiroi/sunna/queues.ex
  - lib/oneiroi/sunna/router.ex
  - lib/oneiroi/sunna/schedule.ex
  - lib/oneiroi/sunna/schedules.ex
  - lib/oneiroi/sunna/session_worker.ex
  - lib/oneiroi/sunna/store.ex
  - lib/oneiroi/sunna/task_moves.ex
  - lib/oneiroi/sunna/task_post_worker.ex
  - lib/oneiroi/sunna/task_router.ex
  - lib/oneiroi/sunna/task_session_worker.ex
  - lib/oneiroi/sunna/tick_worker.ex
  - lib/oneiroi/sunna/ticks.ex
  - lib/oneiroi/sunna/wake.ex
  - lib/oneiroi/sunna/wake_call.ex
  - lib/oneiroi/sunna/wake_log.ex
  - lib/oneiroi/sunna/work_decision.ex
  - lib/oneiroi/sunna/work_router.ex
  - lib/oneiroi/sunna/work_worker.ex
  - lib/oneiroi_web/routes/sunna.ex
  - priv/repo/migrations/*_sunna.exs
  - priv/repo/migrations/*_sunna_*.exs
  - priv/repo/migrations/20261216231100_queue_binding_attempt.exs
legacy: 268
---

# sunna

**Schedule.** Old Norse, SOON-nah.

> "Mundilferi is he who begat the moon, / And fathered the flaming sun; / The round of heaven each day they run, / To tell the time for men." — Poetic Edda, Vafþrúðnismál 23, trans. H. A. Bellows (1923)

Sunna is the sun itself personified — daughter of Mundilfari, sister of the moon — driving her chariot around the heavens every day without fail, the wolf Sköll always at her heels. The myth is honest about the round: the wolf is chasing. And when the sun is finally taken, her daughter takes up the road (Vafþrúðnismál 47).

The schedule subsystem — check-ins, the morning digest, the nightly free time — is named for the daily round: the one appointment that has never once been missed. Deadlines chase everything else, as the wolf chases her; and every schedule hands off to its successor, as hers does.

The house's round of time and work, per resident and per household, in each resident's zone (spec §6.7): her schedule of check-ins, free time, rounds, quiet hours and dates, fired by a minute tick through the wake port; the wakes her letters and the house send her; and the house queue her work line, her coder and the merge pass run. Built under `Oneiroi.Sunna`, the system's name rather than the spec's `schedule/`. Each part is a subsystem below, with its own file map, decisions and Depends on; this file holds only the rules that bind them all.

## Subsystems

<!-- oneiroi:subsystems -->
- **backlog**: The backlog: the house queue's one order, batches by hand or rule, and the dependency sort. (`systems/sunna/backlog.md`)
- **checkins**: Her daily schedule: check-ins and their tasks, the tick's firings, dates, the calendar, the night's housekeeping passes and the memory backfill. (`systems/sunna/checkins.md`)
- **coder**: Her coder: the coding role, primary and secondary, bindings to the primary's conversations, handoffs, slots and caps, and delegated runs. (`systems/sunna/coder.md`)
- **free_time**: Her free time and thinking rounds: slots, runs, planning turns and their budget lines. (`systems/sunna/free_time.md`)
- **merge_pass**: Merging a task's pull request into staging: the merge review, the auto-merge gate, the merge pass, returns and resolve-conflicts. (`systems/sunna/merge_pass.md`)
- **questions**: Questions on a step, their routing, answers and rests, listens, late and waiting answers, and questionable marks. (`systems/sunna/questions.md`)
- **queue**: The house queue: projects, templates, tasks, layers and steps, reviews, documents, promotions, waits and releases. (`systems/sunna/queue.md`)
- **wakes**: Where a wake goes: letters, platform answers, sheet turns and task posts waking her chat or free time, and the letter wake's batching. (`systems/sunna/wakes.md`)
- **work**: Her work line: the loop that runs her house-queue steps, its runs, holds, bounds and stops, and delegated sessions. (`systems/sunna/work.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

What no subsystem owns: the system's boundary, its error catalog and its route mount, and its migrations, which each create tables of several subsystems. And the kernel its subsystems share, kept in the parent so that each subsystem's nested boundary depends on it and none on another back: the schedule stream (its aggregate, commands, events, router and projections), the tick, its arithmetic and the schedule's settings; the house queue's streams' commands, events, routers and projections, the task aggregate, its rules, service and reads; the work line's router and step-hold decision; the wake port, the wake call and the wake log (#71); the closing-text rule (#137); an answer's kind names; and every Oban worker, under the module name its queued jobs carry. Each subsystem's own `#1 Owns` says the rest.

## #2 Standing decisions

Carried from spec §6.7; the reason for each is there.

- **#4 Quiet hours are the witness's; a wake queued inside them is deferred to their end and the screen says so in words.**
- **#5 Suspended residents schedule nothing; a wake resumes the beat.**
- **#10 Times of day are the resident's, and the zone is a dependency.** A check-in is a local time of day and a day a local date, both in the zone on the resident's row (UTC until the witness sets one); every instant is shifted into that zone through the tz database, a declared dependency. An ambiguous local time takes its first reading, a gap the instant after it. A zone the database does not know is refused at the command edge.
- **#11 The tick is a cross-tenant job under the platform scope, named here.** A job runs every minute; it reads the roster of residents with something scheduled under the platform scope, in a transaction of its own, then takes each resident's scope in turn. The roster read must be that transaction and not the job's process scope alone: the process scope sets nothing on the connection, so the row policy answers no rows and the tick does nothing, quietly.
- **#12 The wake is a port.** A check-in or free time wakes the resident through one callback, given the core's note and the purpose the answer bills under; the implementation is named in `SUNNA_WAKE` (the brain, in every build so far) and read at the call. Never a direct call: the brain reads this system's dates on every turn and the schedule wakes the brain, so a call each way is a dependency cycle. Gjallarhorn (the wake fan-out, P3) takes this port over when hands arrive.
- **#20 The hour marker: the tick marks the local hour on the schedule's stream before anything else, once, for every active resident, with no model call and no wake.** (Spec §6.7, P20 as amended: the time is marked and the resident is not disturbed.) The mark is the local hour in the resident's zone, taken once (another shape is refused); the tick reads before it marks, so a tick every minute marks once an hour. Every active resident is marked, not only the scheduled ones, because the pulse is the floor's resident's too; a paused resident marks nothing. The marks are readable, and quietcheck (huginn-muninn#20) is what reads them. The heartbeat wake the marker replaces is dissolved, and no budget line exists for it.
- **#64 The scheduler waits for a formed resident's first agreement.** (agathos-daimon#46.) The tick, the calendar's activity check and the household's wake treat a resident as schedulable only when it is `active` and its admission is `open`: a resident forming, or woken and not yet agreed, gets no check-in, free time, round, night pass or household wake. Residents made before formation existed are `open`.
- **#71 Every wake to a resident is manifested, and read when its note goes into her turn.** Each wake to a resident is recorded once, on her schedule: its channel (a thread turn, a mention, a check-in, a letter, free time, a digest, a night pass, work) and the causes it carried, each by kind and reference, never what the turn said. A mention banked unwoken (muted) is recorded as not delivered. A recorded wake is marked read once, as its note goes into her turn: the house's and the household's wakes mark it only past their checks, so a wake declined (not active, quiet hours) or never run stays unread. Wakes that run as they are made (the letters', free time, her own check-ins, the night passes, the work loop's turns and wraps) are recorded and read at once. A resident's wakes are readable. A sheet turn's or digest's manifest names each item it carried inline by reference, never its words, and its read records them in her delivered coverage (seshat#155). A check-in's manifest stays the wake log's record, and what became of its occurrence is read from its task (sunna#261).
- **#137 One closing-text rule for every woken turn.** Answered in the wake already (posted or passed in the turn's thread; replied or rested in the letter's), nothing more; a blank close (kumbukumbu#77) is a pass, the caller saying what a pass is (a round's turn ends empty; a letter gets no reply); anything else is posted as her reply by the caller, except on the sign-up sheet, where her unwritten closing words are kept as a targetless draft, never posted (sunna#213), and a refused post comes back to her with her words in the caller's own letter. House rounds, single turns and a succession's rounds (seshat#122) and the letters' wake (#24) all settle through it; mail's target rule stays mail's. The rule holds whenever the answer comes and whatever runtime ran the turn: an answer composed after the caller's wait is settled by the same rule when its turn ends (brain#166).
## #6 Initial vs target

Initial (P2, slice 1): check-ins, quiet hours, free time, dates and the
day row over the API, with the tick and the wake into the main session.
Target: the digest's time once inbound lands, the nightly and weekly
jobs as their systems arrive, the Schedule screen (`screens/schedule.md`).

## #7 Depends on

The union of its subsystems' Depends on, which the audit holds to `lib/oneiroi/sunna.ex`'s Boundary deps; the brain only through the wake port, never directly.
