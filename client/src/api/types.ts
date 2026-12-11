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

// ---- traversal runs read back on a turn (kumbukumbu#155, brain#178) ----
// Written by hand from task #1's client contract until `mix
// oneiroi.client_types` emits the server's TraversalRuns schemas into
// ./generated.ts; then these go and the generated ones stand. Every run
// arrives already projected for the witness (kumbukumbu#152): the client
// renders it as given and never filters or recounts.

/** One connection crossed on a route (kumbukumbu#149's table). */
export interface TraversalStep {
  from: string;
  to: string;
  type: 'citation' | 'memory';
  label: 'cites' | 'cited by' | 'co-cited by' | 'spans' | 'learned' | 'learned (in)';
  /** The citing document, for co-cited by. */
  via: string | null;
  score: number;
}

/** Why a record came: its start and every connection crossed; a start item has no steps. */
export interface TraversalRoute {
  start: string;
  steps: TraversalStep[];
}

/** One record a hop returned. */
export interface TraversalItem {
  citation: string;
  kind: 'bookmark' | 'turn';
  /** The hop's unclamped sum (kumbukumbu#150). */
  rating: number;
  route: TraversalRoute;
  /** Every route to it, the first included. */
  route_count: number;
  /** The other routes shown, at most KUMBUKUMBU_TRAVERSAL_ROUTES. */
  routes: TraversalRoute[];
  /** A bookmark's index line as the witness reads it; null for a turn, or for a private bookmark. */
  line: string | null;
  /** A bookmark made in a private session she has not shared (kumbukumbu#62): marked, without its words. */
  private: boolean;
}

/** One hop's working set, in written order. */
export interface TraversalHop {
  hop: number;
  term: string;
  items: TraversalItem[];
}

/** A bound that bit, and how many it held back. */
export interface TraversalCut {
  kind: 'fanout' | 'results' | 'total';
  hop: number;
  held_back: number;
  /** The source a fan-out cut held back from. */
  source: string | null;
}

/** One run's record on a turn, projected for the witness. */
export interface TraversalRun {
  id: string;
  origin: 'default_context' | 'tool';
  /** Exactly as written (default context's: the index's hop, citations spelled out). */
  expression: string;
  at: string;
  turn_ref: string;
  /** The reason, for a refused expression; then hops and cuts are empty and counts 0. */
  refused: string | null;
  /** The run id this one continues. */
  continues: string | null;
  hops: TraversalHop[];
  /** Citations of the documents its `( )` terms delivered, once each. */
  documents: string[];
  cuts: TraversalCut[];
  revisits: number;
  reached: number;
  filtered: number;
  /** Plain sentences the run said beyond its items. */
  notices: string[];
}

/** `GET /v1/residents/:id/turns/:turn_ref/traversals`: every run on the turn, oldest first. */
export interface TraversalRuns {
  runs: TraversalRun[];
}
