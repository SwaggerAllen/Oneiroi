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
  QueueActivity,
  QueueOverview as GeneratedQueueOverview,
  QueueTask as GeneratedQueueTask,
  QueueWaiting as GeneratedQueueWaiting,
  QueueTaskPage as GeneratedQueueTaskPage,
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

export type QueueMove = 'take' | 'finish' | 'skip' | 'block' | 'reopen' | 'own_layer' | 'hand_off' | 'fail' | 'assign' | 'decide' | 'runs_back' | 'attach_pr' | 'route' | 'unwaive';

// ---- Task #56 (sunna#198 to #207): hand-written to the 56.8 contract ----
// The server's QueueJSON carries these once the build merges; until
// `generated.ts` is regenerated from it, the task and its page are
// written here, by hand, to the contract, and a local name wins over the
// generated `export type *`. Swap them for the generated shapes then.

/** A task of the house queue, with its merge pass's counts (sunna#203, #205). Hand-written to the task #56 contract. */
export type QueueTask = GeneratedQueueTask & {
  /** The template version it was opened from or reset onto (sunna#90, #205); old tasks keep the one read when they opened. */
  template_version: number | null;
  /** On a doc-to-pr version with resolve-conflicts, so in the merge pass (sunna#198, #199). */
  resolve_conflicts: boolean;
  /** Returns for conflict or failing checks since the last release (sunna#203). */
  bounces: number;
  /** The third return escalated it to the witness (sunna#203). */
  escalated: boolean;
};

/** The house queue's overview, its tasks carrying task #56's fields. Hand-written to the task #56 contract. */
export type QueueOverview = Omit<GeneratedQueueOverview, 'tasks'> & { tasks: QueueTask[] };

/** Waiting on me, its owned tasks carrying task #56's fields. Hand-written to the task #56 contract. */
export type QueueWaiting = Omit<GeneratedQueueWaiting, 'owned'> & { owned: { next: QueueActivity | null; task: QueueTask }[] };

/** Why a pull request was returned, refused by the merge pass, or its checks re-run (sunna#201, #204). Hand-written to the task #56 contract. */
export type QueueMergeReason = 'conflict' | 'failing_checks' | 'behind_staging' | 'head_mismatch' | 'checks_not_green' | 'blocked' | 'mergeability_pending' | 'mergeability_unresolved' | 'rerun';

/** One return, refusal or re-run the merge pass wrote on the task (sunna#201, #204): `words` is the server's line, shown as given. Hand-written to the task #56 contract. */
export interface QueueMergeFact {
  kind: 'return' | 'refusal' | 'rerun';
  reason: QueueMergeReason;
  pr: string;
  /** The head read; on a return, the head that lost approval. */
  head: string | null;
  approved_head: string | null;
  /** The base its approvals were given on. */
  approved_base: string | null;
  /** Staging's tip it failed against. */
  failed_base: string | null;
  /** The new head awaiting review, once there is one. */
  new_head: string | null;
  new_base: string | null;
  /** The pull request that merged ahead, when known. */
  ahead: string | null;
  /** The bounce count after this fact. */
  bounces: number;
  /** This return escalated instead of reopening resolve-conflicts. */
  escalated: boolean;
  /** A re-run: the Actions run ids re-run. */
  runs: number[];
  words: string;
  at: string;
}

/** The resolution range-diff's four endpoints (sunna#202), the as-built and PR reviews' main evidence after a return. Hand-written to the task #56 contract. */
export interface QueueRangeDiff {
  old_base: string;
  old_head: string;
  new_base: string;
  new_head: string;
  /** `git range-diff <old_base>..<old_head> <new_base>..<new_head>` */
  command: string;
}

/** A task's merge pass as its page reads it (sunna#201 to #204); null for a task not on the new version. Hand-written to the task #56 contract. */
export interface QueueMerge {
  /** The newest fact, shown beside resolve-conflicts. */
  latest: QueueMergeFact | null;
  /** Every fact, oldest first. */
  facts: QueueMergeFact[];
  bounces: number;
  escalated: boolean;
  /** The escalation question's act id, while it is open. */
  escalation: string | null;
  range_diff: QueueRangeDiff | null;
}

/** One reset of the task by a witness (sunna#205, #206): the live record at the click and what it touched. Hand-written to the task #56 contract. */
export interface QueueReset {
  kind: 'template' | 'documents';
  at: string;
  actor_kind: string;
  actor_id: string | null;
  reason: string | null;
  template: string | null;
  version_before: number | null;
  version_after: number | null;
  /** The live record at the click, each activity. */
  record: (Pick<QueueActivity, 'act_id' | 'name' | 'type' | 'status' | 'assignee' | 'pin' | 'note' | 'slot' | 'artifact'> & { decision: 'approved' | 'changes' | 'declined' | 'waived' | null })[];
  /** Each filled slot's citation at the click. */
  slots: Record<string, string>;
  /** The documents and pull requests detached. */
  detached: string[];
  cancelled: { act_id: string; holder: string }[];
  closed: { act_id: string; answerer: string }[];
  /** Every old activity id the rebuild replaced. */
  removed: string[];
}

/** One task's page, with its resets and its merge pass (sunna#198 to #207). Hand-written to the task #56 contract. */
export type QueueTaskPage = Omit<GeneratedQueueTaskPage, 'task'> & {
  task: QueueTask;
  /** Oldest first. */
  resets: QueueReset[];
  merge: QueueMerge | null;
};

/** A reset's body (sunna#205, #206): an optional reason, blank or absent for none, at most 4,000 characters. */
export interface QueueResetBody {
  reason?: string;
}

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
