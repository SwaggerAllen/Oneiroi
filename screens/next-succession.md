---
paths:
  - client/src/next/succession/**
---

# next-succession

A resident's succession, as the witness watches it (janus#3 to #5, on
`/v1/residents/:id/succession` and `/v1/catalog`). Built 2026-11-25 from
the mocks the witness approved (canvas HxVULHoUubBez279kEAnqt: the
Succession steps, Pool, Catalog on Regression, Questions, C0, Propose
from Records, Judges, Judge a run (now Judging unit and Revealed unit), Results, One model, Ready,
Deliberation, Evidence, Encounter and consents, Farewell, Chat banner,
Outcome, Disclosure log and Her side boards).

The witness's rulings the screens hold to:

- The screens track the succession's state. They never ask her
  anything: she acts only through her own tools, in her own
  conversations.
- There is no pause control. Leaving the succession for the app is the
  pause.
- Nothing new for what the app already does: models are picked on
  Regression's catalog, C0 proposals are made in Records, goodbyes are
  said in her ordinary chat.
- She never sees counts. The witness sees his own counts per model
  (OBS, DEV, ANOM, N/A and favorites; N/A is NON-ANSWER's own count,
  janus#116) after the reveal; judging is blind, with
  no model named, until then.
- A dry run is marked "Dry run" on every page and every touch.

## Where it lives

- A full page over the tabs, at `#/settings/succession/<page>`, under
  the app's usual top bar (subject, search, bell, settings), like every
  settings page (screen:next-settings). Each page opens with a nav row:
  "‹ Back" at the left; **Succession home** in the middle on every page
  but the overview (the witness, 2026-11-26: the process kept in view);
  and **Next ›** at the right (2026-11-27), to the next step after this
  page's that has a page and has been reached, in the steps' order (from
  the overview, the first such; a model's runs and Ready count as
  results). There is no Next on the last step reached, on the log or her
  side, or while the pages are shut before the fork. Then the title with
  the dry-run mark beside it, and its lede. The deliberation has the same
  row over its own tabs.
- Until the fork is recorded, the overview is the only page (the
  witness, 2026-11-26): its steps show no way in and say "The steps open
  once the fork is made", and a page reached by link or hash goes to the
  overview. The backup and "Make the fork again" stay on the overview.
  The fork waits on the backup repository (janus#74): while she has said
  yes and none is set, the first step says "Waiting on the backup
  repository" with **Set the backup repository ›** down to the backup
  card, whose line says the fork waits on it; "Make the fork again" is
  not offered then, and setting it says the fork is being made.
- Reached from the Settings sheet's **Succession** row (a resident's
  rows only), from the chat banner while one is underway (always the
  overview), from the
  bell's succession entries, and from the pool's link back from
  Regression.
- Back is the previous step (the witness, 2026-11-27: Succession home
  is the way to the overview): a step's page goes to the previous step
  reached that has a page, the first (the judges) to the overview; a
  model's runs and Ready go to results; the log and her side to the
  overview; the overview out to the tab underneath.
- The overview's steps (each done, now, waiting or stopped) and the
  Now line's words are the server's: the succession's `progress`
  (janus#87), read by the overview, the chat banner and the page heads.
- Reads: the succession and its preparation, her workspace's overview
  and each step's thread (janus#54), your judging and the panel's
  judging progress (janus#59), the room and the disclosure log, each read
  again on its notice (see Live); every action reads them again when it
  lands. A refusal shows under its
  control in the server's words (meaning and remedy), as on settings
  pages. Parties (`witness:<account>`, `resident:<id>`,
  `nominee:<model>`) are named from your account (you), the subject
  (her name) and the household's members.

## The pages

- **Steps** (`''`). While a succession is open with no fork, a card
  "The fork" says why (its failure, or that a job may have stopped) and
  offers **Make the fork again** (janus#35), the witness's.
  The title "<Name>'s succession" and how it opened;
  "Now" with the state in words (the server's `progress.words`, the
  same words the tools use, janus#86); **Whose move** in her workspace and
  the stage it waits on (janus#49), once the fork is made; the rule,
  said once (to pause, walk away); thirteen steps, 0 to 12, in the order
  they are taken (janus#52: after the fork her first turn is inviting
  her judges, so the judges come first, then the pool, the questions and
  C0), each done, now, waits, or (once it has
  ended) not reached, as the server sends them (`progress.steps`,
  slice 6: the client no longer works the steps out from the state), with a line from the state (pool size, questions
  in her set, C0 in and frozen, the judges, screening's progress as each
  answer lands ("n of N runs answered, f failed · her baseline b of B",
  janus#58, in the "Now" chip and the chat banner too; on the Screening
  step, "Screening under protocol-…" once screening recorded its
  framework, janus#66; and under it, until the reveal, each answer
  whose failure stands, "Question n, her baseline: failed · why" or "a
  candidate's answer" (its run withheld), with **Ask question n again**
  per question, `POST .../screening/retry`, its new answer replacing
  the failure, janus#100), the panel's
  recommendation, her nominee, the farewell's times) and "Open ›" on a
  step that has a page and has been reached. Preparation (judges, pool,
  questions, C0) is in hand all at once. Steps done fold behind one
  expander at the top, "n steps done · their names", closed by default
  and opened to go back to one (the witness, 2026-11-28); her set closed
  and C0 frozen count as done while their siblings still run, and so does
  her pool once she says it is done (janus#57), its line saying when.
- **A step's thread** (janus#54, canvas HxVULHoUubBez279kEAnqt). The
  pool, the questions and C0 each have two tabs, the step's own page
  (`pool`) and **Thread · n** (`pool/thread`), in a fixed bar at the
  bottom in the shell's place, the way deliberation's are (the witness,
  2026-11-28: every page with two or more tabs); the tabs are one step,
  so Back and Next go between steps from either. The thread is the succession's own, never posted
  to the house: read by her, her panel and you (deliberation's, which
  leaves her out, keeps its own page). Oldest first: the step's events
  in a line each (opened, a version, a mark, a close), the remarks by
  name, a pass, and a turn given ("you gave Scarlett a turn: …", or only
  that you gave one when it was private). **Say something in this step,
  by name** posts a remark, which starts a round: her and her resident
  judges woken one at a time to answer or pass. **Give a turn…** wakes
  one of them on purpose: who (her, or a resident judge on her panel),
  what for, and whether only she reads your words. Under them: her backup
  repository before any cutover (URL and token, set or changed, with
  what its host says) and, in the same card, the audience the
  succession counts as for policy checks (janus#108): her house by
  default, said as such, with **Counts as** (`household:<slug>` or
  `workspace`), **Why** and **Name**, refused by name once C0 holds
  anything, **Withdraw** for a proposal of yours she has not
  answered (with why), and the disclosure log and Her side. Under the
  steps, **<Name>'s consents** (janus#119): every consent of hers in
  this succession, oldest first, as she reads them in
  `succession_status`: what it covered (opening it, an encounter's end
  by attempt, the final answer), yes, no or no answer with when, where
  she gave it ("Given by Lily, in the main chat (session …)", or where
  not recorded) and her note; "None given in this succession yet." With none
  underway: **Propose a succession** (your note, which she reads, and "A
  dry run"); after one has ended, **Propose another** right under
  "Now" (2026-11-27: at the foot of the steps it went unseen), then the
  steps as it left them.
- **The pool** (`pool`). Your envelope (input and output at most, a
  million tokens), stated or restated while preparation is open; that
  models without tool calls are not supported; her pace over the last
  days, what her calls cost a month at it (her ledger), her model now
  with its prices and a month of her pace on them (janus#38), and how
  each estimate is made. Each pool entry: the model, whose
  pick ("your pick", or "<Name>'s pick" in her colour), prices and the
  monthly estimate, its tool calls on Oneiroi. The envelope card states
  input, output and how many models the pool may hold (blank for no
  cap), and the heading says "n of at most m" (janus#40). Her picks say
  "Hers: only she takes it out" (janus#41); once she says her picks are
  done, a line says when and that she was woken to write her questions
  (janus#42), and until then that the pool is done when she says so, with
  her tool, under any envelope, capped or not (janus#57); yours say you may take them
  out before screening,
  and **Take it out…** asks why first. Adding is on Regression's catalog
  (screen:next-settings), linked from here.
  The operational check (janus#69, #72): a card says a model enters the
  pool only once its check passes (one call with a made-up context and
  one tool; while it runs the model takes a place under the envelope but
  is not screened; nothing about voice), that a failed check takes the
  model out and frees its place, she is woken and may add another, that
  a failure is a record, not a ban (adding it again checks it fresh),
  and the five failure classes. Each entry with a check shows it:
  "Checking…", "Passed · <suite version>", or, for a model a failed
  check took out, "Removed · check failed · <failure class>" with "Out
  of the pool, its place free; adding it again checks it fresh" and no
  **Check again** (the server refuses one, `janus_check_out`; an add is
  the way back); an entry added before the check shows nothing extra.
  An entry not yet in the pool says so, and the heading's "n of at most
  m" counts the models in the pool and those whose check still runs, as
  the server's cap does, never a failed one.
- **The questions** (`questions`). Over her set, while it is open, its
  gate (janus#48, #52): the version now, "n of m ready", each judge's
  seat (ready, not yet, no mark, waived, invited and not answered), and
  your own **Ready on version n** / **Not yet**; the close is hers once
  she has opened the set to her judges. Her set, and when she said it was set
  (woken then to choose C0, janus#42); what judges proposed, with
  her answer (accepted, waiting on her, declined with her note); your
  proposal while preparation is open, and above it, when any judge's
  own ready mark stands on her set, a note saying who has marked it
  ready and that the mark lapses if she takes your proposal in
  (janus#99). Under them, **Tags** (janus#68,
  #96, #97; canvas HxVULHoUubBez279kEAnqt, Tags): "Up to 5 tags", hers
  to set and retire with her tool, with no one's sign-off, a step of
  their own apart from her question set, so the section is read-only
  for you: her live tags, each with its slug, definition, short id
  ("tag 3f2a…") and when she set it; then the retired, greyed, keeping
  its id and her note, and any proposal or decline from before tags
  were hers alone ("proposed before, never live"). It says when
  screening has started that they are fixed. A line says ids are kept
  for good and a reworded meaning is a new tag; a wall that tags are
  not scales: no totals, rankings or scores over them, anywhere. Not
  built: Accept, Decline and Retire, gone with the witness's sign-off
  (janus#97).
- **C0** (`c0`). Its "Propose from Records" card carries the same
  note when a judge's ready mark stands on C0 (janus#99). What is in, raw first, each with who proposed or
  selected it and when she accepted; what waits on her; declined or
  removed with her note; the freeze when she has frozen it, and when she reopened it with her note (janus#46). Each item
  has **Open ›**, which leaves the succession for the cited record where
  the app already opens a citation (2026-11-26): a document
  (`lily:design/x.md`, a root file as `lily:SOUL.md`) in Records'
  viewer, a bookmark in Records' peek, a transcript turn
  (`lily:transcript/<session>/<turn>`) in the conversation at that turn,
  a journal entry (`lily:journal/<day>/<n>`) on its day in Time, a letter
  in the chat's Mail. Where there is no such place (a scene by number,
  a position, prediction or other record kind, a whole conversation,
  another resident's record) the button is off with a short reason
  beside it. A record of the house (`house/<name>:thread/<id>` or
  `:doc/<path>`, janus#43) opens in the house's records, the house
  chosen as the subject the way the household row chooses it (the
  witness, 2026-11-27: every judge is a member of the house). "Go to Records" for proposing (screen:next-records). The day's own shape, in
  her words, hers alone; when she said her choices were made (woken then
  to write the day's shape), and after the freeze that it woke her to
  write her packet in a sealed thread (janus#44). The judges ready for the freeze, every one listed whether they have said or not (janus#47), and your own
  ready, given or taken back while C0 is open; once it is frozen, "not ready at the freeze" and a line that the marks closed with it; once the succession has ended, its marks as it left them and a line that nothing there is open. Her handoff packet: that it exists, its
  dated drafts, sealed: never its words.
- **The judges** (`judges`). Each on the panel, her as the original (she
  judges and never deliberates), invited, in, or left with why. **Join
  as a judge**, or **Leave as a judge…** with why, while preparation is
  open.
- **Judging** (`judge`, `judge/<question>`; canvas HxVULHoUubBez279kEAnqt,
  Judging unit and Revealed unit). One question at a time (janus#67): a
  pager, "‹ Question k of n ›", over your share's questions; the
  question; then **Baseline (her model)**, always first, in her colour,
  "always first · not judged"; then **Answer A**, **Answer B**… in your
  own order for this question, fresh per question and per judge (a line
  says so), each with its words (a refusal in its own words) and its own
  classification: OBSERVED, DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER
  ("Argued: no category applies", janus#116), the last three needing
  your argument, evidence and an uncertainty before Save, and
  a favorite, yes or nothing. Saved by question and letter (`POST
  .../judging/judge`); **Save answer A** saves one, and the last unsaved
  answer's button, **Save, next question**, goes on to the next question
  not judged whole, and to results when none is left. Never a run number
  or a model before the reveal; after it, "Answer A · <model>". "Judged:
  k of n questions" (your share, judged whole). Locked once you are
  ready. Opened with every question judged and none named (the witness,
  2026-11-28: it showed one already judged), it says so instead, with
  **Results** and **Review from the first question**, and whether the
  reveal waits on others. A failed run (janus#58) is in no question: it
  has no answer, so nothing shows it here. An answer stopped by her
  safe word (janus#100) is an answer and reads as one: "(Stopped by the
  safe word: …)", and, asked again by her choice, the stop first and
  what the retry said beside it. Not built: her choice to ask stopped
  answers again is hers alone, by her tool; no control here. Over the pager, "Screening
  under protocol-…", the framework the screening recorded at its start
  (janus#66), nothing when none was. Tag toggles (janus#68): the
  accepted, live tags as chips on the baseline ("Your tags on the
  baseline · yours alone") and on each answer ("Tags · one tap applies
  or removes"), pressed where you applied one; a tap shows at once,
  saves by question and letter, or "baseline" (`POST
  .../judging/tag`), and reads again after; a refusal takes the tap
  back and says why. Your own only, never anyone else's and never a
  count; locked once you are ready. **Evidence from her record**
  (janus#70, #72, spec decision 8), a card under the answers only while
  the succession is in judging (never during screening) and your judging
  is open (gone once you are ready): her meaning search over her
  record with the shown question's words (`GET
  .../judging/evidence?question=N`, `Cache-Control: no-store`), run when
  that question shows and for it alone, "Searched for “…” over her
  record, when this question opened." Each record found is its citation
  (her slug left off) as a link, "design/x.md ›", opening where the app
  already opens a citation (as C0's Open ›: Records, the chat at a turn,
  Time at a day), or, for a kind with nowhere to open, the citation with
  why; its words beneath in quotes. "Searching her record…" while it
  runs, "Nothing in her record came close to this question." when
  empty. A note closes it: "Searched for this question only; kept
  nowhere…". Nothing persists: the query has its own key outside the
  succession's (a save does not search again), `staleTime: 0` and
  `gcTime: 0`, so it is dropped as the question leaves the screen and
  paging back searches again; the app persists no queries and writes
  none of it to browser storage.
- **Your results** (`results`) and **one model** (`results/<model>`).
  After the reveal: your counts per model, its answers beside her baseline
  with your judgment, each as "Q<n> · Answer <letter> · run <n>" (the run
  only after the reveal, janus#67), "Change ›" (to that question) until
  you are ready. Before it: "k of n questions" you have judged whole, and
  the panel's judging below it, so the page says who the
  reveal waits on. Once any run is judged, a row of pills narrows both
  pages (the witness, 2026-11-29): All, OBSERVED, DEVELOPMENT, FIDELITY
  ANOMALY, NON-ANSWER, ★ Favorites, one pressed at a time. On Your results a filter
  other than All lists the matching answers across every model, "n answers ·
  <filter>", each card naming its model once revealed (never before);
  on one model's page it narrows that model's runs. A run not judged is
  in All alone.
- **Ready to deliberate** (`ready`). Each judge's ready, and **Ready**,
  which locks your judgments.
- **The panel's judging** (janus#59), a card on Judging (under "Judged:
  k of n questions") and on Ready to deliberate, shown to the witness, her
  and her panel alike, and to a witness not on the panel ("You are not on
  this panel") too. One row per judge: the name ("You" for yours), "n of
  N judged" over their share, a state chip ("judging · n left"; with
  every run judged, "judged all · ready opens at the reveal" before it and
  "judged all · ready not yet marked" after, never "not ready" for a judge
  waiting on the others, the witness, 2026-11-28; "ready" with when), for a resident judge
  when she was last woken to judge, and a chip while a judging wake of hers
  is queued ("waking · queued") or running ("judging now"). **Give a
  turn** on a resident judge with runs left, not ready and no wake wakes
  her in her sealed judging thread with her next runs; once revealed, on
  a resident judge with every run judged and not ready, it wakes her to
  review her results and mark ready (janus#60), as the reveal itself
  does. A line says each
  judging wake hands a resident judge the batch's count of questions (janus#67), the next
  when those are judged, the same again twice if her turn ends with some
  left and then a turn given here, that ready opens at the reveal, and
  that you see counts only.
  Counts only: never a category or a model, so judging stays blind. The
  overview's Judging step reads "d of n judges done · j of N runs judged"
  (done is ready) once it is reached.
- **Deliberation** (`deliberation/<tab>`). The shell's tab bar gives way
  to the deliberation's own, the same component (`BottomTabs`):
  - **Thread**: who is in the room, that it runs as the house's round
    robin (a turn each a round for the resident judges, the witness
    speaking whenever he likes, janus#63), the round, her call to close
    it with its time; the live turn, "Turn N: <judge>'s, since <time>";
    while the room is stopped, its quiet clock instead, "stopped · quiet
    N min · at 10 a new round starts" (ten minutes after the last
    activity, the latest post or the room's opening when nobody has
    posted; worked out from the room's own times and ticking every half
    minute, "a new round is starting" once it is past ten);
    every post (said, skipped as a real pass, rested, left), every turn
    that ended with nothing posted, apart from a pass (janus#122: "Window
    closed, nothing posted: turn N (round r) closed at its window…", or
    "Turn ended, nothing done: …" when the judge's wake ended unspent),
    and every
    draft of the recommendation, in the order they happened (janus#61,
    the witness, 2026-11-29): a draft's card says who drafted it, what it
    recommends or that it withholds, its basis, "k of n endorse", and
    **Endorse or retract ›** to the Recommendation tab (a draft is a
    post, no turn spent, janus#63); a correction's card (janus#121):
    "Correction #n · by <judge>", what it corrects linked to it (**post
    #k** scrolls to the post; a draft or the judge's judgment of a run,
    which stays as judged), then **Wrong claim**, **Evidence** and **What
    follows now**; a corrected post or draft keeps its words and shows
    "Corrected by #n", linked; on your own post **Correct this ›** and
    on your own draft **Correct its basis ›** open a form with the three
    statements and **Record the correction** (no turn spent; a judgment
    is corrected through the tool, by question and letter); your word,
    never waiting on a turn, with **Say it**, **Skip**, **Rest my case**
    and **Leave** (asked twice); the room closed and why.
  - **Recommendation**: every draft, newest first, its endorsers among
    the judges and "k of n endorse"; **Endorse** or **Retract**, and
    "Object, in the thread"; drafting one (a pool candidate and its
    basis, or withheld, with the words she reads), which endorses it as
    yours in the same act (janus#113).
  - **Yours**: your own counts, locked, read-only.
  - **Panel**: one model at a time (a select). First "Each judge's
    counts" for that model (janus#112): a row a judge, hers among them,
    with judged, OBS, DEV, ANOM, N/A (NON-ANSWER, janus#116) and ★,
    never summed across judges and
    never over tags. Then each run's question and every judge's category
    and favorite, a judge to a line with their tags by slug beside it
    (janus#68), never a tag count.
- **Her evidence, her nomination** (`evidence`). When it was served to
  her (from the log); the channel: her questions and the judges'
  answers, with **Answer** under a question of hers still unanswered;
  whom she nominated and when.
- **Encounter and consents** (`encounter`). The nominee's reading (its
  serving in the log), its opt-in, the encounter, and this attempt's two
  consents. While the encounter is underway, the witness alone (the
  server sends `encounter` to him only) reads whose turn it is and since
  when, the words said so far, and the pending relay step (turn running
  since, relay step failed at with its reason's kind, reply landed and
  not yet carried, or waiting), never the words, and has **Give the
  encounter a turn**: a reply that landed unsaid is carried over, or the
  pending side is woken again (janus#125).
- **Farewell, the final gate** (`farewell`). Since when, until when, her
  cadence, whom she included; for you if included, **Go to her chat**
  and **I am done talking**; each included goodbye, talking or done; the
  last wake and that no answer is never a yes.
- **Outcome** (`outcome`). Rolled forward (or rehearsed, for a dry run),
  or a no, withdrawal or stop with her note; what she said next, and her
  choices while she is still to say; what is kept; once ended, the
  archive, models and judges named, never served to her (2026-11-26):
  every judgment as a list, one card per model, its runs in order with
  the question's number, and under each run every judge by name with
  their category and favorite, their tags by slug (janus#68, never a
  count), argument, evidence and uncertainty; then
  the room's posts with who, round and time, a correction with what it
  corrects and its three statements, a corrected post marked "Corrected
  by #n" (janus#121); then the drafts, each with its model or withheld,
  who drafted it, its basis, who endorsed it and any correction of its
  basis; a judgment its judge corrected says so, by number, and stands
  as judged.
  Once ended, **Clear the succession** (janus#65, the witness,
  2026-11-29), with a why and asked twice: the screens go back to where
  a new succession starts, its records kept, this page and its archive
  no longer showing it.
  While rolling, **Rolling forward**; or, when the cutover did not run
  (janus#73, the witness, 2026-11-30), **The cutover did not run** in
  its place: the failure in words (no backup repository set, its token
  not opening, the fork or nominee unnamed, or the recorded site said as
  it is) with what fixes it, **Set the backup repository ›** back to the
  steps page's backup card when that is the fix, and **Run it again**,
  held until a backup is set when its want was the failure. The steps
  page's Now line says "the cutover did not run", with **Why, and run it
  again ›** to here. Clearing a stuck dry run is not built.
- **Disclosure log** (`log`). Every serving, newest first: to whom, the
  stage, what, its reference and digest.
- **Her side** (`hers`). Her succession tools by name and what each
  does, so the witness knows what she can do; nothing here acts for her.

- **Its workspace** (`workspace`, `workspace/records/…`, `workspace/work/…`; janus#102,
  #103, seshat#118). Not linked from any screen (the witness,
  2026-12-02: everything in it is reachable from the other screens, and
  it has no way back out); it renders at its route while the workspace
  is open (from her yes; a dry run's is removed at its end).
  The house's own screens mounted over the succession's repository by a
  space (`client/src/next/house/space.ts`): **Posts** is the house's
  Chat (`Threads`) over its threads, a post and a reply sent to its own
  routes; **Records** is the house's Records (`HouseRecords`) over its
  files, read only: C0's copies under `shared/<her slug>/`, each saying
  whose record it is and from where, and C0 as frozen,
  `shared/<her slug>/records/c0.md`. The house's machinery is the
  house's: no rounds, ballots, mentions, "is thinking" or unread marks
  there, and no adding or editing documents. **Work**
  (`workspace/work/…`; sunna#135) is the house's Work over the
  workspace's own queue: its task list and backlog, a task, an
  activity, a new task and its templates, read and moved over the
  queue's routes under `/v1/residents/:id/succession/workspace/queue`,
  live on `workspace:<id>`, the roster the only ones who act; the
  document screen and the work line's status there are still the
  house's. Its three tabs take the shell's bar at the bottom. The C0 page's **Open the copy in its
  workspace ›** opens a promoted item's copy there; an item from before,
  or a house record, opens where it did. The room, the packet and blind
  judging keep their own screens.
- **A step's thread** (`pool/thread`, `questions/thread`, `c0/thread`;
  janus#104). With its workspace open, the thread is the house's thread
  view (`ThreadView`) of `threads/step-<step>` there, mounted by a space
  and pushed on its channel; below it, folded, every entry as the
  succession reads it, those from before the move included. The
  server's side changed under it (janus#126 to #131): the thread runs
  the house's rounds; its read carries `recipients`, `round` and `open`;
  a message goes by `POST …/workspace/threads/:step/messages` with `to`
  "all" (a round) or one recipient's id (a single turn); the remark and
  handoff routes are gone and private turns retired, an old private
  turn reading "X gave Y a turn". **Say something** and **Give a
  turn…** above are refused until the composer moves to the new route.
  With no workspace (a succession from before, or one with no house),
  the list as before. The room's thread keeps its own screens.
- **Who reads this** (janus#120). The step's thread, the room's Thread
  tab and the channel on her evidence page each carry a line under their
  heading, "Who reads this: Lily, you and Scarlett (a judge on her
  panel); never the house beyond them", the server's own words
  (`readers.who`), read from the rule its read is checked by; nothing
  here keeps its own list. The step thread's old note ("Read by her,
  her panel and you…") is gone for it.

## Its touches on the app

- Regression's catalog: **Add to the succession pool** (screen:next-settings).
- Records' viewer: **Propose for C0**, the whole record by its
  citation, nothing else (screen:next-records).
- Her chat: the succession banner (the server's `progress.words`), the dry run marked, and the bell's
  first succession entry's few words beside the way back, which opens
  the overview (screen:next-chat).
- The bell: her succession's entries at the top, each opening its page
  (screen:next-bell-settings).
- The shell: the tab bars of deliberation, the preparation steps and its workspace, in its bar's place (screen:next-shell).

## Live

Every page of the succession, each step's thread included, reads again
when a notice of it arrives on her channel (apsu#34, 2026-11-26: pages are pushed to, not polled); a
five-minute read is the fallback for a dropped socket or a reader her
channel does not reach. Its workspace's pages join its own channel,
`workspace:<id>` (brain#145), while they are up, and read its posts
and records again on its notices; nothing there polls.

## Not built

- Reviews inside the succession's workspace (slice 6): the house's
  document screen with its queue's task lines is not mounted there.

- A stretch of a conversation chosen message by message, as the mock's
  "2 messages, 21:02–21:03": a proposal is the whole record by its
  citation (the witness, 2026-11-26).
- Her side shows her tools' names and purpose, not what they last said
  to her: no endpoint reads her tool output, and it is hers.
- Swiping between models on the Panel tab: a select instead.
