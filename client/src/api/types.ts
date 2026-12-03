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

export type QueueMove = 'take' | 'finish' | 'skip' | 'block' | 'reopen' | 'own_layer' | 'hand_off' | 'fail' | 'assign' | 'decide' | 'runs_back';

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

// HAND-ADDED for claude/house-136 (client#23, janus#138 on): to be
// replaced by the generated shapes once the server's schema carries
// them; reconciled at merge.
/** A step thread that takes messages (janus#54; client#23 adds the judges, screening, results, her evidence, the farewell and the outcome). */
export type ThreadStep = 'pool' | 'questions' | 'c0' | 'judges' | 'screening' | 'results' | 'evidence' | 'farewell' | 'outcome';
/** Every step a thread is read for: the open ones, and judging and the encounter, which answer that they have none (HAND-ADDED, client#23). */
export type ThreadRead = ThreadStep | 'judging' | 'encounter';
/** The read's answer for judging and the encounter (HAND-ADDED, client#23): no thread, and why in plain words. */
export interface StepNoThread {
  thread: false;
  why: string;
}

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

/** What `GET .../workspace/threads/:step` answers (HAND-ADDED, client#23): the thread, or that the step has none. */
export type StepThreadAnswer = StepThreadView | StepNoThread;

/** Where a message goes (the composer's Send to): `all` starts a round, a resident's id wakes only her. */
export type SendTo = 'all' | string;

// ---- A resident's snapshot, verified or rebuilt (client#25, agathos-daimon#70 on) ----
// HAND-ADDED for claude/house-136: the answers of `POST
// /v1/ops/residents/:id/snapshot/verify` and `.../rebuild`, to be
// replaced by the generated shapes once the server's schema carries
// them; reconciled at merge.

/** The saved snapshot as a verify found it: none, or its version and whether it decodes. */
export interface SnapshotFound {
  present: boolean;
  version: number | null;
  decodes: boolean;
  /** Why it would not decode, when it would not. */
  error: string | null;
}

/** One field where the snapshot and the rebuilt state differ, in shape and size only, never her words. */
export interface SnapshotDifference {
  field: string;
  detail: string;
}

/** A verify's answer (HAND-ADDED): the state folded from the whole stream in memory, against the saved snapshot. Nothing written. */
export interface SnapshotVerify {
  resident_id: string;
  snapshot: SnapshotFound;
  /** The stream's head version. */
  head: number;
  events_folded: number;
  ms: number;
  /** Null when there is no snapshot or it does not decode. */
  matches: boolean | null;
  differences: SnapshotDifference[];
}

/** A rebuild's answer (HAND-ADDED): the snapshot discarded, the stream folded whole, a fresh one recorded at the head. */
export interface SnapshotRebuild {
  resident_id: string;
  previous: Pick<SnapshotFound, 'present' | 'version' | 'decodes'>;
  /** Null when the resident is not snapshotted or the stream is empty. */
  recorded_version: number | null;
  events_folded: number;
  ms: number;
}

/** One resident on the platform as the operator lists them (HAND-ADDED, `GET /v1/ops/residents`, client#25): ordered by household, then name. */
export interface OpsResident {
  id: string;
  name: string;
  /** Her household's name, or null for none. */
  household: string | null;
  /** Her witness, or null for none. */
  witness: string | null;
  /** Whether her aggregate keeps snapshots at all. */
  snapshotted: boolean;
}
