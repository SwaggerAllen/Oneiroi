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
  ClaudeCodeCaps,
  WorkParallel,
  WorkQueue,
  WorkRun,
  QueueQuestion,
  QueueReset,
  QueueActivity,
  QueueSpec,
  QueueTask,
  QueueTaskPage,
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
  surface_additions?: string[];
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

// ---- Her work line's parallel runs (house task #27: sunna#265, #165, #166, #169) ----
// The server's schema carries them (`generated.ts`); these names stay
// for the screens that read them.

/** One live run on her line (sunna#169): oldest first; its run id is its conversation's key. */
export type WorkLineRun = Omit<WorkRun, 'progress'> & { progress?: WorkRun['progress'] };

/** How many runs her line may hold at once (sunna#265). */
export type WorkLineParallel = WorkParallel;

/** Her work line as `GET /v1/residents/:id/work` answers it; task 27's
 * fields optional, since a server from before the deploy sends none and
 * the line then reads its `running_*` fields (the oldest live run) alone. */
export type WorkLine = Omit<WorkQueue, 'runs' | 'parallel' | 'money' | 'caps'> & {
  runs?: WorkLineRun[];
  parallel?: WorkParallel;
  money?: WorkQueue['money'];
  /** Her Claude Code's caps (sunna#215); none from a server before them. */
  caps?: ClaudeCodeCaps;
};

/** A run a stop paused, as the bell's work-stopped entry lists it (brain#167). */
export interface PausedWorkRun {
  task: number;
  act: string;
  title: string;
}


// ---- Task #150: activity plugins (sunna/queue#26 to #36, sunna/checkins#3, #6) ----
// Written by hand until the server's schemas carry them: the client was
// built against the contract before the server's JSON was wired, so
// `mix oneiroi.client_types` has nothing to render yet. Each field is
// optional on the shapes it extends, so a server from before reads as
// nothing to show. Once the *JSON modules carry these, generate them and
// delete these copies.

/** A step's frozen setting (sunna/queue#36): its value only to its holder and the witnesses (A86). */
export interface StepSetting {
  key: string;
  label: string;
  set: boolean;
  /** The viewer may read it: the step's holder or a witness. */
  readable: boolean;
  /** Null unless readable. */
  value: string | null;
  witness_only: boolean;
}

/** What an activity row carries of its plugin (sunna/queue#27, #29, #36). */
export interface ActivityPluginFacts {
  /** `<key>@<version>`. */
  plugin?: string | null;
  /** Its plugin's suggested reviews, advice only: applying one is the gate act. */
  suggested_reviews?: { words: string }[];
  settings?: StepSetting[];
}

export type PluggedActivity = QueueActivity & ActivityPluginFacts;

/** The schedule that opened a task (sunna/checkins#3; the task's `opened_by` is who opened it, a string), and its timing (sunna/queue#36). */
export interface TaskSchedule {
  key: string;
  label: string | null;
  occurrence: string;
}

export interface TaskTiming {
  scheduled_for: string | null;
  time_zone: string | null;
  closes_at: string | null;
}

export type ScheduledTask = QueueTask & { schedule?: TaskSchedule | null; timing?: TaskTiming | null };

/** A review's state on the gate sheet (sunna/queue#29); `ran`: guarding a gated activity that is done. */
export type GateState = 'pending' | 'active' | 'decided' | 'reopened' | 'waived' | 'skipped' | 'ran';

/** Whether an action is valid now: offered; refused with the server's words; or not shown (no words). */
export interface GateOffer {
  offered: boolean;
  refusal: string | null;
}

export interface GateRow {
  act_id: string;
  name: string | null;
  holder: string;
  layer: number;
  state: GateState;
  /** Its state in the server's words, with the actor and note behind it. */
  line: string;
  /** The gated activity it stands in front of. */
  guards: string | null;
  drop: GateOffer;
  add_before: GateOffer;
  add_after: GateOffer;
  /** The guarded plugin's words for what a drop means (xenia#29), shown before Save. */
  drop_consequence: string | null;
}

/** A recorded drop (sunna/queue#30). */
export interface GateDrop {
  drop_id: string;
  review: { act_id: string; artifact: string | null; destination: string | null; action: string | null };
  guarded: string | null;
  actor: string;
  note: string;
  at: string;
  line: string;
  ended: { at: string; by: string; review: string } | null;
  add_here: GateOffer;
}

export interface GateSheet {
  reviews: GateRow[];
  dropped: GateDrop[];
}

export type GatedTaskPage = QueueTaskPage & { gates?: GateSheet };

/** The gate act's body (sunna/queue#29): one add or one drop, its note required. */
export type GateAct =
  | { op: 'drop'; review: string; note: string }
  | {
      op: 'add';
      before?: string;
      after?: string;
      /** Add a gate here: in front of the drop's activity, ending the drop (sunna/queue#30). */
      ends_drop?: string;
      assignee: string;
      name?: string;
      artifact?: string | null;
      destination?: string | null;
      action?: string | null;
      note: string;
    };

/** An activity plugin as the house lists it (sunna/queue#34). */
export interface ActivityPluginListed {
  key: string;
  version: number;
  title: string;
  about: string;
  builtin: boolean;
  state: 'enabled' | 'available' | 'conditional';
  needs: { key: string; words: string; met: boolean }[];
  activities: { key: string; verbs: string[]; holders: string; gated: boolean }[];
  asks: { key: string; label: string; kind: 'resident' }[];
  enabled: { by: string; at: string; note: string | null } | null;
}

/** A template step as the overview lists it, with its plugin (sunna/queue#27, #36). */
export type PluggedSpec = QueueSpec & { plugin?: string | null; each_resident?: boolean };

/** A schedule that names a template (sunna/checkins#3): never a plugin (A56). */
export interface TemplateSchedule {
  key: string;
  label: string;
  time: string;
  clock: { kind: 'resident'; resident_id: string; name: string; zone: string } | { kind: 'household'; zone: string };
  template: string;
  project: string;
  holders: Record<string, string>;
  settings: ScheduleSetting[];
  /** Its holds (sunna/checkins#6): only on a resident's clock. */
  holds: { quiet_hours: boolean; digest: boolean };
  last_day: string | null;
  last_outcome: string | null;
}

export interface ScheduleSetting {
  step: string;
  key: string;
  value: string;
}

export interface TemplateSchedules {
  zone: string;
  schedules: TemplateSchedule[];
}

/** What setting a schedule sends. */
export interface ScheduleBody {
  label: string;
  time: string;
  clock: { kind: 'resident'; resident_id: string } | { kind: 'household' };
  template: string;
  project: string;
  holders: Record<string, string>;
  settings: ScheduleSetting[];
  holds: { quiet_hours: boolean; digest: boolean };
  note?: string;
}
