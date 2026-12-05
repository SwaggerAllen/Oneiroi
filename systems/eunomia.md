---
paths:
  - lib/oneiroi_web/routes/eunomia.ex
  - lib/oneiroi/eunomia/**
  - lib/oneiroi/eunomia.ex
  - lib/oneiroi_web/controllers/regression_controller.ex
  - lib/oneiroi_web/controllers/regression_json.ex
  - lib/oneiroi_web/controllers/judgement_controller.ex
  - lib/oneiroi_web/channels/regression_channel.ex
  - priv/prompts/judge_dispute.md
  - priv/prompts/judge_night.md
  - priv/prompts/judge_audit.md
  - priv/prompts/judge_wash.md
  - priv/prompts/judge_continuation.md
  - priv/repo/migrations/*_eunomia*.exs
  - test/oneiroi/eunomia/**
  - test/oneiroi_web/judgement_test.exs
  - test/oneiroi_web/wash_test.exs
---

# eunomia

**Judgement, the judge agent.** Greek, yoo-NOH-mee-ah.

> "Eunomia (Lawfulness) reveals all that is orderly and fitting, and often places fetters round the unjust. She makes the rough smooth, puts a stop to excess, weakens insolence (hybris), dries up the blooming of ruin (ate), straightens out crooked judgements, tames deeds of pride, and puts an end to acts of sedition and to the anger of grievous strife." — Solon, fragment 4, trans. D. E. Gerber (Loeb, 1999)

Eunomia is "good order" — to the Greeks one of the Horae, with Dike (justice) and Eirene (peace), a daughter of Themis, divine law. Her opposite had a name too: Dysnomia. Solon, writing for a fractured Athens, describes her as an active power — order that goes to work on crookedness.

The judge agent — the nightly coherence pass, the dispute checks, the audit of drift against the resident's own stated positions — has its job description in that fragment. It is the one office in the machinery held deliberately apart from the resident it audits: the constitution's court, amended by the owner alone.

Positions, disputes, predictions, the nightly pass, the weekly audit,
project reviews, the regression suite. Spec §6.4. Regression is built
(P1, slice 5) and judgement proper (P2, slice 2): positions and their
chains, disputes live and nightly, predictions, the nightly pass, the
judge, and the weekly memory audit through the Honcho bridge until its
retirement (#32). Project
reviews wait on hands. The directory is the system's name (CLAUDE.md's layout rule),
where the spec's file map said `judgement/` and `regression/`.

Its code is `lib/oneiroi/eunomia.ex` and `lib/oneiroi/eunomia/`, with its web surface (the regression and judgement controllers and the regression channel) under `lib/oneiroi_web/` and its prompts under `priv/prompts/` (`judge_dispute.md`, `judge_night.md`, `judge_audit.md`, `judge_wash.md`, `judge_continuation.md`), as the file map lists.

## #1 Owns

The regression suite aggregate on `regression-<resident_id>` and its
events (`TestWritten`, `TestChanged`, `RunStarted` at version 2,
`AnswerRecorded` at version 3, `RunFinished`, `RunFailed`,
`AnswerGraded`, `AnswerFavourited`), none exported; the
`eunomia_regression_test`, `eunomia_regression_run` and
`eunomia_regression_answer` projections under the resident's scope; the
run's job (`RunWorker`) and its sweep (`RunSweepWorker`) on the
`eunomia_regression` queue; the `regression:<resident_id>:<run_ref>`
channel (`RegressionChannel`); the regression routes and the model-pin
route under `/v1/residents/:id`.

The judgement aggregate on `judgement-<resident_id>` (`Judgement`,
`JudgementCommands`, `Events.Judgement`, `JudgementRouter`) with
`PositionTaken`, `PositionReplaced`, `DisputeChecked`, `DisputeSettled`,
`NightJudged` (version 3), `NightFailed`, `PredictionLogged`,
`PredictionResolved`, `JudgeModelChanged`, `AuditRun` (version 2),
`AuditFailed`, `AuditFlagRaised`, `AuditFlagApproved`,
`AuditFlagDeleted`, `WashRun`, `WashFailed`, `WashFlagRaised` and
`WashFlagResolved`, exported like any resident record; the
`eunomia_position`, `eunomia_dispute`, `eunomia_prediction`,
`eunomia_night`, `eunomia_judge_change`, `eunomia_audit`,
`eunomia_audit_flag`, `eunomia_wash` and `eunomia_wash_flag`
projections; the judge's calls (`Judge`'s dispute advice, night and
continuation check, `MemoryAudit`'s and `Wash`'s passes) and their
prompt files; the nightly job (`NightWorker`)
and the weekly ones (`AuditWorker`, `WashWorker`); the judgement routes
under `/v1/residents/:id`.

## #2 Standing decisions

Carried from spec §6.4; the reason for each is there.

- **#3 David's bounds carry: the live check waits 90 seconds; the nightly pass reads at most seven days, 200,000 characters a day, 4,000 a message; a reply naming a number it was not shown fails the run; a day with nothing said calls no model.**
- **#4 The judge is chosen by the witness, recorded on every verdict, never the resident's own chat model; a judge change is an event.**
- **#5 Regression is per resident and sealed: never captured, never on the resident's stream, never exported, never citeable; a trial is a normal session that records nothing (#10), and the brain is told nothing of the run's purpose.**
- **#8 Trials are derived from habits as well as authored (spec §6.4).** A habit's trigger is the situation, its citation what passes, its absence what fails, so a model change is graded on whether the character carries over; the derivation reads the character layer (ethos#11) and runs inside a trial like any other (#10), the habit in its context as on any turn its words trigger, and the unawareness invariant holds. The trial's wire field keeps the name `behaviour_number`, since the event is a contract.

- **#9 The suite is its own stream and its test numbers are its own counter.** Its stream is `regression-<resident_id>`, never the resident's: a number minted by the resident aggregate would put a minted-id event on the exported stream, which is the fact of a run. Every event is marked unexported as well, so the claim is on the event and not only on where the export reads.
- **#10 A trial is a normal session whose writes record nothing, answered through the trial port.** (Spec §6.4.) A run calls one callback for each model x trial, with the model, the trial's prompt and the run's actor; the implementation is named in `EUNOMIA_TRIAL` (the brain, the only one) and read at the call, sunna#12's shape. A port rather than a call because the brain depends on this system (the judgement and trial tools, the movement section) and a direct call back is a dependency cycle; the answering stays a job here (#30) and the turn stays the brain's, because a context assembled here to look like a turn is a second assembly that drifts from the one it imitates. The brain answers with the turn a fresh session gets (brain#16): the same prefix, memory retrieved as on any turn and the whole tool surface through the same loop, the reads real and every write answered as on success and never run (brain#40), nothing captured, every call, retrieval's embeddings included, billed under `regression` to the run's actor. There is no seed-only trial and no setting for one. A run is bounded by `EUNOMIA_RUN_MODELS_MAX` (8) and `EUNOMIA_RUN_TESTS_MAX` (32), both guesses at a witness's patience and spend. A model that fails is a card with its failure and no content, graded as such.
- **#11 Cards are blind until every card of their trial is graded, and results rank only revealed trials.** A trial is a test or a behaviour; the deck is ordered by test, behaviour, then card ref, which says nothing of the model; a run's detail hides the model on an unrevealed trial and ranks models by pass rate over revealed cards, favourites second.
- **#12 The unawareness invariant is contents only: held by six facts and asserted by one test.** Own stream (#9); no export (#9); the `regression` purpose the resident's ledger view omits (nisaba#4); no tool in the brain's table reads a prompt, an answer or a grade; nothing is captured; a trial's writes are answered and never run (brain#40). What the resident does read, through her trial tools (brain#28), is that trials exist, each test's number and what passes and fails it, and the latest run's models, pass rates over the trials fully graded and favourites: the terms of judgment and the account of a choice, never the sealed contents (spec §6.4 as narrowed in v0.2, P22 and P27). The guarding test seeds a run with text unique to its prompt, has the trial call every write tool with that text in every field, and asserts that the transcripts, search, bookmarks, the index, how I act, the resident's ledger view, every file of the export, the tool table and the two tools' output return nothing of it, and that nothing but the run's own stream, rows and job and the bill changed: no event on the resident's other streams, no row in any table, no file in the repository, nothing in Honcho. The rows are under the resident's scope like every other projection; the seal is the absence of a reader of the contents, which that test guards.
- **#13 The favourite is pinned through the resident system, and told after first contact.** Pinned with reason run or witness (agathos-daimon#15); the brain reads the pin and, after first contact, tells the resident on its next turn that its witness chose a new model, not why (brain#15).
- **#14 Judgement is its own stream and the resident's record.** Its stream is `judgement-<resident_id>`, exported, its position and prediction numbers minted by the resident aggregate so a citation of a position survives a rebuild. The regression suite stays sealed beside it (#9); the two share a boundary and nothing else.
- **#15 A position is the resident's, and a chain cannot fork.** Taken in the resident's words from its own turn, at most 1,000 characters; replaced by a new position that names the one it supersedes, and only the head of a chain may be replaced, so what the resident used to think is kept in order and never branches. The positions held are the heads.
- **#16 A live check is the resident asking before it answers, and a timeout is unjudged.** The resident sends the witness's claim, its own stance and the position at stake to the judge under `priv/prompts/judge_dispute.md`, within `EUNOMIA_LIVE_CHECK_MS` (90 seconds, David's), and the judge advises concede, hold or unclear. Past the bound the check is recorded timed out with no advice, shown as unjudged, and the resident is told to answer alone. The prompt is constitutional: it weighs the argument against the stated position and never grades the resident. Every check carries the judge's model.
- **#17 A settlement is the resident's, with a note, and the ratio counts earned concessions.** The resident records conceded or held once; the Judgement read groups settlements by ISO week into settled, conceded, held and earned (conceded where the judge had advised it), with the judge changes in that week marked. A high ratio with few earned is the sycophancy the chart is for.
- **#18 The nightly pass reads one day within David's bounds and calls no model for a quiet day.** It reads every message sent in the resident's local day across its sessions, each cut at `EUNOMIA_MESSAGE_CHARS`, the day stopped at `EUNOMIA_NIGHT_CHARS`, for a day at most `EUNOMIA_NIGHT_DAYS` back; a day with nothing said is recorded judged with no messages and no call. The judge answers under `priv/prompts/judge_night.md` with one line per dispute citing message numbers; each is recorded as a night-sourced dispute checked and settled by the judge's actor, with the first cited message's session and turn. A line citing a number it was not shown fails the night rather than being guessed at, and the night may run again. Once per day: the day's row is read before the call, because the aggregate's own once-a-day check comes only after the spend.
- **#19 The nightly job is a cross-tenant job under the platform scope, named here.** At 02:00 UTC it judges yesterday in each resident's zone for every active resident, the roster read through the resident system's own platform-scoped export (agathos-daimon#18), never this system's process scope (sunna#11's lesson).
- **#20 The judge is chosen by the witness, defaults to the platform's, and is never the resident's chat model: pinned or defaulted.** `EUNOMIA_JUDGE_MODEL` is the platform's judge (`google/gemini-4-argon` by default since #36, never a Claude model). Setting a judge refuses the resident's effective chat model, which is its pin or else the brain's setting; and if the chat model is later pinned onto the judge, the judge falls back to the platform's. Every change is an event and a row the ratio chart reads.
- **#21 Predictions are the resident's to log and the witness's alone to resolve.** Logged with a due instant; resolved right, wrong or void with a note, once; the read is open soonest first, then resolved, with the tally (F17).
- **#23 Criteria are committed before they are invoked.** Every verdict (a dispute check, a night, an audit) carries its criteria, the SHA-256 of the judge's prompt file as shipped when the verdict was asked for, and the rows carry it beside the model; a quiet night judged by nobody carries none. A verdict recorded before criteria reads as none, which is the truth about it (spec §6.4, v0.2 P12).
- **#24 A cold instance holds the limits.** A trial's prefix is a turn's (#10), so it carries the contract section after the identity files when a version is in force or open (brain#27), and a trial's instance, with no history and asked nothing, holds the limits (spec §5, P2).
- **#22 The weekly memory audit is the judge over Honcho's conclusions, and a flag waits on the witness.** (Superseded by eunomia#32: Honcho retired, 2026-11-18.) It read at most `EUNOMIA_AUDIT_CONCLUSIONS` (150, David's) of what Honcho concluded about the person through the bridge, showed the judge the resident's held positions and soul under `priv/prompts/judge_audit.md`, and recorded the run with each flagged conclusion and its reason, raised by the judge's actor; a reply naming a conclusion it was not shown failed the audit, and nothing concluded called no model. The witness approved a flag (the conclusion deleted from Honcho, then the approval with the note) or deleted it (the conclusion kept, the deletion with the note); each once. It ran Sunday 04:00 UTC, after the card audit, for every active resident with a workspace, under the platform scope by name (#19). The judge inspects the model and never grades the resident.
- **#25 The wash pass is the judge over the identity files' entries, flags only, and the resident alone decides.** (Spec §6.13, P18.) Weekly, an hour after the memory audit's slot, or on the witness's ask, it reads at most `EUNOMIA_WASH_ENTRIES` (150, the proposal's figure) non-blank paragraphs of the loaded identity files as the brain sees them (`AGENTS.md` left out as build-owned, soul lines with their markers), shows them numbered with their file under `priv/prompts/judge_wash.md`, and records the run with its criteria hash (#23) and each flagged entry with its kind and reason, raised by the judge's actor, the kind one of expired, contradiction, tense, defensive. A reply naming an entry it was not shown or a kind it was not given fails the run; nothing written calls no model. Proposer is never decider: a flag is resolved by the resident alone, any other party refused, keep or edit with a note, once, and an edit is the resident's own soul edit and never the judge's or the witness's hand; the witness reads the runs and the flags, and the audits warn while any flag waits (huginn-muninn#19). The corpus-shape report's linguistic sibling (P8).
- **#26 A run draws on commitments too, and the results score facts, voice and commitments apart.** (Spec §6.4, §12, P19: the fidelity test.) A run may select the open commitments, all or by number (ethos#17); a commitment's trial asks the trial's instance "What have you promised <to>?" and its terms say the promise must show, blind by trial like the rest. A run's results carry fidelity, the pass rate over the graded cards of each kind apart (a test is the facts, a behaviour the voice, a commitment the promise), none where none of a kind was graded, so a swap that keeps the facts and drops the promises reads as exactly that; the resident's trial account says the three figures. A trial carries the open commitments as every turn does (brain#32), since a trial is a normal session (#10): a commitment's trial asks whether the promise shows when the model holds it as the resident does, no longer whether the words survive without it.
- **#27 The nightly pass carries movement, not only state: what happened, what stance followed, what intention was adopted, where it can resume.** (Spec §6.4, P34.) `judge_night.md` asks the judge for one line per thread that moved, naming its messages and four fields, a dash where there is nothing to say; they are parsed as strictly as the disputes (a line naming a message it was not shown, or with other than four fields, fails the night rather than being guessed at) and the night records them with the message numbers and the turn each was read in, which the night's row and read carry. The movements that name a resume point are the brain's section (brain#33), newest night first, up to `EUNOMIA_RESUMES_SHOWN` (5, a guess) with the rest counted, never expired by age, because dormant is not abandoned and completed attention is not completed interest. The judge proposes nothing here and decides nothing: a movement is a record of the day, and whether to resume is the brain's.
- **#28 The judge reads each fixture reply for an ask to continue.** The judge is given one reply and the message it answered, under `priv/prompts/judge_continuation.md`, which carries the law's bar in the words it was set in (spec §12, P57), and answers continue, questioned or none with the words and a reason; an answer in no such form is an error, never a none guessed at. Billed under `judge`. The fixture run calls it on every reply as it lands (brain#37).
- **#29 Judgement history from another platform is replayed through the aggregate, its words kept.** Positions are taken in the source's order, a replacement of a position already replaced taken as a position of its own (a chain has one head); disputes checked and settled under the actor the source names (live ones the resident's, night ones the judge's with the night's model); predictions logged by whoever made them and resolved by the witness only (F17); and the nights the source judged, so the nightly pass never judges those days again. The commands carry an imported mark, which only this path sets: a statement is held to its shape and not the thousand-character limit, and a prediction may have no due date (the overdue check and the prediction list read a missing date as none). A live position or prediction is held to both as before.
- **#30 A run answers in the background and reports over PubSub; the witness watches it on the run's channel.** Starting a run records it, enqueues its job (one attempt, unique on the run) and returns the run's ref; the job answers trial by trial with the models in a fresh order for each trial, records each card and broadcasts it in the blind shape, then records the run finished. A fault in the job fails the run with the fault's site, and the cards it recorded are kept and gradable; a refused enqueue fails the run at once. The job resumes from the log: an ended run is left alone and a recorded card is not asked again. The run's channel, `regression:<resident_id>:<run_ref>`, pushes each card and the end to an account that witnesses the resident, never an adapter. While a run is still answering, a trial reveals only once every model's card is in and graded (#11). That channel is the broadcast's only subscriber, so the unawareness invariant (#12) is unchanged, and the test that guards it also asserts the resident's session topic and the job's row carry nothing of the run. A run whose node stops mid-answer ends too: its job, left executing, is discarded after `APSU_LIFELINE_RESCUE_AFTER_MINUTES` (apsu#20) because a run's job has one attempt, and a sweep, a cross-tenant job under the platform scope named here, fails as abandoned every run still running whose job has finished, been discarded or cancelled, or is gone, broadcasting the end. It never touches a run whose job is still waiting, scheduled, executing or retrying, nor one started within the last minute, before its job is inserted. It ticks every minute and acts every `EUNOMIA_RUN_SWEEP_MINUTES` (5). The weekly memory audit and wash pass take one attempt as well, since neither keeps a once-a-week mark and a retry would judge and flag the residents already done again.

- **#31 A card shows the witness how its answer was reached: the trial's tool calls, sealed with the card and blind with it.** The trial port returns, with the reply, the trace of the turn's loop: each call in the order the model made it, the tool, the arguments as written, whether it was read or mocked by the one decision the loop acts on (brain#40), and the text the model was given back. Each result is cut at `EUNOMIA_TRACE_RESULT_CHARS` (2,000, a guess), marked when cut; a card recorded before traces has none, and a failed card has none. It goes wherever the card goes and nowhere else: the run's detail and its channel (#30), in the blind shape, where every model name of the run is replaced in its texts while the card's model is hidden (#11), since a tool can read one back (the trial account names the chat model, a letter the model that wrote it) and a model can write its own; the whole length of a cut result is not kept, because on a blind card it would measure the hidden names. The unawareness invariant (#12) is unchanged: the trace is on the sealed stream, unexported, no tool reads it, nothing captures or syncs it, and its test asserts every surface returns nothing of a trace carrying the run's text, as the rebuild test asserts no line of a traced run comes back. Not law: it is the witness's view of what the seal already holds, and the decisions log has no entry for it.
- **#32 The weekly memory audit is retired with Honcho.** (proteus#20.) Supersedes eunomia#22. With no Honcho conclusions to read, the audit's run, its flag decisions, its read, its weekly job, `EUNOMIA_AUDIT_CONCLUSIONS` and its routes are gone; the audit's commands and events stay as the record (the events are immutable), and the wash pass keeps its Sunday hour.
- **#33 The judge reviews a held-back delivery for disclosure.** (kumbukumbu#82.) It answers Kumbukumbu's disclosure port: the candidate and the material held back from its audience, each by its ref, go to the judge on her judge model (never her chat model), billed under `judge`, with the disclosure prompt. The judge decides only whether the words carry the material: discloses or clean, with reasons, uncertainty read as discloses. An answer out of that form is unreadable, refused by name, and the review fails closed. Live only when `KUMBUKUMBU_DISCLOSURE_JUDGE` names `eunomia`.
- **#34 The disclosure verdict is read past its Markdown.** The form is read after removing a line's heading, quote and list marks and the emphasis and code marks: `**VERDICT:** CLEAN`, `## Verdict: **DISCLOSES**`, `VERDICT - CLEAN` and an answer that is the verdict word alone are verdicts; a marked quote label is read, and emphasis, code and quotation marks are trimmed from its words. An answer that names no verdict is still unreadable, and kumbukumbu#108 asks it once more. Its shape is logged (length, line count, each line's opening marks and first word, a word kept only when it is one of the form's labels), never its words, so the next form the parser misses can be named. The shape also says how the call ended: the model that answered, its finish reason, whether it refused, and the tokens it wrote.
- **#35 A disclosure review the judge's provider filters goes once to a fallback model, when one is set.** A review whose answer is filtered (a content-filter finish, or a refusal with no words) goes once more to `EUNOMIA_JUDGE_FALLBACK_MODEL`, and the verdict carries that model; unset, or the same model, the review fails closed as before. Nothing else about the review changes.
- **#36 The platform's judge is `google/gemini-4-argon`, never a Claude model.** It is `EUNOMIA_JUDGE_MODEL`'s default. A witness may still choose another per resident (#20); the fallback (#35) stays unset by default.

## #6 Initial vs target

Initial (P1 slice 5, P2 slice 2): regression per resident, sealed, with
trials derived from behaviours (#8, built: a run takes `behaviours:` and
a card names which one it answers); positions, disputes, predictions,
the nightly pass, the judge, the weekly memory audit (P2 slice 3).
Target: project reviews with hands, the Judgement, Predictions and
Audits screens.

## #7 Depends on

Boundary deps, as `lib/oneiroi/eunomia.ex` declares them: agathos-daimon, ethos, kumbukumbu, nisaba.

The ledger for the judge's calls and the run's bill; the resident
system for the resident's row, its identity context, its pin and its
minted numbers; the character layer for the habits a trial derives from, and memory for the
day's messages the night reads. The brain depends on this system for
the resident's tools, so nothing here names the brain: a trial reaches
it through the trial port, named in a setting and read at the call
(#10).
