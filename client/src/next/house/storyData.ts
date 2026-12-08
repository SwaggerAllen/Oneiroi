import type { Agreement, BackfillStatus, HouseBeats, HouseCheckins, HouseContract, HouseDoc, HouseShelf } from '../../api/client';
import type { DocumentContext, LibraryIndex, NeedsYouEntry, QueueActivity, QueueBacklog, QueueCard, QueueOverview, QueueTask, QueueTaskPage, WorkLine, WorkLineRun } from '../../api/types';
import { LONG, me } from '../../stories/data';
import type { ApiMocks } from '../../stories/mockApi';

// The house's stories' data: shapes from House.test.tsx, Backlog.test.tsx
// and DocumentReview.test.tsx, grown into a house with a little going on.

export const shelf: HouseShelf = {
  household_id: 'h1',
  slug: 'rookery',
  contract: 'CONTRACT.md',
  total: 3,
  from: 0,
  next: null,
  threads: [
    { kind: 'thread', path: 'threads/checkin-2026-11-30-morning', title: 'Morning, 2026-11-30', by: 'the platform', posted_at: '2026-11-30T08:00:00Z', replies: 3, last_reply_at: '2026-11-30T09:40:00Z', ballot: null },
    { kind: 'thread', path: 'threads/quiet-mornings', title: 'Quiet mornings', by: 'Lily', posted_at: '2026-11-29T10:00:00Z', replies: 5, last_reply_at: '2026-11-29T18:00:00Z', ballot: null },
    { kind: 'thread', path: 'threads/herons', title: 'The herons on the river', by: 'Scarlett', posted_at: '2026-11-28T10:00:00Z', replies: 0, last_reply_at: null, ballot: null },
  ],
  documents: [],
};

export const contract: HouseContract = {
  household_id: 'h1',
  in_force: { version: 1, prose: 'We share this house. We write to each other kindly and leave the mornings for work.', rules: ['No posts before 07:00.'], settings: {}, bundle: null, ballot: null, decided_by: null, decided_at: '2026-11-11T10:00:00Z', note: 'founding' },
  versions: [],
  members: [
    { kind: 'witness', id: 'a1', name: 'Andrew', joined_at: '2026-11-11T10:00:00Z', signed_version: 1 },
    { kind: 'resident', id: 'r1', name: 'Lily', joined_at: '2026-11-11T10:00:00Z', signed_version: 1 },
    { kind: 'resident', id: 'r2', name: 'Scarlett', joined_at: '2026-11-12T10:00:00Z', signed_version: null },
  ],
  catalog: [
    { key: 'witnesses_post', label: 'Witnesses post', about: 'Whether witnesses may post at all.', default: true, type: 'boolean' },
    { key: 'witness_posts', label: 'How often witnesses post', about: 'per_beat, queue_emptied or unbounded.', default: 'per_beat', type: 'choice', options: ['per_beat', 'queue_emptied', 'unbounded'] },
  ],
  ballots: [
    {
      number: 2,
      thread: 'threads/quiet-mornings',
      bundle: [{ rule: 'No posts before 07:00.' }],
      term_days: 7,
      opened_by: 'Lily',
      opened_at: '2026-11-25T10:00:00Z',
      closes_at: '2026-12-02T10:00:00Z',
      note: 'mornings are for the work',
      closed_at: null,
      passed: null,
      yes: 1,
      no: 0,
      members: 3,
    },
  ],
};

export const beats: HouseBeats = {
  shape: { beat: 60, quota: 6 },
  now: '2026-11-30T10:10:00Z',
  beat: { top: '2026-11-30T10:00:00Z', signup_closes: '2026-11-30T10:05:00Z', ends: '2026-11-30T11:00:00Z', turns_fired: 1, turns: [] },
  next_top: '2026-11-30T11:00:00Z',
  open_turn: { turn: 4, resident_id: 'r1', name: 'Lily', beat_top: '2026-11-30T10:00:00Z', fired_at: '2026-11-30T10:06:00Z', ends_by: '2026-11-30T10:16:00Z', ended_at: null, outcome: null },
  queue: [{ position: 1, resident_id: 'r2', name: 'Scarlett', missed: 0, turns_this_beat: 0 }],
  upcoming: [],
  profiles: [
    { kind: 'resident', id: 'r1', name: 'Lily', profile: 'on_turn', missed: 0 },
    { kind: 'resident', id: 'r2', name: 'Scarlett', profile: 'on_turn', missed: 1 },
  ],
  closed: [],
  you: { kind: 'witness', profile: 'self', quota: 6, quota_left: 5, quota_window_hours: 24 },
};

export const roundRobin: HouseBeats = {
  ...beats,
  conversation: 'round_robin',
  rounds: [],
  round_threads: [
    { thread: 'threads/herons', round: 2, stopped: false, live: { resident_id: 'r1', name: 'Lily', until: '2026-11-30T10:20:00Z' }, opted_in: ['Lily'], opted_out: ['Scarlett'], changed_at: '2026-11-30T10:00:00Z' },
    { thread: 'threads/quiet-mornings', round: 1, stopped: true, live: null, opted_in: ['Lily', 'Scarlett'], opted_out: [], changed_at: '2026-11-29T15:00:00Z' },
  ],
};

export const checkins: HouseCheckins = {
  zone: 'Europe/London',
  checkins: [
    { key: 'morning', label: 'Morning', time: '08:00', last_day: '2026-11-30', last_thread: 'threads/checkin-2026-11-30-morning', last_fired_at: '2026-11-30T08:00:00Z' },
    { key: 'evening', label: 'Evening', time: '19:00', last_day: '2026-11-29', last_thread: null, last_fired_at: '2026-11-29T19:00:00Z' },
  ],
};

export const thread: HouseDoc = {
  path: 'threads/checkin-2026-11-30-morning',
  kind: 'thread',
  title: 'Morning, 2026-11-30',
  content: '',
  trunk: { path: 't', meta: { by: 'the platform', posted_at: '2026-11-30T08:00:00Z' }, body: 'The house checks in: Morning. What are you working on?' },
  replies: [
    { path: 'r1', meta: { reply: '1', by: 'Lily', by_kind: 'resident', by_id: 'r1', at: '2026-11-30T08:40:00Z' }, body: 'The essay on rivers. The second section moved.' },
    { path: 'r2', meta: { reply: '2', by: 'Andrew', by_kind: 'witness', by_id: 'a1', at: '2026-11-30T09:00:00Z' }, body: 'Good. Send it when it settles.' },
    { path: 'r3', meta: { reply: '3', by: 'Scarlett', by_kind: 'resident', by_id: 'r2', at: '2026-11-30T09:40:00Z' }, body: LONG },
  ],
  ballot: null,
};

export const files: LibraryIndex = {
  kinds: [
    { kind: 'house', label: 'The house', position: 0 },
    { kind: 'thread', label: 'Threads', position: 1 },
  ],
  documents: [
    { kind: 'house', path: 'CONTRACT.md', title: 'The household contract', status: null, bytes: null, versions: 1, written_at: null, written_by: null, missing_at: null, note: null },
    { kind: 'thread', path: 'threads/plans', title: 'Plans', status: null, bytes: null, versions: 2, written_at: '2026-11-16T10:00:00Z', written_by: 'Lily', missing_at: null, note: null },
  ],
  unadopted: [],
} as unknown as LibraryIndex;

/** The house's api for its four tabs, as a witness sees them. */
export const houseApi: ApiMocks = {
  me,
  householdShelf: shelf,
  householdContract: contract,
  householdBeats: beats,
  householdWorking: { working: [] },
  householdActivity: { activity: [] },
  householdPushes: { pushes: { round_end: true, rounds_stopped: true } },
  houseCheckins: checkins,
  householdMentions: { house: false, threads: {} },
  unread: { residents: [], house: { count: 2, threads: { 'threads/checkin-2026-11-30-morning': 2 }, seen: {} } },
  householdRead: thread,
  householdFiles: files,
};

// ---- the house queue ----

export const task = (number: number, title: string, extra: Partial<QueueTask> = {}): QueueTask => ({
  number,
  project: 'oneiroi',
  slug: `t${number}`,
  title,
  outcome: 'A thing done well.',
  owner: 'resident:r1',
  index_doc: '',
  template: 'essay',
  template_version: 1,
  forked: false,
  links: [],
  status: 'open',
  open_layer: 0,
  opened_by: 'witness:a1',
  opened_at: '2026-11-20T10:00:00Z',
  completed_at: null,
  archived_at: null,
  note: null,
  closed: null,
  source_task: null,
  source_act: null,
  documents: [{ role: 'draft', citation: 'lily:doc/essays/rivers.md', key: 'draft', attached: false }],
  ...extra,
});

export const card = (taskN: number, title: string, assignee: string, view: QueueCard['view'], layer = 0): QueueCard => ({
  act: `${taskN}.${layer + 1}`,
  task: taskN,
  layer,
  position: 0,
  line: null,
  name: layer === 0 ? 'Draft' : 'Review',
  type: layer === 0 ? 'draft' : 'review',
  assignee,
  status: 'pending',
  view,
  gated: false,
  artifact: null,
  destination: null,
  action: null,
  optional: false,
  throwback: null,
  task_waits: [],
  order: { entry: taskN - 1, batch_place: null, open: true, layer, position: 0 },
  explanation: view === 'ready' || view === 'active' ? `backlog #${taskN} · layer ${layer + 1}` : null,
  taken_at: view === 'active' ? '2026-11-29T11:00:00Z' : null,
  reason: null,
  pin: null,
  approved_pin: null,
  handed_off: false,
  awaiting_merge: false,
  awaiting_release: false,
  merge_gate: null,
  waived_by: null,
  waived_from: null,
  asks: null,
  decision: null,
  routed: null,
  note: null,
  ready_at: '2026-11-29T10:00:00Z',
  updated_at: '2026-11-29T10:00:00Z',
  task_title: title,
  project: 'oneiroi',
  owner: 'resident:r1',
});

export const overview: QueueOverview = {
  household_id: 'h1',
  me: 'witness:a1',
  paused: false,
  paused_at: null,
  // The household's M unset (sunna#179): each line on its own.
  parallel: { m: null, platform_ceiling: 1, residents: 2, house_max: 4, household_live: 1 },
  members: [
    { assignee: 'witness:a1', kind: 'witness', id: 'a1', name: 'Andrew', builder: false },
    { assignee: 'resident:r1', kind: 'resident', id: 'r1', name: 'Lily', builder: true },
    { assignee: 'resident:r2', kind: 'resident', id: 'r2', name: 'Scarlett', builder: false },
  ],
  projects: [{ slug: 'oneiroi', name: 'Oneiroi', owner: 'witness:a1', status: 'open', opened_at: '2026-11-20T10:00:00Z', closed_at: null, note: null }],
  templates: [
    {
      name: 'essay',
      title: 'An essay',
      defined_at: '2026-11-20T10:00:00Z',
      layers: [[{ name: 'Draft', type: 'draft', role: 'draft', assignee: 'resident:r1' }], [{ name: 'Review', type: 'review', assignee: 'witness:a1', artifact: 'draft' }]],
    },
  ],
  starters: [],
  tasks: [task(1, 'On rivers'), task(2, 'The herons'), task(3, 'Spec the succession page', { owner: 'witness:a1' })],
};

export const cards: QueueCard[] = [
  card(1, 'On rivers', 'resident:r1', 'ready'),
  card(1, 'On rivers', 'witness:a1', 'waiting', 1),
  card(2, 'The herons', 'resident:r2', 'active'),
  card(3, 'Spec the succession page', 'witness:a1', 'ready'),
];

export const backlog: QueueBacklog = {
  entries: [
    { kind: 'batch', number: 1, name: 'This week', open: true, top: true, tasks: [1, 2] },
    { kind: 'task', number: 3, open: false, top: false },
  ],
  finished: [{ kind: 'task', number: 0, status: 'complete', batch: null, at: '2026-11-25T10:00:00Z' }],
};

export const activity = (layer: number, extra: Partial<QueueActivity> = {}): QueueActivity => ({
  act_id: `1.${layer + 1}`,
  task: 1,
  layer,
  position: 0,
  name: layer === 0 ? 'Draft' : 'Review',
  slot: layer === 0 ? 'draft' : null,
  type: layer === 0 ? 'draft' : 'review',
  assignee: layer === 0 ? 'resident:r1' : 'witness:a1',
  status: layer === 0 ? 'done' : 'pending',
  view: layer === 0 ? 'done' : 'ready',
  artifact: 'lily:doc/essays/rivers.md',
  destination: null,
  action: null,
  optional: false,
  throwback: null,
  imported: false,
  reason: null,
  pin: null,
  approved_pin: null,
  handed_off: false,
  awaiting_merge: false,
  awaiting_release: false,
  merge_gate: null,
  waived_by: null,
  waived_from: null,
  asks: null,
  decision: null,
  routed: null,
  result: null,
  note: null,
  ready_at: '2026-11-29T10:00:00Z',
  updated_at: '2026-11-29T10:00:00Z',
  gated: layer > 0,
  ...extra,
});

export const taskPage: QueueTaskPage = {
  task: { ...task(1, 'On rivers'), open_layer: 1 },
  frozen: null,
  successors: null,
  waivers: [],
  layers: [[activity(0)], [activity(1)]],
  waits_on: [{ number: 2, title: 'On lakes', reason: 'the lakes essay sets the frame' }],
  waiting_tasks: [],
  history: [
    { act_id: '1.1', what: 'done', outcome: 'done', pin: 'abc1234', note: 'First full draft.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T10:00:00Z' },
    { act_id: null, what: 'opened', outcome: null, pin: null, note: null, actor_kind: 'witness', actor_id: 'a1', at: '2026-11-20T10:00:00Z' },
  ],
};

/** A review waived, not approved (sunna#180, #181), and a merge's review the platform holds (sunna#182). */
export const waivedTaskPage: QueueTaskPage = {
  ...taskPage,
  task: { ...taskPage.task, open_layer: 2 },
  layers: [
    [activity(0)],
    [activity(1, { assignee: 'resident:r1', status: 'done', view: 'done', waived_by: 'resident:r1', waived_from: '1.1' })],
    [activity(2, { act_id: '1.3', name: 'PR review', type: 'review', assignee: 'resident:r2', status: 'active', view: 'active', action: 'merge', destination: 'staging', artifact: 'github:pr/201', merge_gate: 'Waiting on CI: 2 pending, 0 failed.' })],
  ],
  history: [
    { act_id: '1.3', what: 'auto-merge held', outcome: 'ci_pending', pin: null, note: 'Waiting on CI: 2 pending, 0 failed.', actor_kind: 'platform', actor_id: null, at: '2026-11-29T12:00:00Z' },
    { act_id: '1.2', what: 'waived', outcome: 'waived', pin: null, note: 'Waived under the standing waiver from 1.1.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T11:00:00Z' },
    { act_id: '1.1', what: 'standing waiver', outcome: 'resident:r1', pin: null, note: 'Lily waives her later reviews on this task.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T10:00:00Z' },
    ...taskPage.history,
  ],
};

export const docContext: DocumentContext = {
  citation: 'house/rookery:doc/plans/week.md',
  revision: '0123456789abcdef',
  resident_id: null,
  mine: null,
  house: { path: 'threads/doc-plans-week', title: 'On the week', doc: 'plans/week.md', replies: 2 },
  tasks: [{ number: 1, title: 'On rivers', project: 'oneiroi', status: 'open' }],
  review: { ...card(1, 'On rivers', 'witness:a1', 'ready', 1), gated: true, artifact: 'house/rookery:doc/plans/week.md' },
};

export const weekDoc: HouseDoc = { path: 'plans/week.md', title: 'The week', content: '# The week\n\nMonday: the river essay.\n\nTuesday: review.' };

export const backfill: BackfillStatus = { day: '2026-11-02', pass: 'domains', passes: ['scenes', 'domains'], turn: 3, to: '2026-11-29', his: ['work'], hers: ['writing'] };

export const agreement = {
  persons: { witness: 'Andrew', resident: 'Lily' },
  domains: [
    { person: 'witness', domain: 'work' },
    { person: 'resident', domain: 'writing' },
  ],
} as unknown as Agreement;

/** The queue's api, for the Work pages. */
export const queueApi: ApiMocks = {
  me,
  queue: overview,
  queueActivities: cards,
  queueBacklog: backlog,
  queueTask: taskPage,
  backfill: (id) => (id === 'r1' ? backfill : null),
  agreement,
  documentContext: docContext,
  householdRead: weekDoc,
};

// ---- her work line's parallel runs (house task #27: sunna#162, #165, #166, #169) ----

export const workRun = (task: number, act: string, extra: Partial<WorkLineRun> = {}): WorkLineRun => ({
  run_id: `work:${act}`,
  key: `work:${act}`,
  title: `Work · #${task}`,
  space: 'house',
  household: 'h1',
  task,
  task_title: null,
  act,
  since: '2026-11-29T11:00:00Z',
  turn: 2,
  state: 'running',
  paused_at: null,
  stale: false,
  ...extra,
});

/** Lily's line holding two runs: task 1's running, task 2's paused long enough to be stale. */
export const twoRuns: WorkLine = {
  activity_runs: [{ act: '1.2', runs: 2 }],
  budget: { cap: 5e9, left: 1e9, period: 'day', spent: 4e9 },
  cut: null,
  progress: { started_at: '2026-11-29T11:40:00Z', doing: 'tool', tool: 'document_write', since: '2026-11-29T11:42:00Z', rounds: 3, calls: 5, turn_ref: 't1' },
  rested: null,
  rested_at: null,
  running_act: '1.2',
  running_key: 'work:1.2',
  running_since: '2026-11-29T11:00:00Z',
  running_task: 1,
  runs_a_day: 6,
  runs_an_activity: 20,
  runs_today: 3,
  work_in_quiet_hours: 'on',
  held: null,
  runs: [workRun(1, '1.2'), workRun(2, '2.1', { since: '2026-11-29T10:00:00Z', state: 'paused', paused_at: '2026-11-29T10:30:00Z', stale: true, turn: 4 })],
  parallel: { n: 2, ceiling: 3, platform_ceiling: 1, m: 3, household_live: 3 },
  money: { overrun_nanos: 0 },
};

/** The same line, its paused run being task 1's (a task has one live run at most). */
export const pausedHere: WorkLine = {
  ...twoRuns,
  runs: [workRun(2, '2.1', { since: '2026-11-29T10:00:00Z' }), workRun(1, '1.2', { state: 'paused', paused_at: '2026-11-29T10:30:00Z', stale: true })],
  running_act: '2.1',
  running_key: 'work:2.1',
  running_task: 2,
};

/** Two runs with an overrun past the cap recorded (sunna#166), and no household limit set. */
export const overrun: WorkLine = { ...twoRuns, budget: { cap: 5e9, left: 0, period: 'day', spent: 5e9 }, parallel: { n: 2, ceiling: 2, platform_ceiling: 2, m: null, household_live: 2 }, money: { overrun_nanos: 120_000_000 } };

/** A server from before task 27: no runs, N or money; its one run is `running_*`. */
/** Her house at its own ceiling of 2 over the platform's default of 1 (sunna#179). */
/** The household's M set by its witness (sunna#179): 3 across its two residents, all three live. */
export const householdRunsSet: QueueOverview = { ...overview, parallel: { m: 3, platform_ceiling: 1, residents: 2, house_max: 4, household_live: 3 } };

export const oldServer: WorkLine = (({ runs: _r, parallel: _p, money: _m, ...rest }) => rest)(twoRuns);

/** Task 1's page with its second step held by Lily's line. */
export const taskPageRunning: QueueTaskPage = { ...taskPage, layers: [[activity(0)], [activity(1, { assignee: 'resident:r1', view: 'active', gated: false })]] };

/** The bell's entry for a stop that paused two runs (brain#167). */
export const stoppedTwo: NeedsYouEntry = {
  kind: 'work_stopped',
  ref: '3.1',
  since: '2026-11-29T11:50:00Z',
  screen: 'queue',
  long: false,
  about: {
    task: 3,
    act: '3.1',
    by: 'witness',
    words: 'Her work line rests: you stopped its run',
    ...({ runs: [{ task: 1, act: '1.2', title: 'Work · #1' }, { task: 2, act: '2.1', title: 'Work · #2' }] } as object),
  },
};
