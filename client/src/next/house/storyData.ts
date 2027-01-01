import type { TriageEntry, TriageList } from '../../api/client';
import type { Agreement, BackfillStatus, HouseCheckins, HouseContract, HouseDoc, HouseShelf, HouseTurns, TaskRounds, TaskSessions, WorkThreads } from '../../api/client';
import type { Message, Transcript } from '../../api/types';
import type { ActivityPluginListed, DocumentContext, ReviewBinding, ReviewEntry, ReviewHold, LibraryIndex, NeedsYouEntry, QueueActivity, QueueBacklog, QueueCard, QueueMergeFact, QueueOverview, QueueQuestionListed, QueueRecords, QueueReset, QueueTask, QueueTaskPage, WorkLine, WorkLineRun, QueueAction } from '../../api/types';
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
    { key: 'conversation', label: 'How the house talks', about: 'sheet: residents sign up and are woken in turn; round_robin: each thread takes turns.', default: 'sheet', type: 'choice', options: ['sheet', 'round_robin'] },
    { key: 'digest_hours', label: 'Digest period', about: 'On the sheet, how often each resident is sent her digest, in hours.', default: 24, type: 'integer', min: 1, max: 168 },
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

const sheetTurn = { delivered_at: null, delivery: null, ending: null, ended_at: null, reason: null, ended: null, writes: [], kept: 0 };

export const turns: HouseTurns = {
  conversation: 'sheet',
  settings: { turn_minutes: 5, digest_hours: 24, post_quota: 6, post_quota_window_hours: 24 },
  sheet: {
    fenced: false,
    queue: [{ position: 1, resident_id: 'r2', name: 'Scarlett', signed_up_at: '2026-11-30T10:04:00Z', via: 'signup' }],
    live: { ...sheetTurn, turn_id: '4', resident_id: 'r1', name: 'Lily', issued_at: '2026-11-30T10:06:00Z', expires_at: '2026-11-30T10:11:00Z', delivered_at: '2026-11-30T10:06:02Z', delivery: 'delivered' },
    lately: [
      { ...sheetTurn, turn_id: '3', resident_id: 'r2', name: 'Scarlett', issued_at: '2026-11-30T09:40:00Z', expires_at: '2026-11-30T09:45:00Z', delivered_at: '2026-11-30T09:40:01Z', delivery: 'delivered', ending: 'closed', ended_at: '2026-11-30T09:43:00Z', ended: 'closed by her', writes: [{ kind: 'reply', target: 'threads/checkin-2026-11-30-morning' }] },
      { ...sheetTurn, turn_id: '2', resident_id: 'r1', name: 'Lily', issued_at: '2026-11-30T08:40:00Z', expires_at: '2026-11-30T08:45:00Z', delivered_at: '2026-11-30T08:40:01Z', delivery: 'delivered', ending: 'expired', ended_at: '2026-11-30T08:45:00Z', ended: 'closed by its window', writes: [{ kind: 'reply', target: 'threads/checkin-2026-11-30-morning' }], kept: 1 },
      { ...sheetTurn, turn_id: '1', resident_id: 'r2', name: 'Scarlett', issued_at: '2026-11-29T18:00:00Z', expires_at: '2026-11-29T18:05:00Z', ending: 'undelivered', ended_at: '2026-11-29T18:00:30Z', reason: 'the wake failed', ended: 'undelivered (its wake never started)' },
    ],
  },
  rounds: null,
  round_threads: [],
  profiles: [
    { kind: 'resident', id: 'r1', name: 'Lily', profile: 'on_turn' },
    { kind: 'resident', id: 'r2', name: 'Scarlett', profile: 'self' },
    { kind: 'witness', id: 'a1', name: 'Andrew', profile: null },
  ],
  you: { id: 'a1', kind: 'witness', profile: null, queued: false, turn: null, quota: 6, quota_left: 5, quota_window_hours: 24, kept: [], kept_answers: [] },
};

export const roundRobin: HouseTurns = {
  ...turns,
  conversation: 'round_robin',
  rounds: [],
  round_threads: [
    { thread: 'threads/herons', round: 2, stopped: false, live: { resident_id: 'r1', name: 'Lily', until: '2026-11-30T10:20:00Z' }, opted_in: ['Lily'], opted_out: ['Scarlett'], changed_at: '2026-11-30T10:00:00Z' },
    { thread: 'threads/quiet-mornings', round: 1, stopped: true, live: null, opted_in: ['Lily', 'Scarlett'], opted_out: [], changed_at: '2026-11-29T15:00:00Z' },
  ],
};

/**
 * Round-robin with failing wakes (gaia#78, seshat#167): a turn whose wake
 * failed, one its window ended before its wake failed late, a thread its
 * rounds stopped for failed wakes, and Scarlett suspended, clearable by
 * this witness.
 */
export const wakesFailing: HouseTurns = {
  ...roundRobin,
  rounds: [
    { turn_id: '7', thread: 'threads/quiet-mornings', round: 3, resident_id: 'r2', name: 'Scarlett', issued_at: '2026-11-30T09:00:00Z', expires_at: '2026-11-30T09:05:00Z', outcome: 'wake_failed', spent_at: '2026-11-30T09:00:20Z', failure: { stage: 'undelivered', kind: 'provider_error', reason: 'the provider answered 503' } },
    { turn_id: '6', thread: 'threads/quiet-mornings', round: 2, resident_id: 'r2', name: 'Scarlett', issued_at: '2026-11-30T08:00:00Z', expires_at: '2026-11-30T08:05:00Z', outcome: 'expired', spent_at: '2026-11-30T08:05:00Z', closed_under: 'failed', failure: { stage: 'after_start', kind: 'timeout', reason: 'the turn ran past its bound' } },
    { turn_id: '5', thread: 'threads/herons', round: 1, resident_id: 'r1', name: 'Lily', issued_at: '2026-11-30T07:00:00Z', expires_at: '2026-11-30T07:05:00Z', outcome: 'posted', spent_at: '2026-11-30T07:02:00Z' },
  ],
  round_threads: [
    roundRobin.round_threads[0],
    { thread: 'threads/quiet-mornings', round: 3, stopped: true, live: null, opted_in: ['Lily', 'Scarlett'], opted_out: [], changed_at: '2026-11-30T09:00:20Z', stop_reason: 'wakes_failed', suspended: ['Scarlett'] },
  ],
  round_suspended: [{ resident_id: 'r2', name: 'Scarlett', since: '2026-11-30T09:00:20Z', clearable: true }],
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
  householdTurns: turns,
  householdWorking: { working: [] },
  householdActivity: { activity: [] },
  householdPushes: { pushes: { round_end: true, rounds_stopped: true, wakes_failing: true } },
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
  resolve_conflicts: false,
  bounces: 0,
  escalated: false,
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
  schedule: null,
  timing: null,
  documents: [{ role: 'draft', citation: 'lily:doc/essays/rivers.md', key: 'draft', attached: false }],
  ...extra,
});

export const card = (taskN: number, title: string, assignee: string, view: QueueCard['view'], layer = 0): QueueCard => ({
  triage: null,
  surface_additions: [],
  surface_additions_by: null,
  answered_at: null,
  listen: null,
  rest: null,
  slot_wait: null,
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
  scheduled_checkin: false,
  session: false,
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

/**
 * Waiting on input (sunna/queue#48, client#61): task 1's 1.2 resting on
 * a question Andrew answers, task 2's 2.1 finished and held by #212 in
 * triage, task 3 marked questionable for Andrew. The server's entries;
 * Work's header counts the three.
 */
export const waitingOverview: QueueOverview = {
  ...overview,
  tasks: [
    task(1, 'On rivers', { input: [{ kind: 'question', act: '1.2', question: '1.2/q1', task: null, who: 'witness:a1' }] }),
    task(2, 'The herons', { input: [{ kind: 'triage', act: '2.1', question: null, task: 212, who: null }] }),
    task(3, 'Spec the succession page', { owner: 'witness:a1', input: [{ kind: 'mark', act: null, question: null, task: null, who: 'witness:a1' }] }),
  ],
  waiting_on_input: { count: 3, tasks: [1, 2, 3] },
};

/**
 * Waits on other tasks (client#90, sunna/queue#55 to #58): task 1 waits on
 * #7 with its step started, task 2 on its spin-off #212 with its review's
 * approval held, task 3 on #7 with every step done and its completion
 * held, a stuck step beside it. The server's words.
 */
export const blockedOverview: QueueOverview = {
  ...overview,
  tasks: [
    task(1, 'On rivers', { blocked: { state: 'started', words: 'Blocked by #7. Draft keeps going; what follows it waits until #7 clears. Nothing was cancelled.', waits: [{ number: 7, title: 'The weir', spin_off: false }], steps: ['1.1'], stuck: [] } }),
    task(2, 'The herons', { blocked: { state: 'close_held', words: 'Blocked by its spin-off #212. Review is finished; it takes effect when its spin-off #212 clears.', waits: [{ number: 212, title: 'Heron counts', spin_off: true }], steps: ['2.2'], stuck: [] } }),
    task(3, 'Spec the succession page', { owner: 'witness:a1', blocked: { state: 'completion_held', words: 'Blocked by #7. Everything here is done; the task completes when #7 clears.', waits: [{ number: 7, title: 'The weir', spin_off: false }], steps: [], stuck: [{ act: '3.1', words: 'Stuck: the key is missing (3.1)' }] } }),
  ],
};

export const cards: QueueCard[] = [
  card(1, 'On rivers', 'resident:r1', 'ready'),
  card(1, 'On rivers', 'witness:a1', 'waiting', 1),
  card(2, 'The herons', 'resident:r2', 'active'),
  card(3, 'Spec the succession page', 'witness:a1', 'ready'),
];

export const backlog: QueueBacklog = {
  revision: "",
  entries: [
    { kind: 'batch', number: 1, name: 'This week', open: true, top: true, tasks: [1, 2] },
    { kind: 'task', number: 3, open: false, top: false },
  ],
  finished: [{ kind: 'task', number: 0, status: 'complete', batch: null, at: '2026-11-25T10:00:00Z' }],
};

export const activity = (layer: number, extra: Partial<QueueActivity> = {}): QueueActivity => ({
  held_by: [],
  held_close: null,
  fold_lines: [],
  surface_additions: [],
  surface_additions_by: null,
  act_id: `1.${layer + 1}`,
  scheduling_hold: null,
  slot_wait: null,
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
  binding: null,
  delegations: null,
  source: null,
  plugin: null,
  suggested_reviews: [],
  reopen_refused: null,
  settings: [],
  ...extra,
});

/** The inputs each action's command takes, as the server lists them. */
const NEEDS: Record<string, string[]> = {
  block: ['reason'],
  fail: ['reason'],
  skip: ['note'],
  reopen: ['note'],
  own_layer: ['note'],
  withdraw_close: ['note'],
  hand_off: ['note'],
  assign: ['assignee'],
  attach_pr: ['artifact'],
  approve: ['note'],
  changes: ['note'],
  declined: ['note'],
  stop_waiting: ['note'],
  wait: ['task', 'reason'],
  mark: ['question'],
  mark_concern: ['note'],
  mark_proceed: ['note'],
  mark_revise: ['note', 'outcome'],
  mark_drop: ['note'],
  mark_refer: ['note'],
  mark_withdraw: ['note'],
  note: ['note'],
  drop: ['note'],
  archive: ['note'],
  answer: ['answer'],
  route: ['assignee', 'note'],
  withdraw: ['note'],
  supersede: ['question'],
  ask: ['answerer', 'decision', 'lean'],
  priority: ['priority'],
};

/** An action the viewer may take now. */
export const can = (action: string, extra: Partial<QueueAction> = {}): QueueAction => ({ action, enabled: true, reasons: [], needs: NEEDS[action] ?? [], returns: [], ends_listen: false, ...extra });

/** An action shown disabled, with each reason that holds, in the server's words. */
export const cannot = (action: string, words: string | string[], extra: Partial<QueueAction> = {}): QueueAction =>
  can(action, { enabled: false, reasons: [words].flat().map((w) => ({ kind: 'state', site: 'step', words: w })), ...extra });

/** The task controls a witness has on an open task (the owner's are the same). */
export const witnessTaskActions = (waitsOn: number[] = []): QueueAction[] => [
  can('new_activity'),
  can('wait'),
  ...waitsOn.map((on) => can('stop_waiting', { on })),
  can('labels'),
  can('mark'),
  can('note'),
  can('priority'),
  can('reset'),
  can('reset_documents'),
  can('drop'),
  can('archive'),
];

export const taskPage: QueueTaskPage = {
  gates: null,
  counts: { chat_unread: 0, open_questions: 0 },
  // Andrew's list (sunna/queue#22): his ready review's decisions, the done draft's reopen, and the task's controls.
  actions: {
    task: [
      { action: 'new_activity', enabled: true, reasons: [], needs: [], returns: [], ends_listen: false },
      { action: 'wait', enabled: true, reasons: [], needs: ['task', 'reason'], returns: [], ends_listen: false },
      { action: 'stop_waiting', enabled: true, reasons: [], needs: ['note'], returns: [], ends_listen: false, on: 2 },
      { action: 'labels', enabled: true, reasons: [], needs: [], returns: [], ends_listen: false },
      { action: 'mark', enabled: true, reasons: [], needs: ['question'], returns: [], ends_listen: false },
      { action: 'waive_all', enabled: true, reasons: [], needs: [], returns: [], ends_listen: false },
      { action: 'note', enabled: true, reasons: [], needs: ['note'], returns: [], ends_listen: false },
      { action: 'priority', enabled: true, reasons: [], needs: ['priority'], returns: [], ends_listen: false },
      { action: 'reset', enabled: true, reasons: [], needs: [], returns: [], ends_listen: false },
      { action: 'reset_documents', enabled: true, reasons: [], needs: [], returns: [], ends_listen: false },
      { action: 'drop', enabled: true, reasons: [], needs: ['note'], returns: [], ends_listen: false },
      { action: 'archive', enabled: true, reasons: [], needs: ['note'], returns: [], ends_listen: false },
    ],
    steps: {
      '1.1': [{ action: 'reopen', enabled: false, reasons: [{ kind: 'state', site: 'step', words: '1.1 reopens once 1.2 is decided or reopened first.' }], needs: ['note'], returns: [], ends_listen: false }],
      '1.2': ['approve', 'changes', 'declined', 'waive', 'block', 'skip', 'assign'].map((action) => ({ action, enabled: true, reasons: [], needs: ['changes', 'declined', 'approve'].includes(action) ? ['note'] : action === 'block' ? ['reason'] : action === 'skip' ? ['note'] : action === 'assign' ? ['assignee'] : [], returns: [], ends_listen: false })),
    },
    questions: {},
  },
  questions: [],
  thread: 'threads/work-task-1',
  task: { ...task(1, 'On rivers'), open_layer: 1 },
  frozen: null,
  successors: null,
  waivers: [],
  resets: [],
  merge: null,
  priority: { offered: true, reason: null },
  layers: [[activity(0)], [activity(1)]],
  waits_on: [{ number: 2, title: 'On lakes', reason: 'the lakes essay sets the frame' }],
  waiting_tasks: [],
  history: [
    { id: 1, event_number: 1, ordinal: 0, act_id: '1.1', what: 'done', outcome: 'done', pin: 'abc1234', note: 'First full draft.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T10:00:00Z' },
    { id: 2, event_number: 2, ordinal: 0, act_id: null, what: 'opened', outcome: null, pin: null, note: null, actor_kind: 'witness', actor_id: 'a1', at: '2026-11-20T10:00:00Z' },
  ],
};

/** A review waived, not approved (sunna#180, #181), and a merge's review the platform holds (sunna#182). */
export const waivedTaskPage: QueueTaskPage = {
  ...taskPage,
  actions: { task: witnessTaskActions(), steps: { '1.3': [can('block'), can('skip'), can('assign'), can('attach_pr')] }, questions: {} },
  task: { ...taskPage.task, open_layer: 2 },
  layers: [
    [activity(0)],
    [activity(1, { assignee: 'resident:r1', status: 'done', view: 'done', waived_by: 'resident:r1', waived_from: '1.1' })],
    [activity(2, { act_id: '1.3', name: 'PR review', type: 'review', assignee: 'resident:r2', status: 'active', view: 'active', action: 'merge', destination: 'staging', artifact: 'github:pr/201', merge_gate: 'Waiting on CI: 2 pending, 0 failed.' })],
  ],
  history: [
    { id: 3, event_number: 3, ordinal: 0, act_id: '1.3', what: 'auto-merge held', outcome: 'ci_pending', pin: null, note: 'Waiting on CI: 2 pending, 0 failed.', actor_kind: 'platform', actor_id: null, at: '2026-11-29T12:00:00Z' },
    { id: 4, event_number: 4, ordinal: 0, act_id: '1.2', what: 'waived', outcome: 'waived', pin: null, note: 'Waived under the standing waiver from 1.1.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T11:00:00Z' },
    { id: 5, event_number: 5, ordinal: 0, act_id: '1.1', what: 'standing waiver', outcome: 'resident:r1', pin: null, note: 'Lily waives her later reviews on this task.', actor_kind: 'resident', actor_id: 'r1', at: '2026-11-29T10:00:00Z' },
    ...taskPage.history,
  ],
};

export const docContext: DocumentContext = {
  threads: [],
  binding: null,
  returns: null,
  citation: 'house/rookery:doc/plans/week.md',
  revision: '0123456789abcdef',
  resident_id: null,
  mine: null,
  house: { path: 'threads/doc-plans-week', title: 'On the week', doc: 'plans/week.md', replies: 2 },
  tasks: [{ number: 1, title: 'On rivers', project: 'oneiroi', status: 'open' }],
  review: { ...card(1, 'On rivers', 'witness:a1', 'ready', 1), gated: true, artifact: 'house/rookery:doc/plans/week.md' },
  merge: null,
  // Andrew's decisions on his review (sunna/queue#22).
  review_actions: ['approve', 'waive', 'changes', 'declined'].map((action) => ({ action, enabled: true, reasons: [], needs: action === 'waive' ? [] : ['note'], returns: [], ends_listen: false })),
};

export const weekDoc: HouseDoc = { path: 'plans/week.md', title: 'The week', content: '# The week\n\nMonday: the river essay.\n\nTuesday: review.' };

// ---- Task #197: a review bound to its activity (client#41, #42 and #58) ----

/** The revision 1.2 opened, and the head the week's plan has moved to since. */
export const OPENED = '0123456789abcdef0123456789abcdef01234567';
export const HEAD = 'fedcba9876543210fedcba9876543210fedcba98';

export const reviewHold = (kind: ReviewHold['kind'], words: string, more: Partial<ReviewHold> = {}): ReviewHold => ({ kind, words, ...more });

/** 1.2's binding (sunna/queue#3): its revision, readable, approving authorizing 1.3's merge, each move free but Unwaive (not waived). */
export const reviewBinding: ReviewBinding = {
  activity: '1.2',
  hold: null,
  revision: OPENED,
  readable: true,
  unreadable: null,
  own_page: false,
  authorizes: { kind: 'gated', gated: [{ act: '1.3', type: 'merge', artifact: null, destination: 'staging' }], words: 'Approving 1.2 authorizes 1.3 merge into staging' },
  state: null,
  controls: { approve: null, changes: null, declined: null, waive: null, unwaive: reviewHold('not_waived', '1.2 is not waived') },
};

/** The document screen opened for 1.2 (client#41). */
export const boundDocContext: DocumentContext = { ...docContext, binding: reviewBinding, revision: OPENED, review: docContext.review && { ...docContext.review, act: '1.2' } };

/** The week's plan at each commit: the words 1.2 opened, and the head's since. */
export const weekAt = (path: string, at?: string | null): HouseDoc =>
  at === OPENED ? { ...weekDoc, path, commit: OPENED, head: HEAD } : { ...weekDoc, path, content: '# The week\n\nMonday: the river essay, second draft.\n\nTuesday: review.', commit: HEAD, head: HEAD };

/** The viewer's reviews on the backlog's cards (sunna/queue#52): one submittable on #1; on #2 two submittable, one held behind its layer, and its pull request's, waiting on its merge; on #3 a held one, then a pull request's hers to submit, read on its own page. */
export const reviewEntry = (task: number, act: string, more: Partial<ReviewEntry> = {}): ReviewEntry => ({
  task,
  act,
  name: 'Review',
  layer: 1,
  position: 0,
  artifact: 'house/rookery:doc/plans/week.md',
  slot: 'draft',
  revision: OPENED,
  readable: true,
  unreadable: null,
  own_page: false,
  authorizes: null,
  state: null,
  controls: null,
  hold: null,
  opens: { kind: 'document', url: null },
  submittable: true,
  ...more,
});

export const reviewEntries: { entries: ReviewEntry[] } = {
  entries: [
    reviewEntry(1, '1.2'),
    reviewEntry(2, '2.2', { artifact: 'house/rookery:doc/herons.md' }),
    reviewEntry(2, '2.5', { artifact: 'house/rookery:doc/herons.md', position: 1 }),
    reviewEntry(2, '2.3', { artifact: 'house/rookery:doc/herons.md', revision: HEAD, layer: 2, hold: reviewHold('layer_to_open', 'waits for layer 3 to open', { layer: 3 }), submittable: false }),
    reviewEntry(2, '2.4', { artifact: 'github:pr/236', slot: 'pr', revision: '2222222bbbb', readable: false, own_page: true, opens: { kind: 'pull_request', url: 'https://github.com/SwaggerAllen/Oneiroi/pull/236' }, hold: reviewHold('awaiting_merge', 'approved: waits for its pull request to merge'), submittable: false }),
    reviewEntry(3, '3.2', { hold: reviewHold('question_open', 'waits on 3.2/q1', { questions: ['3.2/q1'] }), submittable: false }),
    reviewEntry(3, '3.4', { artifact: 'github:pr/241', slot: 'pr', revision: '4444444dddd', readable: false, own_page: true, layer: 2, opens: { kind: 'pull_request', url: 'https://github.com/SwaggerAllen/Oneiroi/pull/241' } }),
  ],
};

export const backfill: BackfillStatus = { day: '2026-11-02', pass: 'domains', passes: ['scenes', 'domains'], turn: 3, to: '2026-11-29', his: ['work'], hers: ['writing'] };

export const agreement = {
  persons: { witness: 'Andrew', resident: 'Lily' },
  domains: [
    { person: 'witness', domain: 'work' },
    { person: 'resident', domain: 'writing' },
  ],
} as unknown as Agreement;

// ---- Work's tabs (task #50, client#33 to #35, client#85) ----

/** A question (sunna#197), by default task #1's first beside 1.2, open, to Andrew, with its lean. */
export const question = (extra: Partial<QueueQuestionListed> = {}): QueueQuestionListed => ({
  citation: '1.2/q1',
  task: 1,
  asks: '1.2',
  n: 1,
  alias: null,
  asker: 'resident:r1',
  answerer: 'witness:a1',
  owner: 'resident:r1',
  decision: 'Is the river essay one piece or two?',
  lean: 'One piece, in two parts.',
  lean_recorded: true,
  subject: null,
  discussion: null,
  status: 'open',
  answer: null,
  answered_by: null,
  answered_at: null,
  note: null,
  closed_by: null,
  closed_at: null,
  routed: null,
  supersedes: null,
  superseded_by: null,
  asked_at: '2026-11-28T09:00:00Z',
  removed: false,
  title: 'On rivers',
  open_for: null,
  ...extra,
});

/**
 * Questions across two tasks (sunna#197): two open (one passed to Andrew
 * by Lily), one answered, one withdrawn (a migrated skip, its lean not
 * recorded), one superseded and its successor, and one kept under a
 * removed step.
 */
export const questions: QueueQuestionListed[] = [
  question({ subject: 'lily:doc/essays/rivers.md@abc1234', discussion: 'threads/work-task-1', routed: { from: 'resident:r1', note: 'His call; I lean one piece.' }, asker: 'coder:r1' }),
  question({ citation: '2.1/q1', task: 2, asks: '2.1', answerer: 'resident:r1', owner: 'resident:r2', asker: 'resident:r2', decision: 'Which heron colony does it follow?', lean: 'The one on the lake.', title: 'The herons', asked_at: '2026-11-29T09:00:00Z' }),
  question({ citation: '1.1/q1', asks: '1.1', answerer: 'resident:r2', decision: 'Keep the title?', lean: 'Keep it.', status: 'answered', answer: 'Keep it; no documents change.', answered_by: 'resident:r2', answered_at: '2026-11-27T12:00:00Z', asked_at: '2026-11-26T12:00:00Z' }),
  question({ citation: '1.1/q2', asks: '1.1', n: 2, alias: '1.5', answerer: 'witness:a1', decision: 'Move the essay to the house?', lean: null, lean_recorded: false, status: 'withdrawn', note: 'Not needed after all.', closed_by: 'witness:a1', closed_at: '2026-11-27T13:00:00Z', asked_at: '2026-11-26T13:00:00Z' }),
  question({ citation: '1.1/q3', asks: '1.1', n: 3, decision: 'Two sections or three?', status: 'superseded', superseded_by: '1.1/q4', closed_by: 'resident:r1', closed_at: '2026-11-27T14:00:00Z', asked_at: '2026-11-26T14:00:00Z' }),
  question({ citation: '1.1/q4', asks: '1.1', n: 4, decision: 'Two sections, or three with a coda?', status: 'answered', answer: 'Two.', answered_by: 'witness:a1', answered_at: '2026-11-27T16:00:00Z', supersedes: '1.1/q3', asked_at: '2026-11-27T14:00:00Z' }),
  question({ citation: '1.9/q1', asks: '1.9', decision: 'Add a map?', status: 'answered', answer: 'No map.', answered_by: 'witness:a1', answered_at: '2026-11-27T10:00:00Z', removed: true, asked_at: '2026-11-25T10:00:00Z' }),
];

/** The questions read's mock: by answerer (`me` for the viewer), task and status. */
export const questionsRead =
  (all: QueueQuestionListed[], me = 'witness:a1') =>
  (filter: { answerer?: string | null; task?: number | null; status?: string[] } = {}) =>
    all.filter((q) => (!filter.answerer || q.answerer === (filter.answerer === 'me' ? me : filter.answerer)) && (!filter.task || q.task === filter.task) && (!filter.status?.length || filter.status.includes(q.status)));

/** The one-question read's mock: by citation or an old alias. */
export const questionRead = (all: QueueQuestionListed[]) => (task: number, id: string) => {
  const q = all.find((x) => x.task === task && (x.citation === id || x.alias === id));
  if (!q) throw new Error('not found');
  return { question: q };
};

/** Work's Chat: task #1's thread with an unread post and its draft's work document thread; task #2's thread. */
export const workThreads: WorkThreads = {
  commit: '45f732b',
  tasks: [
    {
      number: 1,
      title: 'On rivers',
      project: 'oneiroi',
      owner: 'resident:r1',
      members: ['resident:r1', 'witness:a1'],
      thread: { path: 'threads/work-task-1', title: 'Task #1 · On rivers', thread_kind: 'task', doc: null, replies: 4, last_at: '2026-11-29T11:00:00Z', unread: 1, seen: '2026-11-29T10:00:00Z' },
      doc_threads: [{ path: 'threads/work-doc-1-rivers', title: 'On rivers · the draft', thread_kind: 'work_doc', doc: 'lily:doc/essays/rivers.md', replies: 2, last_at: '2026-11-29T10:30:00Z', unread: 0, seen: null }],
    },
    {
      number: 2,
      title: 'The herons',
      project: 'oneiroi',
      owner: 'resident:r2',
      members: ['resident:r2'],
      thread: { path: 'threads/work-task-2', title: 'Task #2 · The herons', thread_kind: 'task', doc: null, replies: 1, last_at: '2026-11-28T09:00:00Z', unread: 0, seen: null },
      doc_threads: [],
    },
  ],
};

/** A task's thread: the platform's lines, a person's post, and a link line to a post in its work document thread. */
export const taskThread: HouseDoc = {
  path: 'threads/work-task-1',
  title: 'Task #1 · On rivers',
  thread_kind: 'task',
  task: 1,
  content: '',
  trunk: { path: 'threads/work-task-1/trunk.md', meta: { by: 'the platform', posted_at: '2026-11-20T10:00:00Z', thread_kind: 'task', task: '1' }, body: 'Task #1, On rivers, opened.' },
  replies: [
    { path: 'threads/work-task-1/replies/0001-platform.md', meta: { reply: '1', by: 'the platform', by_kind: 'platform', at: '2026-11-29T10:00:00Z' }, by_kind: 'platform', body: '1.1 Draft finished at abc1234.' },
    { path: 'threads/work-task-1/replies/0002-lily.md', meta: { reply: '2', by: 'Lily', by_kind: 'resident', at: '2026-11-29T10:20:00Z' }, by_kind: 'resident', body: 'The draft is up; the middle section is the one I am least sure of.' },
    {
      path: 'threads/work-task-1/replies/0003-link.md',
      meta: { reply: '3', by: 'the platform', by_kind: 'link', at: '2026-11-29T10:30:00Z' },
      by_kind: 'link',
      link: { thread: 'threads/work-doc-1-rivers', reply: 2, doc: 'lily:doc/essays/rivers.md', author: 'Scarlett', first_words: 'The second river reads as a' },
      body: 'Scarlett in lily:doc/essays/rivers.md: The second river reads as a…',
    },
  ],
};

// ---- a task's sessions in Work's Chat (task #257: client#43, sunna/work#3, sunna/coder#3) ----

/** Task #1's sessions for Andrew: Lily's open to him, Scarlett's locked (she has not agreed), and Lily's coder's worker. */
export const taskSessions: TaskSessions = {
  residents: [
    { resident_id: 'r1', name: 'Lily', session_key: 'work-1-r1', state: 'open', readable: true, writable: true, locked_reason: null },
    { resident_id: 'r2', name: 'Scarlett', session_key: 'work-1-r2', state: 'open', readable: false, writable: false, locked_reason: 'not_agreed' },
  ],
  worker: { resident_id: 'r1', name: "Lily's coder", state: 'working', started_at: '2026-11-29T09:00:00Z' },
};

/** The same task closed: Lily's session reads, with no box. */
/** A round in task #1's thread, in its second pass, Lily's turn out (seshat/turns#2). */
export const taskThreadRound: TaskRounds = {
  rounds: [{ thread: 'threads/work-task-1', round_id: 'b1f0c2d4-0000-4000-8000-000000000001', pass: 2, current: 'r1', started_at: '2026-11-29T10:05:00Z', by: 'witness:a1' }],
};

export const closedTaskSessions: TaskSessions = {
  residents: taskSessions.residents.map((r) => ({ ...r, state: 'closed', writable: false })),
  worker: { ...(taskSessions.worker as NonNullable<TaskSessions['worker']>), state: 'released' },
};

/**
 * Task #1 before anyone wrote to its residents (sunna/work#5): Lily has
 * agreed and has no session, so his first message would open hers to him;
 * Scarlett has not agreed and has none, so he has no box for her.
 */
export const noSessionYetSessions: TaskSessions = {
  residents: [
    { resident_id: 'r1', name: 'Lily', session_key: null, state: 'none', readable: false, writable: true, locked_reason: null },
    { resident_id: 'r2', name: 'Scarlett', session_key: null, state: 'none', readable: false, writable: false, locked_reason: 'not_agreed' },
  ],
  worker: null,
};

/** The same task once his first message opened Lily's (sunna/work#5). */
export const firstOpenedSessions: TaskSessions = {
  residents: [{ ...noSessionYetSessions.residents[0], session_key: 'work-1-r1', state: 'open', readable: true }, noSessionYetSessions.residents[1]],
  worker: null,
};

/** Lily looked after by another witness: her session exists, without words or box. */
export const otherWitnessSessions: TaskSessions = {
  residents: [{ resident_id: 'r1', name: 'Lily', session_key: 'work-1-r1', state: 'open', readable: false, writable: false, locked_reason: 'other_witness' }],
  worker: null,
};

const workMessage = (n: number, role: string, content: string): Message => ({
  cursor: `1.${n}`,
  session_key: 'work-1-r1',
  turn_ref: `w-${Math.ceil(n / 2)}`,
  role,
  content,
  sent_at: `2026-11-29T11:${String(n + 10).padStart(2, '0')}:00Z`,
  actor: { kind: role === 'user' ? 'witness' : 'resident', id: null, model: null },
  refusal: false,
  instant_inferred: false,
  domain: null,
  domain_tagged: false,
});

/** Lily's task session on #1, read through the conversation's own route. */
export const workTranscript: Transcript & { more: boolean } = {
  session: {
    key: 'work-1-r1',
    resident_id: 'r1',
    kind: 'work',
    adapter: null,
    runtime: null,
    label: null,
    title: 'Work · #1',
    place: null,
    writable: true,
    participants: null,
    shared: false,
    turns: 2,
    opened_at: '2026-11-29T09:00:00Z',
    last_turn_at: '2026-11-29T11:14:00Z',
    summary: null,
    compacted_through: null,
    domain: null,
  },
  messages: [
    workMessage(1, 'user', 'Why does the middle section lean on the lake rather than the river?'),
    workMessage(2, 'assistant', 'Because the lake is where the river stops being one thing. I can say that plainly in the draft; the decision on it belongs on 1.2.'),
  ],
  drew_on: {},
  more: false,
};

/** Task #1's thread with a post by Lily's coder (sunna/coder#3), which the worker's entry shows. */
export const taskThreadWithWorker: HouseDoc = {
  ...taskThread,
  replies: [
    ...(taskThread.replies ?? []),
    { path: 'threads/work-task-1/replies/0004-coder.md', meta: { reply: '4', by: "Lily's coder", by_kind: 'resident', at: '2026-11-29T11:30:00Z' }, by_kind: 'resident', body: 'The middle section moved to the lake at 1.2; the build follows the pin.' },
  ],
};

/** Work's Records for task #1: the design operative with two earlier pins, a review's evidence, a source; Andrew may move them. */
export const records: QueueRecords = {
  tasks: [
    {
      number: 1,
      title: 'On rivers',
      owner: 'resident:r1',
      may_move: true,
      groups: [
        {
          group: 'proposal',
          records: [
            {
              key: 'slot:draft',
              slot: 'draft',
              role: 'draft',
              operative: { citation: 'lily:doc/essays/rivers.md@c3c3c3c', pin: 'c3c3c3c3c3', why: 'the review open on it' },
              superseded: [
                { citation: 'lily:doc/essays/rivers.md@b2b2b2b', pin: 'b2b2b2b2b2', superseded_by: 'c3c3c3c3c3' },
                { citation: 'lily:doc/essays/rivers.md@a1a1a1a', pin: 'a1a1a1a1a1', superseded_by: 'b2b2b2b2b2' },
              ],
              attached: false,
              matched_by: ['witness:a1'],
            },
          ],
        },
        {
          group: 'review_evidence',
          records: [{ key: 'review:1.2', slot: null, role: 'review', operative: { citation: 'lily:doc/essays/rivers.md@b2b2b2b', pin: 'b2b2b2b2b2', why: '1.2 asked for changes' }, superseded: [], attached: false, matched_by: [] }],
        },
        {
          group: 'supporting',
          records: [{ key: 'source:lily:doc/notes/the-lake.md', slot: null, role: 'source', operative: { citation: 'lily:doc/notes/the-lake.md', pin: null, why: 'its current pin' }, superseded: [], attached: true, matched_by: [] }],
        },
      ],
    },
  ],
};

/** The task page with its counts (client#85). */
export const taskPageCounted: QueueTaskPage = { ...taskPage, counts: { chat_unread: 1, open_questions: 2 }, thread: 'threads/work-task-1' };

/** Task #1 with its questions (sunna#197): beside 1.1 and 1.2, and one kept under the removed 1.9. */
export const taskPageQuestions: QueueTaskPage = { ...taskPageCounted, counts: { chat_unread: 1, open_questions: 1 }, questions: questions.filter((q) => q.task === 1) };

/** The queue's api, for the Work pages. */
/** The household's activity plugins (sunna/queue#34): the queue's built in, influencer conditional with what it still needs. */
export const housePlugins: { plugins: ActivityPluginListed[] } = {
  plugins: [
    {
      key: 'queue',
      version: 1,
      builtin: true,
      state: 'enabled',
      needs: [],
      activities: [
        { key: 'queue.draft@1', verbs: ['draft'], holders: ['resident', 'witness'], gated: false, settings: [] },
        { key: 'queue.review@1', verbs: ['review'], holders: ['resident', 'witness'], gated: false, settings: [] },
        { key: 'queue.merge@1', verbs: ['merge'], holders: ['platform'], gated: true, settings: [] },
      ],
      asks: [],
      enabled: null,
    },
    {
      key: 'influencer',
      version: 1,
      builtin: false,
      state: 'conditional',
      needs: [
        { key: 'subscription', words: 'your attested subscription to the community list', met: false },
        { key: 'mask', words: 'the mask attested', met: false },
      ],
      activities: [
        { key: 'influencer.pass@1', verbs: ['pass'], holders: ['resident'], gated: false, settings: [] },
        { key: 'influencer.review@1', verbs: ['review'], holders: ['witness'], gated: false, settings: [] },
        { key: 'influencer.deliver@1', verbs: ['deliver'], holders: ['reader'], gated: true, settings: [] },
      ],
      asks: [{ key: 'resident', label: 'the resident it is bound to', kind: 'resident' }],
      enabled: null,
    },
    {
      key: 'checkin',
      version: 1,
      builtin: false,
      state: 'enabled',
      needs: [],
      activities: [
        {
          key: 'checkin.thread@1',
          verbs: ['checkin-thread'],
          holders: ['platform'],
          gated: false,
          settings: [
            { key: 'name', kind: 'string', bound: 40, witness_only: false },
            { key: 'label', kind: 'string', bound: 120, witness_only: false },
          ],
        },
        {
          key: 'checkin.reply@1',
          verbs: ['checkin-reply'],
          holders: ['resident'],
          gated: false,
          settings: [
            { key: 'name', kind: 'string', bound: 40, witness_only: false },
            { key: 'label', kind: 'string', bound: 120, witness_only: false },
            { key: 'words', kind: 'string', bound: 4000, witness_only: true },
            { key: 'parts', kind: 'parts', bound: null, witness_only: true },
          ],
        },
      ],
      asks: [],
      enabled: { by: 'platform', at: '2026-12-28T07:00:00Z', note: null },
    },
  ],
};

export const queueApi: ApiMocks = {
  householdShelf: shelf,
  me,
  queue: overview,
  activityPlugins: housePlugins,
  queueActivities: cards,
  // Questions as their own object (sunna#197): the list read and the one-question read.
  queueQuestions: questionsRead(questions),
  queueQuestion: questionRead(questions),
  queueBacklog: backlog,
  // The viewer's reviews on the cards (client#184).
  queueReviewEntries: reviewEntries,
  // Work's waiting view (sunna#191): a member's ready and active steps now; their waiting ones later.
  queueWaiting: (who: string) => ({
    who,
    now: cards.filter((c) => c.assignee === who && (c.view === 'ready' || c.view === 'active')),
    later: cards.filter((c) => c.assignee === who && c.view === 'waiting').map((c) => ({ ...c, until: `task #${c.task}'s layer ${c.layer + 1} opens` })),
    // The open questions they answer (sunna#197), counted with now.
    questions: questions.filter((q) => q.answerer === who && q.status === 'open'),
    ready: [],
    not_scheduled: [],
    owned: [],
  }),
  queueTask: taskPageCounted,
  // Triage (client#44): nothing in it.
  queueTriage: { open: [], decided: [], count: 0, holding: 0 },
  // The witness's resets (sunna#205, #206): each goes through.
  queueResetTemplate: { ok: true },
  queueResetDocuments: { ok: true },
  queueRecords: (filter) => (filter?.task && filter.task !== 1 ? { tasks: [] } : records),
  // A task's sessions (client#43): task #1's for Andrew, none elsewhere; Lily's work session's transcript.
  householdTaskSessions: (task: number) => (task === 1 ? taskSessions : { residents: [], worker: null }),
  // His first message to her on a task opens her session there (sunna/work#5).
  householdTaskSessionOpen: (task: number, resident: string) => ({ key: `work-${task}-${resident}` }),
  // No round running in a task's threads (seshat/turns#2), and a stop that goes through.
  householdTaskRounds: { rounds: [] },
  householdTaskRoundStop: { ok: true },
  transcriptPage: workTranscript,
  householdWorkThreads: (filter) => ({ commit: workThreads.commit, tasks: workThreads.tasks.filter((t) => (!filter?.task || t.number === filter.task) && (!filter?.unread || t.thread.unread + t.doc_threads.reduce((n, d) => n + d.unread, 0) > 0)) }),
  householdRead: (path: string) => (path === 'threads/work-task-1' ? taskThread : weekDoc),
  unread: { residents: [], house: { count: 0, threads: {}, seen: {} }, work: { count: 1, threads: { 'threads/work-task-1': 1 }, seen: { 'threads/work-task-1': '2026-11-29T10:00:00Z' } } },
  backfill: (id) => (id === 'r1' ? backfill : null),
  agreement,
  documentContext: { ...docContext, threads: [
    { path: 'threads/doc-plans-week', title: 'On the week', thread_kind: 'house', task: null },
    { path: 'threads/work-doc-1-week', title: 'The week, for task #1', thread_kind: 'work_doc', task: 1 },
  ] },
};

// ---- her work line's parallel runs (house task #27: sunna#265, #165, #166, #169) ----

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
  consent: null,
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
  // Her coder's caps beneath N (sunna#215): code full, one waiting; one
  // step waiting on input and not counted (sunna/coder#5).
  caps: {
    code: { cap: 4, count: 4, counted: ['120.8', '121.9', '123.8', '124.8'], input: ['198.8'], waiting: ['125.8'] },
    docs: { cap: 4, count: 1, counted: ['126.5'], input: [], waiting: [] },
    words: 'code: 4 of 4 (120.8, 121.9, 123.8, 124.8), not counting 198.8 (waiting on input); docs: 1 of 4 (126.5); waiting for code: 125.8',
  },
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

export const oldServer: WorkLine = (({ runs: _r, parallel: _p, money: _m, caps: _c, ...rest }) => rest)(twoRuns);

/** Task 1's page with its second step held by Lily's line. */
export const taskPageRunning: QueueTaskPage = { ...taskPage, actions: { task: witnessTaskActions([2]), steps: { '1.2': [can('block'), can('fail'), can('skip'), can('assign'), can('runs_back')] }, questions: {} }, layers: [[activity(0)], [activity(1, { assignee: 'resident:r1', view: 'active', gated: false })]] };

/** The bell's entry for a stop that paused two runs (brain#167). */
export const stoppedTwo: NeedsYouEntry = {
  kind: 'work_stopped',
  ref: '3.1',
  since: '2026-11-29T11:50:00Z',
  screen: 'queue',
  long: false, counted: true,
  about: {
    task: 3,
    act: '3.1',
    by: 'witness',
    words: 'Her work line rests: you stopped its run',
    ...({ runs: [{ task: 1, act: '1.2', title: 'Work · #1' }, { task: 2, act: '2.1', title: 'Work · #2' }] } as object),
  },
};

// ---- Resolve conflicts, the merge pass and the reset buttons (task #56: sunna#198 to #207) ----

const PR = 'github:pr/236';

/** A task on doc-to-pr's resolve-conflicts version (sunna#198): the implement done, resolve-conflicts open, the as-built and PR reviews after it. */
const resolveLayers = (resolve: Partial<QueueActivity> = {}): QueueActivity[][] => [
  [activity(0, { act_id: '1.1', name: 'Implement with maintained docs', type: 'implement', slot: 'pr', artifact: PR, assignee: 'coder:r1', gated: false })],
  [activity(1, { act_id: '1.2', name: 'Resolve conflicts', type: 'resolve-conflicts', slot: 'pr', artifact: PR, assignee: 'coder:r1', status: 'active', view: 'active', gated: false, ...resolve })],
  [
    activity(2, { act_id: '1.3', name: 'As-built review', type: 'review', slot: 'pr', artifact: PR, assignee: 'resident:r1', status: 'pending', view: 'waiting', throwback: '1.1' }),
    activity(2, { act_id: '1.4', position: 1, name: 'PR review', type: 'review', slot: 'pr', artifact: PR, assignee: 'witness:a1', status: 'pending', view: 'waiting', action: 'merge', destination: 'staging', throwback: '1.1' }),
  ],
];

const fact = (extra: Partial<QueueMergeFact>): QueueMergeFact => ({
  kind: 'return',
  reason: 'conflict',
  pr: PR,
  head: '1111111aaaa',
  approved_head: '1111111aaaa',
  approved_base: 'b0b0b0b0000',
  failed_base: 'b1b1b1b1111',
  new_head: null,
  new_base: null,
  ahead: 'github:pr/233',
  bounces: 1,
  escalated: false,
  runs: [],
  words: 'Returned for conflict: github:pr/233 merged ahead and staging no longer merges cleanly into 1111111.',
  at: '2026-12-10T09:00:00Z',
  ...extra,
});

/** Its failed checks re-run once (sunna#201): neither a return nor a bounce. */
export const rerunFact = fact({ kind: 'rerun', reason: 'rerun', head: '2222222bbbb', approved_head: null, approved_base: null, failed_base: null, ahead: null, bounces: 1, runs: [9001, 9002], words: "2222222's failed Actions jobs re-run (runs 9001, 9002): the head's one re-run (sunna#201).", at: '2026-12-10T11:00:00Z' });

/** A conflict return (sunna#202, #204), then a re-run on the new head. */
export const conflictFact = fact({ new_head: '2222222bbbb', new_base: 'b1b1b1b1111' });

export const resolveTaskPage: QueueTaskPage = {
  ...taskPage,
  actions: { task: witnessTaskActions(), steps: { '1.2': [can('block'), can('finish'), can('fail'), can('skip'), can('assign')] }, questions: {} },
  task: { ...taskPage.task, title: 'Resolve conflicts, the merge pass and the reset buttons', template: 'doc-to-pr', template_version: 3, resolve_conflicts: true, bounces: 1, open_layer: 1 },
  waits_on: [],
  layers: resolveLayers(),
  merge: { latest: rerunFact, facts: [conflictFact, rerunFact], bounces: 1, escalated: false, escalation: null, range_diff: null },
  history: [
    { id: 6, event_number: 6, ordinal: 0, act_id: '1.2', what: 'checks re-run', outcome: null, pin: '2222222bbbb', note: rerunFact.words, actor_kind: 'platform', actor_id: null, at: '2026-12-10T11:00:00Z' },
    { id: 7, event_number: 7, ordinal: 0, act_id: '1.2', what: 'returned', outcome: 'conflict', pin: '1111111aaaa', note: conflictFact.words, actor_kind: 'platform', actor_id: null, at: '2026-12-10T09:00:00Z' },
    ...taskPage.history,
  ],
};

/** After the return, resolve-conflicts finished on the new head: the reviews judge by the range-diff (sunna#202). */
export const rangeDiffTaskPage: QueueTaskPage = {
  ...resolveTaskPage,
  actions: { task: witnessTaskActions(), steps: { '1.3': [can('skip'), can('assign')], '1.4': [can('approve'), can('changes'), can('declined'), can('waive'), can('block'), can('skip')] }, questions: {} },
  task: { ...resolveTaskPage.task, open_layer: 2 },
  layers: resolveLayers({ status: 'done', view: 'done', pin: '2222222bbbb' }).map((l, i) => (i === 2 ? l.map((a) => ({ ...a, status: 'pending', view: 'ready' as const })) : l)),
  merge: { ...resolveTaskPage.merge!, latest: conflictFact, facts: [conflictFact], range_diff: { old_base: 'b0b0b0b0000', old_head: '1111111aaaa', new_base: 'b1b1b1b1111', new_head: '2222222bbbb', command: 'git range-diff b0b0b0b0000..1111111aaaa b1b1b1b1111..2222222bbbb' } },
};

/** The third return escalated to the witness (sunna#203), his question beside resolve-conflicts. */
export const escalatedTaskPage: QueueTaskPage = {
  ...resolveTaskPage,
  actions: { task: witnessTaskActions(), steps: { '1.2': [can('block'), can('fail'), cannot('skip', closeWaits('1.2', '1.2/q1', 'Andrew')), can('assign')] }, questions: { '1.2/q1': [can('answer'), can('withdraw'), can('supersede')] } },
  task: { ...resolveTaskPage.task, bounces: 2, escalated: true },
  layers: resolveLayers({ status: 'done', view: 'done' }),
  // The platform's question to the witness beside resolve-conflicts, by citation (sunna#197, #203).
  questions: [question({ citation: '1.2/q1', asks: '1.2', asker: 'platform', answerer: 'witness:a1', owner: null, decision: 'Release github:pr/236 for another try, or handle it by hand?', lean: null, lean_recorded: false, asked_at: '2026-12-11T09:00:00Z', title: 'Resolve conflicts, the merge pass and the reset buttons' })],
  merge: {
    latest: fact({ reason: 'failing_checks', bounces: 2, escalated: true, ahead: null, words: 'Failing checks on 3333333 after its one re-run: the third return escalates to the witness.', head: '3333333cccc', at: '2026-12-11T09:00:00Z' }),
    facts: [conflictFact, rerunFact],
    bounces: 2,
    escalated: true,
    escalation: '1.2/q1',
    range_diff: null,
  },
};

/** A document reset (sunna#206): the pr detached, Lily's coder's taken step cancelled, an open question withdrawn by the platform (sunna#197). */
export const documentReset: QueueReset = {
  kind: 'documents',
  at: '2026-12-10T12:00:00Z',
  actor_kind: 'witness',
  actor_id: 'a1',
  reason: 'onto current flow',
  template: 'doc-to-pr',
  template_before: 'doc-to-pr',
  version_before: 3,
  version_after: 3,
  record: [
    { act_id: '1.1', name: 'Implement with maintained docs', type: 'implement', status: 'done', assignee: 'coder:r1', decision: null, pin: '1111111aaaa', answer: null, slot: 'pr', artifact: PR },
    { act_id: '1.2', name: 'Resolve conflicts', type: 'resolve-conflicts', status: 'active', assignee: 'coder:r1', decision: null, pin: null, answer: null, slot: 'pr', artifact: PR },
  ],
  slots: { pr: PR },
  detached: [PR, 'lily:design/x.md'],
  cancelled: [{ act_id: '1.2', holder: 'coder:r1' }],
  closed: [{ question: '1.2/q1', answerer: 'resident:r2' }],
  removed: ['1.1', '1.2', '1.3', '1.4'],
};

/** The task after its document reset: rebuilt as not started with new ids, the reset in its history and its inventory. */
export const resetTaskPage: QueueTaskPage = {
  ...resolveTaskPage,
  actions: { task: witnessTaskActions(), steps: { '1.6': [can('take'), can('block'), can('skip'), can('assign'), can('hand_off')] }, questions: {} },
  task: { ...resolveTaskPage.task, open_layer: 0, bounces: 0, documents: [{ role: 'pr', citation: null, key: 'pr', attached: false }] },
  layers: [
    [activity(0, { act_id: '1.6', name: 'Implement with maintained docs', type: 'implement', slot: 'pr', artifact: 'slot:pr', assignee: 'coder:r1', status: 'pending', view: 'ready', gated: false })],
    [activity(1, { act_id: '1.7', name: 'Resolve conflicts', type: 'resolve-conflicts', slot: 'pr', artifact: 'slot:pr', assignee: 'coder:r1', status: 'pending', view: 'waiting', gated: false })],
  ],
  merge: null,
  resets: [documentReset],
  // Its open question, withdrawn by the platform, kept under the removed 1.2 and still citable (sunna#197, #206).
  questions: [question({ citation: '1.2/q1', asks: '1.2', answerer: 'resident:r2', decision: 'Which base?', status: 'withdrawn', closed_by: 'platform', closed_at: '2026-12-10T12:00:00Z', note: 'Withdrawn by the document reset of 2026-12-10 (onto current flow); the lean stands.', removed: true })],
  history: [
    { id: 8, event_number: 8, ordinal: 0, act_id: null, what: 'reset', outcome: 'documents', pin: null, note: 'Documents reset by the witness: doc-to-pr version 3 → 3. Detached: github:pr/236, lily:design/x.md. Cancelled: 1.2 (coder:r1). Withdrawn by the platform: 1.2/q1 (resident:r2). Reason: onto current flow.', actor_kind: 'witness', actor_id: 'a1', at: '2026-12-10T12:00:00Z' },
    { id: 9, event_number: 9, ordinal: 0, act_id: '1.2', what: 'cancelled', outcome: null, pin: null, note: 'Cancelled by the document reset of 2026-12-10 (onto current flow).', actor_kind: 'witness', actor_id: 'a1', at: '2026-12-10T12:00:00Z' },
    { id: 10, event_number: 10, ordinal: 0, act_id: '1.2', what: '1.2/q1 withdrawn', outcome: null, pin: null, note: 'Withdrawn by the document reset of 2026-12-10 (onto current flow); the lean stands.', actor_kind: 'platform', actor_id: null, at: '2026-12-10T12:00:00Z' },
    { id: 11, event_number: 11, ordinal: 0, act_id: null, what: 'document detached', outcome: null, pin: null, note: PR, actor_kind: 'witness', actor_id: 'a1', at: '2026-12-10T12:00:00Z' },
    ...resolveTaskPage.history,
  ],
};

/** The document screen on the PR review after a return (sunna#202, #204): the merge pass's latest and the range-diff. */
export const prReviewDocContext: DocumentContext = {
  ...docContext,
  citation: PR,
  revision: '2222222bbbb',
  house: null,
  review: { ...card(1, 'Resolve conflicts, the merge pass and the reset buttons', 'witness:a1', 'ready', 2), act: '1.4', name: 'PR review', gated: true, action: 'merge', destination: 'staging', artifact: PR },
  merge: { latest: conflictFact, range_diff: rangeDiffTaskPage.merge?.range_diff ?? null },
};

// Her coder on a task's steps (sunna#218, #219): a step bound to a live conversation with two delegated runs, one done and one running,
// and a step her primary's usage limit blocked, its source turn named.
const coderStep = (layer: number, extra: Partial<QueueActivity>) => activity(layer, { assignee: 'coder:r1', type: 'implement', name: 'Build it', slot: null, gated: false, ...extra });

export const coderRuns: NonNullable<QueueActivity['delegations']> = [
  {
    delegation_id: '7d0c2a9e-1f53-4b8e-9a2c-3e4f5a6b7c8d',
    runtime: 'codex',
    model: 'gpt-6.3-astra',
    outcome: 'done',
    reason: null,
    started_at: '2026-12-13T09:10:00Z',
    ended_at: '2026-12-13T09:42:00Z',
    turn_ref: 't-118',
    worktree: '~/Oneiroi/lily-code/wt-1-2-client',
    brief: 'Build the client side of the queue area: the settings card, the bell entries and the task page pieces.',
    final_message: 'Done: three files, their tests and stories; lint, typecheck and the suite green.',
  },
  {
    delegation_id: '1b2c3d4e-5f60-4718-8293-a4b5c6d7e8f9',
    runtime: 'codex',
    model: null,
    outcome: null,
    reason: null,
    started_at: '2026-12-13T09:15:00Z',
    ended_at: null,
    turn_ref: 't-118',
    worktree: '~/Oneiroi/lily-code/wt-1-2-docs',
    brief: 'Bring the screen docs to what the client now shows.',
    final_message: null,
  },
];

export const coderTaskPage: QueueTaskPage = {
  ...taskPage,
  actions: { task: witnessTaskActions(), steps: { '1.2': [can('block'), can('fail'), can('skip'), can('assign')], '1.3': [can('reopen'), can('skip'), can('assign')] }, questions: {} },
  layers: [
    [activity(0)],
    [
      coderStep(1, {
        act_id: '1.2',
        view: 'active',
        status: 'active',
        binding: { state: 'live', runtime: 'claude-code', title: 'On rivers: the client', session_key: 's-coder-1', words: 'read in turn t-118' },
        delegations: coderRuns,
      }),
      coderStep(1, {
        act_id: '1.3',
        position: 1,
        name: 'Docs',
        view: 'blocked',
        status: 'blocked',
        reason: 'Claude Code usage limit; resets 2026-12-13 20:00 UTC',
        binding: { state: 'live', runtime: 'claude-code', title: 'On rivers: the docs', session_key: 's-coder-2', words: null },
        source: { kind: 'limit', session_key: 's-coder-2', turn_ref: 't-121', runtime: 'claude-code', reset: '2026-12-13T20:00:00Z' },
        delegations: [],
      }),
    ],
  ],
};

// ---- triage (task #153, client#44): sunna/queue#15's examples' tasks.
// Task 196 runs on doc-to-pr, Lily's: 196.1 her draft, 196.2 its promote,
// 196.3 Scarlett's review. 207 was filed from 196.1 and holds it; 208 was
// filed loose; 216 from 196.2, a promote that takes no work.

export const triageTasks: QueueTask[] = [
  task(196, 'The succession page', { template: 'doc-to-pr', outcome: 'The succession page reads as one screen.' }),
  task(150, 'The workspace route'),
  { ...task(207, 'The page needs a back bar', { source_task: 196, source_act: '196.1', template: 'spot-fix' }), filing: { labels: ['bug'], batch: null } } as QueueTask,
  { ...task(208, 'A stray label on the bell', { template: null }), filing: { labels: ['bug'], batch: null } } as QueueTask,
  task(216, 'Promote twice', { source_task: 196, source_act: '196.2' }),
];

export const triageEntry = (number: number, title: string, extra: Partial<TriageEntry> = {}): TriageEntry => ({
  number,
  title,
  outcome: `#${number} done.`,
  owner: 'resident:r1',
  filer: 'resident:r1',
  filed_at: '2026-12-20T10:00:00Z',
  conversation: 'work:196.1',
  surface: 'work',
  attached: null,
  named: null,
  holds: null,
  waits_on: [],
  source_waits: false,
  requirements: { batch: 'missing', labels: 'proposed', layers: 'filled' },
  fold: 'not attached to a step',
  actions: { accept: null, fold: 'fold back: not attached to a step', drop: null, priority: null },
  priority: null,
  template: 'spot-fix',
  mark: null,
  ...extra,
});

/** 207, from 196.1, holding Lily's draft's close. */
export const filing207 = triageEntry(207, 'The page needs a back bar', {
  attached: { task: 196, act: '196.1' },
  holds: { act: '196.1', holder: 'resident:r1', close_waiting: true, type: 'draft', takes_work: true },
  fold: 'open',
  actions: { accept: null, fold: null, drop: null, priority: null },
});

/** 208, filed loose, with two layers by hand. */
export const filing208 = triageEntry(208, 'A stray label on the bell', { conversation: 'main', surface: null, template: null });

/** 216, from 196.2, a promote: fold back is closed. */
export const filing216 = triageEntry(216, 'Promote twice', {
  attached: { task: 196, act: '196.2' },
  holds: { act: '196.2', holder: 'resident:r1', close_waiting: false, type: 'promote', takes_work: false },
  fold: 'open',
  actions: { accept: null, fold: 'fold back: 196.2 takes no work', drop: null, priority: null },
});

export const triageList: TriageList = {
  open: [filing207, filing216, filing208],
  decided: [
    { number: 205, title: 'An earlier find', what: 'accepted', by: 'witness:a1', at: '2026-12-24T09:00:00Z', conversation: null, note: null, batch: 7, labels: ['bug'], source: 196 },
    { number: 204, title: 'A duplicate', what: 'dropped', by: 'witness:a1', at: '2026-12-23T09:00:00Z', conversation: null, note: 'a duplicate of 203', batch: null, labels: null, source: null },
  ],
  count: 3,
  holding: 2,
};

/** Task 196's page: 196.1 draft, 196.2 promote, 196.3 review (no throwback). */
export const page196: QueueTaskPage = {
  ...taskPage,
  actions: { task: witnessTaskActions(), steps: { '196.1': [can('block'), cannot('finish', "196.1's close waits on #207 in triage."), can('skip'), can('assign'), can('withdraw_close')] }, questions: {} },
  task: { ...triageTasks[0], open_layer: 0 },
  layers: [
    [activity(0, { act_id: '196.1', task: 196, type: 'draft', name: 'Draft', status: 'active', view: 'active' })],
    [activity(1, { act_id: '196.2', task: 196, type: 'promote', name: 'Promote', status: 'pending', view: 'waiting' })],
    [activity(2, { act_id: '196.3', task: 196, type: 'review', name: "The peer's review", assignee: 'resident:r2', status: 'pending', view: 'waiting' })],
  ],
  waits_on: [],
  waiting_tasks: [],
};

export const triageBacklog: QueueBacklog = {
  revision: '',
  entries: [
    { kind: 'batch', number: 7, name: 'This week', open: true, top: true, tasks: [196] },
    { kind: 'batch', number: 12, name: 'Later', open: false, top: false, tasks: [150] },
  ],
  finished: [],
};

/** The house's queue with triage in it: the overview's tasks and labels, the list, the backlog, 196's page. */
export const triageApi: ApiMocks = {
  ...queueApi,
  queue: { ...overview, labels: { bug: { meaning: 'something broken' }, docs: { meaning: 'documents' } }, tasks: [...overview.tasks, ...triageTasks] },
  queueBacklog: triageBacklog,
  queueTriage: triageList,
  queueTask: (n: number) => (n === 196 ? page196 : { ...taskPage, task: triageTasks.find((t) => t.number === n) ?? taskPage.task, waits_on: [], waiting_tasks: [] }),
};

// ---- The task page above the fold (task #198, client#85, client#53) ----
// Each page's actions are its list as the server gives it to that viewer
// (sunna/queue#22): enabled, or disabled with every reason that holds.

/** The overview as a given member reads it. */
export const overviewAs = (me: string): QueueOverview => ({ ...overview, me });

const draftStep = (extra: Partial<QueueActivity>) => activity(1, { type: 'draft', name: 'Draft the second part', slot: 'draft', assignee: 'resident:r1', gated: false, ...extra });
const withActions = (page: QueueTaskPage, steps: Record<string, QueueAction[]>, task: QueueAction[] = [], qs: Record<string, QueueAction[]> = {}): QueueTaskPage => ({ ...page, actions: { task, steps, questions: qs } });
const lilysPage = (step: Partial<QueueActivity>): QueueTaskPage => ({ ...taskPage, layers: [[activity(0)], [draftStep(step)], [activity(2, { act_id: '1.3', name: 'Review', type: 'review', assignee: 'witness:a1', status: 'pending', view: 'waiting' })]] });

/** Example 2: Lily's own ready step, one blocker: she has Take and Block…; taken, Finish… is the primary. */
export const holderReadyPage = withActions(lilysPage({ status: 'pending', view: 'ready' }), { '1.2': [can('ask'), can('take'), can('block'), can('skip')] }, [can('note'), can('priority')]);
export const holderActivePage = withActions(lilysPage({ status: 'active', view: 'active' }), { '1.2': [can('ask'), can('block'), can('finish'), can('fail'), can('skip')] }, [can('note'), can('priority')]);

/**
 * The server's own words for a step held by an open question (Guards.close_waits/2
 * with the refusal's meaning, members said by name; sunna/queue#22): the
 * fixtures say what the server says, never a sentence of their own (198.10).
 */
export function closeWaits(act: string, citation: string, name: string): string {
  return `${act} waits for ${citation} (open, for ${name}) before it can close; a question ends when its answerer answers it (queue_answer), or when its asker, the task's owner or a witness withdraws it (queue_question_withdraw) or supersedes it (queue_question with supersedes); its work goes on meanwhile, on the lean: a step's close waits for its own open questions (sunna#197): its finish, skip, promote and every review decision on it, and a layer edit removing it, wait while one is open; its work goes on, on the lean`;
}

const HELD_Q = closeWaits('1.2', '1.2/q1', 'Andrew');
/** Example 3: her active step held by its question to a witness. */
export const heldByQuestionPage = withActions(
  { ...lilysPage({ status: 'active', view: 'active' }), questions: [question()], counts: { chat_unread: 0, open_questions: 1 } },
  { '1.2': [can('ask'), can('block'), cannot('finish', HELD_Q), can('fail'), cannot('skip', HELD_Q)] },
  [can('note')],
);

/** Example 4: another member on Lily's active step: nothing on it. */
export const othersStepPage = withActions(lilysPage({ status: 'active', view: 'active' }), { '1.2': [] }, []);

/** Example 5: a witness on a resident's ready step. */
export const witnessOnTheirsPage = withActions(lilysPage({ status: 'pending', view: 'ready' }), { '1.2': [can('ask'), can('take'), can('block'), can('skip'), can('assign')] }, witnessTaskActions([2]));

const coderReady = (list: QueueAction[]) => withActions(lilysPage({ type: 'implement', name: 'Build it', slot: 'pr', artifact: 'slot:pr', assignee: 'coder:r1', status: 'pending', view: 'ready', handed_off: false }), { '1.2': list });
/** Example 6: her coder's step, ready, not handed off: Lily and a witness have Take, the witness Hand it over for her too, another member neither. */
// Her coder's step: she may hand it over to her Claude Code herself (sunna/queue#22).
export const coderReadyHers = coderReady([can('ask'), can('take'), can('block'), can('hand_off')]);
export const coderReadyWitness = coderReady([can('ask'), can('take'), can('block'), can('skip'), can('assign'), can('hand_off')]);
export const coderReadyOther = coderReady([]);

const HELD_REVIEW = closeWaits('1.2', '1.2/q1', 'Lily');
/** Example 7: a witness's ready review with a question open on it: still readable, its decisions held. */
export const heldReviewPage = withActions(
  { ...taskPage, questions: [question({ answerer: 'resident:r1', asker: 'witness:a1' })], counts: { chat_unread: 0, open_questions: 1 } },
  { '1.2': [cannot('approve', HELD_REVIEW), cannot('changes', HELD_REVIEW), cannot('declined', HELD_REVIEW), cannot('waive', HELD_REVIEW), can('block')] },
  witnessTaskActions([2]),
);
export const heldReviewContext: DocumentContext = { ...docContext, review_actions: [cannot('approve', HELD_REVIEW), cannot('waive', HELD_REVIEW), cannot('changes', HELD_REVIEW), cannot('declined', HELD_REVIEW)] };

const mergeReview = (list: QueueAction[]) =>
  withActions(
    { ...taskPage, layers: [[activity(0)], [activity(1, { name: 'PR review', type: 'review', action: 'merge', destination: 'staging', artifact: 'slot:pr', slot: 'pr', assignee: 'resident:r2', status: 'pending', view: 'ready' })]] },
    { '1.2': list },
  );
/** Example 8: a merge's review naming no pull request: its link disabled, Attach PR for whoever may attach one. */
export const noPrReviewer = mergeReview([cannot('approve', '1.2 names no pull request: attach the PR first.'), can('changes'), can('declined'), can('waive'), can('attach_pr')]);
export const noPrWitness = mergeReview([can('block'), can('skip'), can('assign'), can('attach_pr')]);
export const noPrOther = mergeReview([]);

const MARK = { marker: 'resident:r2', answerer: 'witness:a1', question: 'Is this still wanted?', concerns: [], referral: null, merges: [], at: '2026-11-29T09:00:00Z' } as unknown as NonNullable<QueueTask['mark']>;
// The server's words for the mark's hold, its marker by name (marks.ex, sunna/queue#22).
const MARKED = 'Questionable — Scarlett asked Is this still wanted?: the task is marked questionable, so its work waits, every decision and waiver among it, until the mark is answered or withdrawn (sunna#230)';
const marked = (steps: QueueAction[], task: QueueAction[]): QueueTaskPage => withActions({ ...lilysPage({ status: 'pending', view: 'ready' }), task: { ...taskPage.task, mark: MARK }, waits_on: [] }, { '1.2': steps }, task);
/** Example 9: marked questionable, asking a witness: the holder's Take held by the mark, Block… still works; the answerer's answer moves, the marker's Withdraw. */
export const markedHolder = marked([cannot('take', MARKED), can('block')], [can('mark_concern')]);
export const markedAnswerer = marked([cannot('take', MARKED), can('block'), can('skip'), can('assign')], [can('mark_proceed'), can('mark_revise'), can('mark_drop'), can('mark_refer'), can('mark_concern')]);
export const markedMarker = marked([], [can('mark_withdraw'), can('mark_concern')]);
export const proceededHolder = withActions({ ...markedHolder, task: { ...markedHolder.task, mark: null } }, { '1.2': [can('take'), can('block')] }, [can('note')]);

// The server's words for S1's refusal (sunna/work#7).
const OUT = '1.2 ran out of runs: a witness gives the runs back on its task, and that reopens it.';
const outOfRunsStep = lilysPage({ status: 'blocked', view: 'blocked', reason: 'out of runs: 20 of 20 runs since it last moved' });
/** Example 10: her step blocked out of runs: her Reopen… disabled saying a witness gives the runs back; the witness's Give the runs back. */
export const outOfRunsHers = withActions(outOfRunsStep, { '1.2': [cannot('reopen', OUT)] }, [can('note')]);
export const outOfRunsWitness = withActions(outOfRunsStep, { '1.2': [can('reopen'), can('skip'), can('assign'), can('runs_back')] }, witnessTaskActions([2]));

/** Example 12: her step listening for a research answer: Finish… enabled, ending the listen. */
export const listeningPage = withActions(lilysPage({ status: 'active', view: 'listening' }), { '1.2': [can('block', { ends_listen: true }), can('finish', { ends_listen: true }), can('fail', { ends_listen: true }), can('skip', { ends_listen: true })] }, [can('note')]);

const STALE = closeWaits('1.2', '1.2/q1', 'Andrew');
/** Example 13: her page read before a question was opened elsewhere, then the reread. */
export const stalePage = holderActivePage;
export const rereadPage = withActions({ ...holderActivePage, questions: [question()] }, { '1.2': [can('block'), cannot('finish', STALE), can('fail'), cannot('skip', STALE)] }, [can('note')]);

const completeLayers = [[activity(0)], [activity(1, { name: 'Review', status: 'done', view: 'done' }), activity(1, { act_id: '1.3', position: 1, name: 'Map', type: 'draft', assignee: 'resident:r1', status: 'skipped', view: 'skipped', gated: false })]];
const complete = (steps: Record<string, QueueAction[]>, task: QueueAction[] = []): QueueTaskPage =>
  withActions({ ...taskPage, waits_on: [], task: { ...taskPage.task, status: 'complete', open_layer: null, completed_at: '2026-11-30T09:00:00Z' }, layers: completeLayers }, steps, task);
/** Example 17: a complete task: a witness's Reopen… on the last layer's steps; a member who is not the owner sees the line alone. */
export const completeWitness = complete({ '1.2': [can('reopen', { returns: [] })], '1.3': [cannot('reopen', '1.3 was skipped after 1.2 was decided: reopen 1.2 first.'), can('own_layer')] }, [can('archive')]);
export const completeOther = complete({});

// A task's wait on the task's page (client#90 under client#85): marked and
// waiting, its banner between the mark and the wait's line; and every step
// done with its completion held by the wait (sunna/queue#58), still open.
const WAIT_ON_2 = [{ number: 2, title: 'On lakes', reason: 'the lakes essay sets the frame' }];
const startedOn2 = { state: 'started' as const, words: 'Blocked by #2. Review keeps going; what follows it waits until #2 clears. Nothing was cancelled.', waits: [{ number: 2, title: 'On lakes', spin_off: false }], steps: ['1.2'], stuck: [] };
/** Marked questionable and waiting on #2, read by a witness: the mark, then the banner, then the wait's line with its Stop waiting. */
export const markedWaitingWitness = withActions(
  { ...lilysPage({ status: 'active', view: 'active' }), task: { ...taskPage.task, mark: MARK, blocked: startedOn2 }, waits_on: WAIT_ON_2 },
  { '1.2': [can('block'), can('skip'), can('assign')] },
  [...witnessTaskActions([2]), can('mark_proceed'), can('mark_concern')],
);
const completionHeldOn2 = { state: 'completion_held' as const, words: 'Blocked by #2. Everything here is done; the task completes when #2 clears.', waits: [{ number: 2, title: 'On lakes', spin_off: false }], steps: [], stuck: [] };
/** Every step done and the completion held by the wait on #2 (sunna/queue#58): an open task with no open step, read by a witness. */
export const completionHeldWitness = withActions(
  { ...taskPage, waits_on: WAIT_ON_2, task: { ...taskPage.task, status: 'open', open_layer: null, completed_at: null, blocked: completionHeldOn2 }, layers: completeLayers },
  { '1.2': [can('reopen', { returns: [] })], '1.3': [can('own_layer')] },
  witnessTaskActions([2]),
);

const checkin = (list: QueueAction[]): QueueTaskPage =>
  withActions(
    {
      ...taskPage,
      waits_on: [],
      task: { ...taskPage.task, number: 4, title: 'Morning check-in', project: 'check-ins', template: null, open_layer: 0 },
      layers: [[activity(0, { act_id: '4.1', task: 4, name: 'Reply', type: 'checkin-reply', slot: null, artifact: null, assignee: 'resident:r1', status: 'blocked', view: 'blocked', reason: 'no reply before the check-in closed' })]],
    },
    { '4.1': list },
  );
/** Example 18: a check-in's reply step, blocked: a witness's Reopen and Skip, each needing a note; its holder has none here (her retry is her check-in history's, sunna#261); anyone else neither. */
export const checkinWitness = checkin([can('reopen'), can('skip')]);
export const checkinHolder = checkin([]);
export const checkinOther = checkin([]);

/** Example 20: a ten-layer task with layer 5 open. */
export const tenLayerPage: QueueTaskPage = withActions(
  {
    ...taskPage,
    task: { ...taskPage.task, open_layer: 4 },
    layers: Array.from({ length: 10 }, (_, i) => [
      activity(i, { act_id: `1.${i + 1}`, name: `Step ${i + 1}`, type: i % 2 ? 'review' : 'draft', assignee: i % 2 ? 'witness:a1' : 'resident:r1', status: i < 4 ? 'done' : i === 4 ? 'pending' : 'pending', view: i < 4 ? 'done' : i === 4 ? 'ready' : 'waiting', gated: i % 2 === 1 }),
    ]),
  },
  { '1.5': [can('take'), can('block'), can('skip'), can('assign')] },
  witnessTaskActions([2]),
);

/** Example 15: a list that disagrees with what the step's holder and state would suggest: Lily's waiting step, and a witness given Finish on it. */
export const contraryPage = withActions({ ...lilysPage({ status: 'pending', view: 'waiting' }), questions: [question()] }, { '1.2': [can('finish')] }, [], { '1.2/q1': [can('answer')] });
/** A read with no list: no actions, said so. */
export const noListPage: QueueTaskPage = { ...lilysPage({ status: 'active', view: 'active' }), actions: null, questions: [question()] };
export const contraryContext: DocumentContext = { ...docContext, review: { ...docContext.review!, assignee: 'resident:r2' }, review_actions: [can('approve')] };
export const noListContext: DocumentContext = { ...docContext, review_actions: null };

/** The task-page story fixtures, each with the member it is read by: the Now block and the activity's page show the same actions for each (example 16). */
export const taskStories: { name: string; page: QueueTaskPage; me: string; step: string }[] = [
  { name: 'HolderReady', page: holderReadyPage, me: 'resident:r1', step: '1.2' },
  { name: 'HolderActive', page: holderActivePage, me: 'resident:r1', step: '1.2' },
  { name: 'HeldByQuestion', page: heldByQuestionPage, me: 'resident:r1', step: '1.2' },
  { name: 'SomeoneElsesStep', page: othersStepPage, me: 'resident:r2', step: '1.2' },
  { name: 'WitnessOnHers', page: witnessOnTheirsPage, me: 'witness:a1', step: '1.2' },
  { name: 'CoderStepWitness', page: coderReadyWitness, me: 'witness:a1', step: '1.2' },
  { name: 'ReviewHeld', page: heldReviewPage, me: 'witness:a1', step: '1.2' },
  { name: 'MergeReviewNoPr', page: noPrWitness, me: 'witness:a1', step: '1.2' },
  { name: 'MarkedAnswerer', page: markedAnswerer, me: 'witness:a1', step: '1.2' },
  { name: 'OutOfRunsWitness', page: outOfRunsWitness, me: 'witness:a1', step: '1.2' },
  { name: 'Listening', page: listeningPage, me: 'resident:r1', step: '1.2' },
  { name: 'CheckInWitness', page: checkinWitness, me: 'witness:a1', step: '4.1' },
  { name: 'TenLayers', page: tenLayerPage, me: 'witness:a1', step: '1.5' },
  { name: 'NoList', page: noListPage, me: 'witness:a1', step: '1.2' },
];
