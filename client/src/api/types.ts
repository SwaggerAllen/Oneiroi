// The shapes the JSON surface answers with (spec §2). A shape whose
// schema the server carries (apsu#45, apsu#49: a `*JSON` module says
// what it is) is generated into `./generated.ts` by `mix
// oneiroi.client_types` and re-exported here whole; the suite fails
// while the generated file is not what the server's schemas render.
// What is still written by hand below is a request body, a client-side
// union, or a shape apsu#49 lists as kept, each with its reason there.

export type * from './generated';
// The generated shapes the hand-written ones below are built from.
import type {
  Readers,
  RegressionTest,
  RunState,
  ThreadEntry,
  ThreadRecipient,
  ThreadRound,
  SnapshotState,
  StepNoThread,
  WorkParallel,
  WorkQueue,
  WorkRun,
  QueueQuestion,
  QueueReset,
} from './generated';

// A regression test's three texts, the body that writes or changes one.
export type TestTexts = Pick<RegressionTest, 'prompt' | 'passes_if' | 'fails_if'>;

// What the run's channel pushes when the run ends (eunomia#30): a
// channel payload, not an HTTP answer, so no route's schema carries it.
export interface RunEnd {
  state: Exclude<RunState, 'running'>;
  cards: number;
}

// Plugins, kinds and routes are generated (apsu#49: OneiroiWeb.PluginJSON,
// KindJSON, RouteJSON); what is defined here is the request a definition
// sends.
export interface RouteDefinition {
  key: string;
  label?: string;
  prompt: string;
  profile: string;
  kind: string;
  note?: string;
}

export interface KindDefinition {
  kind: string;
  label?: string;
  cites?: boolean;
  has_status?: boolean;
  removable?: boolean;
  approvable?: boolean;
  ask?: string;
  note?: string;
}

// ---- the house queue (sunna#80, lily:design/queue-ia rev 5) ----
// Its answers are generated (apsu#49, OneiroiWeb.QueueJSON and
// DocumentContextJSON, ThreadsJSON); what is defined here is what the
// client sends.

/** One entry as the arrangement sends it. */
export type BacklogArranged = { batch: number; tasks: number[]; open: boolean } | { task: number; open: boolean };

/** An entry of a layer edit (sunna#85): an existing activity by id, or a new one's spec. */
export type QueueEditEntry = { id: string } | (Partial<QueueEditFields> & { id: string }) | (QueueEditFields & { name: string });

/** What a pending activity's entry may change, and what a new one carries. */
export interface QueueEditFields {
  type: string;
  assignee: string;
  artifact: string | null;
  destination: string | null;
  action: string | null;
  optional: boolean;
  throwback: string | null;
}


// ---- Questions as their own object (task #54, sunna#197) ----
// The question and the task page's `questions` are generated
// (QueueQuestion, QueueQuestionListed); what is defined here is what the
// client sends.

/** A question's status (sunna#197): only these. */
export type QueueQuestionStatus = QueueQuestion['status'];

/** What the questions list read filters by: an answerer (an assignee or `me`), a task, statuses. */
export interface QueueQuestionsFilter {
  answerer?: string | null;
  task?: number | null;
  status?: QueueQuestionStatus[];
}

/** An ask (sunna#197): beside `asks`, to `answerer`, the decision and a required lean; `supersedes` makes it a supersession. */
export interface QueueAsk {
  asks: string;
  answerer: string;
  decision: string;
  lean: string;
  subject?: string;
  discussion?: string;
  supersedes?: string;
}

// No `route`: a question is routed by its own move (`routeQuestion`), and the activity route is refused (sunna#197).
export type QueueMove = 'take' | 'finish' | 'skip' | 'block' | 'reopen' | 'own_layer' | 'hand_off' | 'fail' | 'assign' | 'decide' | 'runs_back' | 'attach_pr' | 'unwaive';

// ---- Task #56 (sunna#198 to #207) ----
// The task, its page, its merge pass and its resets are generated
// (OneiroiWeb.QueueJSON); what is defined here is what a reset sends.

/**
 * A reset's body (sunna#205, #206): an optional reason, blank or absent
 * for none, at most 4,000 characters. A template reset may name the
 * house template to reset onto (sunna#205, amended 2026-12-11), sent only
 * when it is not the task's own; never `""`.
 */
export interface QueueResetBody {
  reason?: string;
  template?: string;
}

/** A reset as the page lists it: `template_before` (sunna#205, amended) is the server's from this change, the template the task had before (null for none); absent from a server before it. */
export type QueueResetSeen = QueueReset & { template_before?: string | null };

// ---- Succession (janus#3 to #5, screen:next-succession) ----
// The succession's answers are generated (apsu#49, OneiroiWeb.SuccessionJSON);
// these three stay by hand: a client-side union of bell kinds, the party
// string alias, and a path parameter.

/** The bell's succession entries (needs_you), which the server sorts first. */
export type SuccessionNeed =
  | 'succession_envelope'
  | 'succession_backup'
  | 'succession_judge'
  | 'succession_results'
  | 'succession_room'
  | 'succession_question'
  | 'succession_goodbye'
  | 'succession_screening_failed';

/** A party to a succession: `witness:<account id>` or `resident:<resident id>`. */
export type Party = string;

// The steps a thread is read for (client#23, janus#138); `StepNoThread` is the server's (generated).
/** A step thread that takes messages (janus#54; client#23 adds the judges, screening, results, her evidence, the farewell and the outcome). */
export type ThreadStep = 'pool' | 'questions' | 'c0' | 'judges' | 'screening' | 'results' | 'evidence' | 'farewell' | 'outcome';
/** Every step a thread is read for: the open ones, and judging and the encounter, which answer that they have none (client#23). */
export type ThreadRead = ThreadStep | 'judging' | 'encounter';

// ---- A step thread's recipients and its message (client#18) ----
// The parts are the server's schemas (janus#129, gaia#64, generated);
// the response's envelope is written here, as the other reads' are.

export type StepRecipient = ThreadRecipient;
export type StepRound = ThreadRound;
/** One entry of a step thread, read from the thread itself: `by` is who wrote it, in words. */
export type StepEntry = ThreadEntry;

/** A step's thread as `GET .../workspace/threads/:step` answers it. */
export interface StepThreadView {
  entries: StepEntry[];
  readers?: Readers;
  /** Who a message may go to; empty while the thread is closed. */
  recipients?: StepRecipient[];
  round?: StepRound;
  /** Whether the thread takes messages now. */
  open?: boolean;
}

/** What `GET .../workspace/threads/:step` answers (client#23): the thread, or that the step has none. */
export type StepThreadAnswer = StepThreadView | StepNoThread;

/** Where a message goes (the composer's Send to): `all` starts a round, a resident's id wakes only her. */
export type SendTo = 'all' | string;

// ---- A resident's snapshot, and the platform's residents (client#25) ----
// The server's schemas (agathos-daimon#70, #71, apsu#53), generated.
export type SnapshotFound = SnapshotState;

// ---- Her work line's parallel runs (house task #27: sunna#162, #165, #166, #169) ----
// The server's schema carries them (`generated.ts`); these names stay
// for the screens that read them.

/** One live run on her line (sunna#169): oldest first; its run id is its conversation's key. */
export type WorkLineRun = Omit<WorkRun, 'progress'> & { progress?: WorkRun['progress'] };

/** How many runs her line may hold at once (sunna#162). */
export type WorkLineParallel = WorkParallel;

/** Her work line as `GET /v1/residents/:id/work` answers it; task 27's
 * fields optional, since a server from before the deploy sends none and
 * the line then reads its `running_*` fields (the oldest live run) alone. */
export type WorkLine = Omit<WorkQueue, 'runs' | 'parallel' | 'money'> & {
  runs?: WorkLineRun[];
  parallel?: WorkParallel;
  money?: WorkQueue['money'];
};

/** A run a stop paused, as the bell's work-stopped entry lists it (brain#167). */
export interface PausedWorkRun {
  task: number;
  act: string;
  title: string;
}

// ---- HAND-WRITTEN UNTIL GENERATED: memory reports (task #3, seshat#134 to #141, gaia#67, #68) ----
// Written from the task's contract while the server's schemas (PR #243)
// are not yet generated into `./generated.ts`. Every name below is the
// generated one, so a local declaration here shadows the star export
// above; once `mix oneiroi.client_types` has run on the merged branch,
// delete this whole block (to the END marker) and the generated shapes
// take over unchanged. `NeedsYouEntry`, `WaitingOnHerEntry`,
// `FeedbackReport` and `TriagedReport` are the generated ones widened by
// what the contract adds to them.
import type {
  FeedbackReport as GeneratedFeedbackReport,
  NeedsYouEntry as GeneratedNeedsYouEntry,
  TriagedReport as GeneratedTriagedReport,
  WaitingOnHerEntry as GeneratedWaitingOnHerEntry,
} from './generated';

/** What the platform got of a memory report (gaia#67, #68): the bare entry when restricted, the account null when withheld. */
export interface MemoryReportSent {
  memory_kind: 'correction' | 'not_found';
  reason: string;
  other: string | null;
  /** "a restricted record" when the subject is restricted (gaia#68). */
  record_kind: string;
  day: string;
  body: string | null;
  restricted: boolean;
}

/** One place looked, of a not-found report: a citation, or a search named by hand. */
export interface MemoryLooked {
  cited: string | null;
  named: string | null;
}

/** A memory report filed (seshat#134): a correction or a not-found, hers or his, with what the platform got. */
export interface MemoryFiling {
  number: number;
  kind: 'correction' | 'not_found';
  subject: string | null;
  record_kind: string | null;
  how: 'in_place' | 'annotation' | 'revision' | null;
  base: string | null;
  version: string | null;
  old: string | null;
  new: string | null;
  reason: string;
  other: string | null;
  account: string;
  what: string | null;
  looked: MemoryLooked[];
  found: string | null;
  report: MemoryReportSent;
  notice_to: 'witness' | 'resident' | null;
  proposal: number | null;
  filed_by: 'resident' | 'witness';
  filed_at: string;
}

/** His correction of a record of hers, which waits on her answer (seshat#136). */
export interface MemoryProposal {
  number: number;
  subject: string;
  record_kind: string | null;
  how: string | null;
  base: string | null;
  old: string;
  new: string;
  reason: string;
  other: string | null;
  account: string;
  proposed_by: 'witness';
  proposed_at: string;
  state: 'open' | 'accepted' | 'declined';
  filing: number | null;
  answer_note: string | null;
  answered_at: string | null;
}

/** A correction's or a write's notice (seshat#139), to one party; its read state is shown to its two parties alone. */
export interface MemoryNotice {
  id: string;
  kind: 'correction' | 'write';
  to: 'witness' | 'resident';
  filing: number | null;
  subject: string | null;
  record_kind: string | null;
  reason: string | null;
  path: string | null;
  hash: string | null;
  at: string;
  read_at: string | null;
}

/** A person's consent for a domain of their own life (gaia#68). */
export interface MemoryConsent {
  person: string;
  domain: string;
  given: boolean;
  at: string;
}

/** `GET /v1/residents/:id/memory-reports`: the filings, his proposals, the notices both ways, the consents and the closed reason lists (seshat#138). */
export interface MemoryReports {
  filings: MemoryFiling[];
  proposals: MemoryProposal[];
  notices: MemoryNotice[];
  consents: MemoryConsent[];
  reasons: { correction: string[]; not_found: string[] };
}

/** `GET /v1/residents/:id/memory-reports/:number`: a filing read whole, the platform report as sent and its status, and its notice. */
export interface MemoryReadback {
  filing: MemoryFiling;
  report_text: string;
  report_number: number | null;
  report_status: 'new' | 'in_work' | 'resolved' | 'closed' | 'not sent yet';
  report_note: string | null;
  notice: MemoryNotice | null;
}

/** What a correction sends: `version` is the version he was shown (seshat#135); `confirm` the preview's. */
export interface MemoryCorrection {
  subject: string;
  version: string;
  old: string;
  new: string;
  reason: string;
  other?: string;
  account: string;
  confirm?: string;
}

/** What a correction answers: a preview to confirm, his own filed, or hers proposed. */
export interface MemoryFilingAnswer {
  state: 'preview' | 'filed' | 'proposed';
  how: 'in_place' | 'annotation' | 'revision' | 'proposal';
  preview: { report: MemoryReportSent; text: string; confirm: string } | null;
  filing: MemoryReadback | null;
  proposal: number | null;
}

/** `GET …/memory-reports/annotations?subject=`: a record's annotations, oldest first, and the version a correction binds to (null when not correctable). */
export interface MemoryAnnotations {
  subject: string;
  version: string | null;
  annotations: MemoryFiling[];
}

/** A memory report as the operator reads it (gaia#67, #68): never the private words, a path, a citation or a traversal. */
export interface MemoryReportDescription {
  kind: 'correction' | 'not_found';
  reason: string;
  other: string | null;
  record_kind: string;
  day: string;
  restricted: boolean;
  text: string;
}

/** The bell's entries, with a correction's notice (seshat#139) on the records screen. */
export type NeedsYouEntry = Omit<GeneratedNeedsYouEntry, 'kind' | 'screen' | 'about'> & {
  kind: GeneratedNeedsYouEntry['kind'] | 'memory_notice';
  screen: GeneratedNeedsYouEntry['screen'] | 'records';
  about: GeneratedNeedsYouEntry['about'] & { filing?: number; record_kind?: string };
};

/** What waits on her, with his correction proposals and the notices of his corrections and writes (seshat#136, #139). */
export type WaitingOnHerEntry = Omit<GeneratedWaitingOnHerEntry, 'kind' | 'screen' | 'about'> & {
  kind: GeneratedWaitingOnHerEntry['kind'] | 'memory_proposal' | 'memory_notice';
  screen: GeneratedWaitingOnHerEntry['screen'] | 'records';
  about: GeneratedWaitingOnHerEntry['about'] & { kind?: string; filing?: number; subject?: string; reason?: string; record_kind?: string };
};

/** A platform report, with the memory report kind (gaia#67). */
export type FeedbackReport = Omit<GeneratedFeedbackReport, 'kind' | 'body'> & {
  kind: GeneratedFeedbackReport['kind'] | 'memory_report';
  body: string | null;
  memory: MemoryReportDescription | null;
};

/** A platform report as the operator reads it, with the memory report kind (gaia#67). */
export type TriagedReport = Omit<GeneratedTriagedReport, 'kind' | 'body'> & {
  kind: GeneratedTriagedReport['kind'] | 'memory_report';
  body: string | null;
  memory: MemoryReportDescription | null;
};
// ---- END HAND-WRITTEN UNTIL GENERATED: memory reports ----
