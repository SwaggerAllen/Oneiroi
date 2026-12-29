import { describe, expect, it } from 'vitest';
import type { QueueActivity, QueueCard, QueueDocument } from '../../api/types';
import { actName, blockedLine, listenWords, blockerLine, holderChoices, holdersOf, holderWords, lineNow, liveRuns, outOfRuns, pausedRuns, runLine, runNowLine, runsHolding, replacedDocument, stepStatus, documentRows, drawLayers, forkNote, fromLine, nameOf, placeOf, pinOf, postKind, rearranged, roleChoices, sentence, since, slugify, backlogFor, standingOf, templateProblems, unpinned, withMd } from './queueText';

const names = { 'resident:l': 'Lily', 'witness:a': 'Andrew' };

const card = (over: Partial<QueueCard> = {}): QueueCard => ({
  triage: null,
  surface_additions: [],
  surface_additions_by: null,
  answered_at: null,
  listen: null,
  rest: null,
  slot_wait: null,
  act: '3.2',
  task: 3,
  layer: 1,
  position: 0,
  line: null,
  name: 'Witness review',
  type: 'review',
  assignee: 'witness:a',
  status: 'pending',
  view: 'ready',
  gated: false,
  artifact: 'lily:design/queue-ia',
  destination: 'house',
  action: 'promote-to-house',
  optional: false,
  throwback: '3.1',
  scheduled_checkin: false,
  session: false,
  task_waits: [],
  order: { entry: 0, batch_place: null, open: true, layer: 1, position: 0 },
  explanation: 'backlog #1 · layer 2',
  taken_at: null,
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
  ready_at: new Date(Date.now() - 2 * 3600 * 1000).toISOString(),
  updated_at: new Date().toISOString(),
  task_title: 'Queue IA',
  project: 'Outreach',
  owner: 'resident:l',
  ...over,
});

describe('the house queue as words (lily:design/queue-ia §2.3)', () => {
  it('reads a card as a sentence', () => {
    expect(sentence(card(), names)).toBe('Review · lily:design/queue-ia · Queue IA › Outreach · ready 2h · Andrew');
  });

  it('names a stuck step plainly by its reason: a block names no task (sunna#145)', () => {
    expect(blockerLine(card({ view: 'blocked', reason: 'his word' }))).toBe('blocked: his word');
    expect(blockerLine(card({ view: 'failed', reason: 'the build broke' }))).toBe('failed: the build broke');
    expect(blockerLine(card())).toBeNull();
  });

  it("says who holds it: a resident's coder as hers, and unknown", () => {
    expect(nameOf(names, 'coder:l')).toBe("Lily's coder");
    expect(nameOf(names, 'unknown')).toBe('holder not known yet');
  });

  it('counts time and makes slugs', () => {
    expect(since(new Date(Date.now() - 3 * 86400 * 1000).toISOString())).toBe('3d');
    expect(slugify('The Queue IA: rev 5!')).toBe('the-queue-ia-rev-5');
  });
});

describe('a template checked before it is saved (§6.1)', () => {
  const draft = { name: 'Draft the design', type: 'draft', role: 'author', artifact: 'design' };
  const review = { name: 'Witness review', type: 'review', role: 'witness', artifact: 'design', destination: 'house', action: 'promote-to-house', throwback: '1.1' };
  const promote = { name: 'Share with the house', type: 'promote-to-house', role: 'author', artifact: 'design', destination: 'house' };

  it('holds when a gated activity sits right after its review', () => {
    expect(templateProblems([[draft], [review], [promote]])).toEqual([]);
  });

  it('names a gated activity with no review in front of it; a promotion needs none, only its artifact (sunna#105)', () => {
    const merge = { ...promote, name: 'Merge', type: 'merge' };
    expect(templateProblems([[draft], [merge]])[0]).toMatch(/^2\.1 \(merge\) needs a review/);
    expect(templateProblems([[draft], [promote]])).toEqual([]);
    expect(templateProblems([[draft], [review], [{ ...promote, artifact: null }]])).toContain('3.1 (promote-to-house) needs an artifact slot.');
  });

  it('names a throwback that is not earlier, and an empty layer', () => {
    expect(templateProblems([[{ ...review, throwback: '2.1' }]])).toContain("1.1's throwback 2.1 is not an earlier activity.");
    expect(templateProblems([[draft], []])).toContain('Layer 2 is empty.');
    // sunna#121: an implement fixed to a member could never open a task.
    const build = { ...draft, name: 'Build it', type: 'implement' };
    expect(templateProblems([[{ ...build, assignee: 'resident:r1' }]])).toContain("1.1 (implement) is held by a member; give it to a resident's coder, or not known yet.");
    expect(templateProblems([[{ ...build, assignee: 'coder:r1' }]])).toEqual([]);
    expect(templateProblems([[{ ...build, assignee: 'unknown' }]])).toEqual([]);
  });

  it('asks every activity for a name (sunna#90)', () => {
    expect(templateProblems([[{ ...draft, name: ' ' }]])).toContain('1.1 needs a name.');
  });
});

const act = (over: Partial<QueueActivity> = {}): QueueActivity =>
  ({ act_id: '9.1', task: 9, layer: 0, position: 0, name: 'Draft the design', slot: 'design', type: 'draft', assignee: 'resident:l', status: 'done', view: 'done', artifact: 'lily:design/x.md', destination: null, action: null, optional: false, throwback: null, gated: false, ...over }) as QueueActivity;

describe('a task drawn (the queue mocks)', () => {
  const layers = [[act()], [act({ act_id: '9.2', layer: 1, name: 'Witness review', type: 'review', view: 'ready', assignee: 'witness:a' })], [act({ act_id: '9.3', layer: 2, name: null, type: 'merge', view: 'waiting', gated: true })], [act({ act_id: '9.4', layer: 3, view: 'waiting' })]];

  it('numbers the layers, marks done, open and later, and says what the next one waits for', () => {
    const d = drawLayers(layers, 1);
    expect(d.map((l) => [l.n, l.state, l.label])).toEqual([
      [1, 'done', 'done'],
      [2, 'open', 'open now'],
      [3, 'later', 'opens when layer 2 is done'],
      [4, 'later', 'later'],
    ]);
    expect(d[1].acts[0]).toMatchObject({ id: '9.2', name: 'Witness review', glyph: '◉', view: 'ready' });
  });

  it("shows an activity by its template's name, and an old task's by its type", () => {
    expect(drawLayers(layers, 1)[2].acts[0]).toMatchObject({ name: 'merge', gated: true, glyph: '⇢' });
    expect(actName({ name: '  ', type: 'draft' })).toBe('draft');
  });

  it('draws a complete task as all done', () => {
    expect(drawLayers(layers, null).every((l) => l.state === 'done')).toBe(true);
  });

  it('rearranges the whole task for one change: in place, moved, added or removed', () => {
    const entry = { id: '9.3', type: 'merge', assignee: 'witness:a' };
    expect(rearranged(layers, { id: '9.3', to: 2, entry })).toEqual([[{ id: '9.1' }], [{ id: '9.2' }], [entry], [{ id: '9.4' }]]);
    expect(rearranged(layers, { id: '9.3', to: 3, entry })).toEqual([[{ id: '9.1' }], [{ id: '9.2' }], [{ id: '9.4' }, entry]]);
    expect(rearranged(layers, { id: '9.3', to: null, entry: null })).toEqual([[{ id: '9.1' }], [{ id: '9.2' }], [{ id: '9.4' }]]);
    const added = { name: 'Check the copy', type: 'review', assignee: 'resident:l', artifact: null, destination: null, action: null, optional: false, throwback: null };
    expect(rearranged(layers, { id: null, to: 4, entry: added })).toHaveLength(5);
  });
});

describe('the task list', () => {
  const task = (number: number, open_layer: number | null) => ({ number, project: 'privacy', slug: 's', title: `T${number}`, outcome: '', owner: 'resident:l', index_doc: '', template: 'doc-to-pr', template_version: 1, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open' as const, open_layer, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null });

  it("knows a person's place in a task: their move, later, or none; her coder's counts as hers", () => {
    const cards = [
      card({ task: 1, layer: 0, assignee: 'coder:l', view: 'ready' }),
      card({ task: 2, layer: 0, assignee: 'witness:a', view: 'ready' }),
      card({ task: 2, layer: 3, assignee: 'resident:l', view: 'waiting' }),
      card({ task: 3, layer: 0, assignee: 'resident:l', view: 'done' }),
    ];
    const l = holdersOf('resident:l');
    expect([1, 2, 3].map((n) => standingOf(task(n, 0), cards, l))).toEqual(['move', 'later', null]);
    expect(standingOf(task(2, 0), cards, holdersOf('witness:a'))).toBe('move');
    expect(holdersOf('witness:a')).toEqual(['witness:a']);
  });

  it("filters the backlog to a person and a project, keeping the whole backlog's ranks (the witness, 2026-11-29)", () => {
    const tasks = new Map([
      [1, task(1, 0)],
      [2, { ...task(2, 0), project: 'house' }],
      [3, task(3, 0)],
      [4, task(4, 0)],
    ]);
    const entries = [
      { kind: 'batch' as const, number: 1, name: null, open: true, top: true, tasks: [1, 2] },
      { kind: 'task' as const, number: 3, open: false, top: false },
      { kind: 'batch' as const, number: 2, name: 'later', open: false, top: false, tasks: [4] },
    ];
    const cards = [card({ task: 2, layer: 0, assignee: 'resident:l', view: 'ready' }), card({ task: 4, layer: 1, assignee: 'coder:l', view: 'waiting' }), card({ task: 1, layer: 0, assignee: 'witness:a', view: 'ready' })];
    const ranks = (shown: ReturnType<typeof backlogFor>) => shown.map((s) => [s.rank, s.tasks.map((t) => t.rank)]);
    expect(ranks(backlogFor(entries, tasks, cards, 'all', ''))).toEqual([['1', ['1.1', '1.2']], ['2', ['2']], ['3', ['3.1']]]);
    expect(ranks(backlogFor(entries, tasks, cards, 'resident:l', ''))).toEqual([['1', ['1.2']], ['3', ['3.1']]]);
    expect(ranks(backlogFor(entries, tasks, cards, 'resident:l', 'privacy'))).toEqual([['3', ['3.1']]]);
    expect(ranks(backlogFor(entries, tasks, cards, 'witness:a', ''))).toEqual([['1', ['1.1']]]);
  });

  it('says a blocked step by its reason', () => {
    expect(blockedLine(card({ view: 'blocked', reason: 'a word from Andrew' }))).toBe('Blocked: a word from Andrew');
  });
});

describe("a task's documents (sunna#91)", () => {
  const docs: QueueDocument[] = [
    { role: 'design', citation: 'lily:design/x.md', key: 'lily:design/x.md', attached: false },
    { role: 'pr', citation: null, key: 'slot:pr', attached: false },
    { role: 'source', citation: 'house/strut:doc/notes/a.md', key: 'house/strut:doc/notes/a.md', attached: true },
  ];

  it('lists each with its role, an empty slot as not yet', () => {
    expect(documentRows(docs).map((d) => [d.role, d.shown])).toEqual([
      ['design', 'lily:design/x.md'],
      ['pr', 'not yet'],
      ['source', 'house/strut:doc/notes/a.md'],
    ]);
  });

  it('offers the empty slots to fill, then a source', () => {
    expect(roleChoices(docs)).toEqual([
      { role: 'pr', fills: true, label: 'its pr' },
      { role: 'source', fills: false, label: 'a source' },
    ]);
    expect(roleChoices([])).toEqual([{ role: 'source', fills: false, label: 'a source' }]);
  });

  it('reads a citation: house or hers, its pin, its .md', () => {
    expect(placeOf('lily:design/x.md@4e1c9a2b')).toEqual({ house: false, slug: 'lily', path: 'design/x.md' });
    expect(placeOf('house/strut:doc/design/y.md')).toEqual({ house: true, slug: 'strut', path: 'design/y.md' });
    expect(placeOf('house/strut:thread/42')).toEqual({ house: true, slug: 'strut', path: 'threads/42' });
    expect(placeOf('slot:design')).toBeNull();
    expect(pinOf('lily:design/x.md@4e1c9a2b')).toBe('4e1c9a2b');
    expect(unpinned('lily:design/x.md@4e1c9a2b')).toBe('lily:design/x.md');
    expect(withMd('design/x')).toBe('design/x.md');
    expect(withMd('design/x.md')).toBe('design/x.md');
  });

  it('reads a citation through the grammar (client#38): servers, anchors, malformed pins, root kinds, no document', () => {
    expect(placeOf('house/strut@home.example:doc/plans/a.md@abcdef1#Goals')).toEqual({ house: true, slug: 'strut', path: 'plans/a.md', server: 'home.example' });
    expect(pinOf('house/strut@home.example:doc/plans/a.md@abcdef1#Goals')).toBe('abcdef1');
    expect(unpinned('house/strut@home.example:doc/plans/a.md@abcdef1#Goals')).toBe('house/strut@home.example:doc/plans/a.md#Goals');
    expect(placeOf('lily:keepsake/pocket-andrew')).toEqual({ house: false, slug: 'lily', path: 'pocket-andrew' });
    expect(pinOf('lily:design/x@xyz')).toBeNull();
    expect(unpinned('lily:design/x@xyz')).toBe('lily:design/x@xyz');
    expect(placeOf('lily:bookmark/3')).toBeNull();
    expect(placeOf('github:pr/179')).toBeNull();
    expect(placeOf('succession/lily-1:doc/a.md')).toBeNull();
    expect(placeOf('`lily:design/x.md`')).toBeNull();
  });
});

describe('forking a template (sunna#90)', () => {
  it('warns that the first added activity forks the template, and says so once forked', () => {
    expect(forkNote({ number: 9, template: 'doc-to-pr', forked: false })).toMatch(/^Adding an activity forks doc-to-pr for this task\. Task #9 then runs its own copy, named doc-to-pr · #9/);
    expect(forkNote({ number: 9, template: 'doc-to-pr', forked: true })).toMatch(/already runs its own copy/);
    expect(forkNote({ number: 9, template: null, forked: false })).toBeNull();
  });

  it('says where the task came from', () => {
    expect(fromLine({ template: 'doc-to-pr', forked: false })).toBe('from the doc-to-pr template');
    expect(fromLine({ template: 'doc-to-pr', forked: true })).toBe('forked from doc-to-pr');
  });
});

describe("a thread's posts", () => {
  it('sets the platform apart, yours as yours, and hers as hers', () => {
    expect(postKind({ by_kind: 'platform' })).toBe('platform');
    expect(postKind({ by_kind: 'job' })).toBe('platform');
    expect(postKind({ by_kind: 'witness', by_id: 'a' }, 'a')).toBe('mine');
    expect(postKind({ by_kind: 'witness', by_id: 'b' }, 'a')).toBe('theirs');
    expect(postKind({ by_kind: 'resident' }, 'a')).toBe('theirs');
  });
});

describe("a coder's step and a PR review's merge (sunna#117, #118)", () => {
  const now = Date.parse('2026-11-28T04:00:00Z');
  const base = { view: 'ready' as const, reason: null, ready_at: '2026-11-28T03:00:00Z', updated_at: '2026-11-28T03:30:00Z', line: null, type: 'implement' };
  it('says it waits on her handoff, then on her coder', () => {
    expect(stepStatus({ ...base, assignee: 'coder:l' }, now)).toBe('ready 1h ago · waiting on her handoff');
    const line = { state: 'running' as const, since: base.ready_at };
    expect(stepStatus({ ...base, line, assignee: 'coder:l', handed_off: true }, now)).toBe('handed over 30m ago; waiting on her coder');
  });
  it('says a step past its class cap waits for a slot, neither ready nor blocked (sunna#215)', () => {
    const slot_wait = { class: 'code' as const, count: 4, cap: 4, words: 'waiting for a code slot (4 of 4)' };
    expect(stepStatus({ ...base, assignee: 'coder:l', slot_wait }, now)).toBe('waiting for a code slot (4 of 4)');
  });
  it('says an approved PR review waits on the merge', () => {
    expect(stepStatus({ ...base, view: 'active', type: 'review', awaiting_merge: true }, now)).toBe('awaiting merge 30m ago');
  });
});

describe('who holds an activity (sunna#93, #117)', () => {
  it('offers every member, the Claude Code of each resident who has one attached, and not known yet', () => {
    const members = [{ assignee: 'witness:w', kind: 'witness', name: 'Andrew' }, { assignee: 'resident:l', kind: 'resident', name: 'Lily', builder: true }, { assignee: 'resident:s', kind: 'resident', name: 'Scarlett' }];
    expect(holderChoices(members).map((h) => h.label)).toEqual(['Andrew', 'Lily', 'Scarlett', "Lily's coder", 'not known yet']);
    // An implement only by an attached Claude Code, or nobody yet.
    expect(holderChoices(members, 'implement').map((h) => h.label)).toEqual(["Lily's coder", 'not known yet']);
    expect(holderWords({ role: 'author' }, {})).toBe('by role: the task owner, resolved when a task opens');
  });
});

describe("a task's document changed for another (2026-11-23)", () => {
  it('moves every pending activity on it, and leaves started work as it was', () => {
    const layers = [
      [{ act_id: '12.1', artifact: 'lily:design/x.md', status: 'done' }],
      [{ act_id: '12.2', artifact: 'lily:design/x.md@abc1234', status: 'pending' }],
      [{ act_id: '12.3', artifact: 'slot:pr', status: 'pending' }],
    ];
    const { arrangement, changed } = replacedDocument(layers, 'lily:design/x.md', 'house/strut:doc/design/x.md');
    expect(changed).toBe(1);
    expect(arrangement).toEqual([[{ id: '12.1' }], [{ id: '12.2', artifact: 'house/strut:doc/design/x.md' }], [{ id: '12.3' }]]);
  });
});

describe("a card's step, where it stands (2026-11-23)", () => {
  const now = Date.parse('2026-11-23T18:00:00Z');
  const base = { type: 'draft', reason: null, ready_at: '2026-11-23T16:00:00Z', updated_at: '2026-11-23T17:00:00Z', line: null };

  it('says ready since when, and why her line has not taken it', () => {
    expect(stepStatus({ ...base, view: 'ready', line: { state: 'resting', reason: 'waiting: a free-time pass is underway' } }, now)).toBe('ready 2h ago · line waiting: a free-time pass is underway');
    expect(stepStatus({ ...base, view: 'ready', line: { state: 'busy', other: '7.1' } }, now)).toBe('ready 2h ago · after 7.1');
    expect(stepStatus({ ...base, type: 'review', view: 'ready' }, now)).toBe('ready for review 2h ago');
  });

  it('says a step being worked, and a blocked or failed one with its reason', () => {
    expect(stepStatus({ ...base, view: 'active', line: { state: 'running', since: '2026-11-23T17:48:00Z' } }, now)).toBe('running since 12m ago');
    expect(stepStatus({ ...base, view: 'blocked', reason: 'waits on #12' }, now)).toBe('blocked: waits on #12');
    expect(stepStatus({ ...base, view: 'failed', reason: 'the build broke' }, now)).toBe('failed: the build broke');
  });

  it('says what a listening step listens for and its deadline (sunna#216)', () => {
    const listen = { id: 'l1', started_at: '2026-10-26T12:00:00Z', deadline_at: '2026-10-27T12:00:00Z', events: [{ kind: 'research' as const, number: 12 }, { kind: 'reply' as const, number: 40 }] };
    expect(listenWords(listen)).toBe('research #12 or a reply to letter #40 until 2026-10-27 12:00 UTC');
    expect(stepStatus({ ...base, view: 'listening', listen }, now)).toBe('listening for research #12 or a reply to letter #40 until 2026-10-27 12:00 UTC');
  });
});

describe('who holds a step and since when (sunna#148), and a waiting task (sunna#144)', () => {
  const now = Date.parse('2026-11-23T18:00:00Z');
  const base = { type: 'draft', reason: null, ready_at: '2026-11-23T16:00:00Z', updated_at: '2026-11-23T17:00:00Z', line: null };

  it('says taken from its latest take, never as liveness; resting with its reason', () => {
    expect(stepStatus({ ...base, view: 'active', taken_at: '2026-11-23T17:30:00Z' }, now)).toBe('taken 30m ago');
    expect(stepStatus({ ...base, view: 'active', taken_at: '2026-11-23T17:30:00Z', line: { state: 'resting', reason: 'paused', since: null } }, now)).toBe('taken 30m ago · resting: paused');
  });

  it('says active since it was ready when nothing took it, never running', () => {
    expect(stepStatus({ ...base, view: 'active', taken_at: null }, now)).toBe('active since 2h ago');
  });

  it("says a waiting task's ready step waits on it, as information", () => {
    expect(stepStatus({ ...base, view: 'ready', task_waits: [{ number: 4, title: 'Four' }] }, now)).toBe('waits on task #4');
  });
});

describe('runs (sunna#106)', () => {
  it('knows an activity blocked for running out of runs from any other block', () => {
    expect(outOfRuns({ view: 'blocked', reason: 'out of runs: 20 runs with nothing moving; your witness gives them back on its task' })).toBe(true);
    expect(outOfRuns({ view: 'blocked', reason: 'waits on the review' })).toBe(false);
    expect(outOfRuns({ view: 'active', reason: null })).toBe(false);
  });
});

describe('a run now (brain#119)', () => {
  it('says how long the run and its turn have gone, and what the turn is doing, never its words', () => {
    const now = Date.parse('2026-11-25T22:30:00Z');
    const [run] = liveRuns({ running_act: '12.1', running_since: '2026-11-25T22:00:00Z', running_key: 'work:12.1', running_task: 12 });
    const progress = { started_at: '2026-11-25T22:18:00Z', doing: 'thinking', tool: null, since: '2026-11-25T22:19:00Z', rounds: 3, calls: 5 };
    expect(runNowLine(run, progress, 'Lily', now)).toBe("Now: 12.1 running on Lily's line for 30m. Its turn began 12m ago: the model answering for 11m, 3 rounds, 5 tool calls.");
    expect(runNowLine(run, { ...progress, doing: 'tool', tool: 'document_write' }, 'Lily', now)).toContain('running document_write for 11m');
    expect(runNowLine(run, null, 'Lily', now)).toBe("Now: 12.1 running on Lily's line for 30m; its turn has not reported yet.");
  });
});

// Two live runs (sunna#265, #169): one running, one paused long enough to be stale.
const now = Date.parse('2026-12-06T12:00:00Z');
const twoRuns = {
  running_act: '23.4',
  running_key: 'work:a',
  running_since: '2026-12-06T10:00:00Z',
  running_task: 23,
  rested: null,
  progress: { started_at: '2026-12-06T11:50:00Z', doing: 'tool', tool: 'document_write', since: '2026-12-06T11:55:00Z', rounds: 2, calls: 4, turn_ref: 't1' },
  work_in_quiet_hours: 'on' as const,
  held: null,
  runs: [
    { run_id: 'work:a', key: 'work:a', title: 'Work · #23', space: 'house', household: 'h1', task: 23, task_title: 'Rivers', act: '23.4', since: '2026-12-06T10:00:00Z', turn: 2, state: 'running' as const, paused_at: null, stale: false },
    { run_id: 'work:b', key: 'work:b', title: 'Work · #27', space: 'house', household: 'h1', task: 27, task_title: 'Parallel', act: '27.1', since: '2026-12-06T09:00:00Z', turn: 5, state: 'paused' as const, paused_at: '2026-12-06T11:00:00Z', stale: true },
  ],
};

describe("her line's live runs (sunna#169)", () => {
  it('lists every run apart, by title and activity, a paused one marked so', () => {
    const runs = liveRuns(twoRuns);
    expect(runs.map((r) => runLine(r, now))).toEqual(['Work · #23 · 23.4, running for 2h 0m', 'Work · #27 · 27.1, paused for 1h 0m; stale: its next turn rereads before going on']);
    expect(lineNow(twoRuns, now)).toBe('2 runs: Work · #23 · 23.4, running for 2h 0m; Work · #27 · 27.1, paused for 1h 0m; stale: its next turn rereads before going on');
  });

  it('reads an older server\'s one run from running_*, and none as rested or idle', () => {
    const old = { ...twoRuns, runs: undefined };
    expect(liveRuns(old)).toHaveLength(1);
    expect(lineNow(old, now)).toBe('23.4 of task #23, running for 2h 0m');
    expect(lineNow({ ...old, running_act: null, rested: 'holding: nothing is ready' }, now)).toBe('holding: nothing is ready');
    expect(lineNow({ ...twoRuns, runs: [] }, now)).toBe('idle');
  });

  it('gives the task page the runs holding a step, the turn progress to the oldest alone', () => {
    const line = { ...twoRuns, consent: null, activity_runs: [], budget: null, cut: null, rested_at: null, runs_a_day: 6, runs_an_activity: 20, runs_today: 2 };
    const held = runsHolding(line, '23.4', true);
    expect(held).toHaveLength(1);
    expect(runNowLine(held[0].run, held[0].progress, 'Lily', now)).toBe("Now: Work · #23 · 23.4 running on Lily's line for 2h 0m. Its turn began 10m ago: running document_write for 5m, 2 rounds, 4 tool calls.");
    const paused = runsHolding(line, '27.1', true);
    expect(paused[0].progress).toBeNull();
    expect(runNowLine(paused[0].run, paused[0].progress, 'Lily', now)).toBe("Now: Work · #27 · 27.1 paused on Lily's line for 1h 0m; stale: its next turn rereads before going on.");
    // A succession workspace's queue shows its own runs, never the house's.
    expect(runsHolding(line, '23.4', false)).toEqual([]);
    // An older server: the one run, by its activity alone.
    expect(runsHolding({ ...line, runs: undefined }, '23.4', false)).toHaveLength(1);
  });

  it('reads the runs a stop paused from the bell entry, or none from an older server', () => {
    const entry = { kind: 'work_stopped' as const, ref: '27.2', since: '2026-12-06T11:00:00Z', screen: 'queue' as const, long: false, counted: true, about: { task: 27, act: '27.2' } };
    expect(pausedRuns(entry)).toEqual([]);
    const runs = [{ task: 23, act: '23.4', title: 'Work · #23' }, { task: 27, act: '27.1', title: 'Work · #27' }];
    expect(pausedRuns({ ...entry, about: { ...entry.about, runs } as typeof entry.about })).toEqual(runs);
  });
});
