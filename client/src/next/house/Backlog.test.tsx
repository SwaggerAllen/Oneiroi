import { QueryClient, QueryClientProvider, useQuery } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { BacklogEntry, QueueArranged, QueueCard, QueueOverview, QueueSortPreview, QueueTask } from '../../api/types';
import { Backlog } from './Backlog';
import { BatchControls } from './Classification';
import { queueApi } from './queueSpace';
import { REORDER_REASON, SAVING, UNSENT_WORDS } from './queueText';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// The witness, 2026-11-29: "everyone should get their view batched and
// ordered with the backlog ui" — the backlog narrowed by person, never
// Your move and later sections of their own.

const task = (number: number, title: string): QueueTask => ({ number, project: 'p', slug: `t${number}`, title, outcome: '', owner: 'resident:l', index_doc: '', template: null, template_version: null, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 0, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null });

const card = (taskN: number, assignee: string, view: string, layer = 0) => ({ act: `${taskN}.${layer + 1}`, task: taskN, layer, name: `Step of ${taskN}`, type: 'draft', assignee, status: 'pending', view, gated: false, artifact: null, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null }) as unknown as QueueCard;

const overview = (me: string): QueueOverview => ({
  household_id: 'h',
  me,
  paused: false,
  paused_at: null,
  parallel: null,
  members: [
    { assignee: 'witness:a', kind: 'witness', name: 'Andrew' },
    { assignee: 'resident:l', kind: 'resident', name: 'Lily' },
  ] as QueueOverview['members'],
  projects: [],
  templates: [],
  starters: [],
  tasks: [task(1, 'Spec'), task(2, 'Build'), task(3, 'Essay')],
});

const cards = [card(1, 'witness:a', 'ready'), card(2, 'coder:l', 'waiting', 1), card(2, 'witness:a', 'ready'), card(3, 'witness:a', 'ready')];

function show(me: string, whose: string, project = '', members = [1, 2], rule: string | null = null) {
  vi.spyOn(api, 'queueBacklog').mockResolvedValue({
    revision: '',
    entries: [
      { kind: 'batch', number: 1, name: 'Evaluation', open: true, top: true, tasks: members, rule, batch_kind: rule ? 'rule' : 'hand' },
      { kind: 'task', number: 3, open: false, top: false },
    ],
    finished: [],
  });
  const names = { 'witness:a': 'Andrew', 'resident:l': 'Lily', [me]: 'you' };
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <Backlog overview={overview(me)} names={names} cards={cards} whose={whose} project={project} />
    </QueryClientProvider>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the backlog for everyone', () => {
  it("narrows to a person's tasks, keeps the house's ranks, and says their move or later on each row", async () => {
    show('witness:a', 'resident:l');
    const batch = await screen.findByRole('region', { name: 'Batch 1' });
    expect(within(batch).queryByText('Spec')).toBeNull();
    expect(within(batch).getByText('Build')).toBeTruthy();
    expect(within(batch).getByText('1.2')).toBeTruthy();
    expect(within(batch).getByText("Lily's later")).toBeTruthy();
    expect(screen.queryByText('Essay')).toBeNull();
    // Narrowed, it writes nothing: a witness's handles and New batch stay, disabled with the reason (screen:next-house, task #154).
    expect(screen.getByRole('button', { name: 'Drag task #2' }).getAttribute('aria-disabled')).toBe('true');
    expect(screen.getByRole('button', { name: 'New batch' }).getAttribute('aria-disabled')).toBe('true');
    expect(screen.getByText(/narrowed to Lily's tasks/)).toBeTruthy();
  });

  it('shows everything to everyone, with the witness arranging, and your move on your own view', async () => {
    show('witness:a', 'all');
    expect(await screen.findByText('Essay')).toBeTruthy();
    expect(screen.getByText('Spec')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'New batch' })).toBeTruthy();
    cleanup();
    show('witness:a', 'witness:a');
    expect(await screen.findByText('Essay')).toBeTruthy();
    expect(screen.getAllByText('Your move')).toHaveLength(3);
  });
});

describe('Sort by dependencies (sunna#244)', () => {
  const preview: QueueSortPreview = {
    batch: 1, members: [1, 2], proposed: [2, 1], cycles: [],
    waits: [[1, 3], [3, 2]], reasons: [[1, 3, 2]],
    leftovers: [{ task: 1, on: 130, reason: 'complete' }],
  };
  const open = async () => fireEvent.click(await screen.findByRole('button', { name: 'Sort by dependencies' }));
  const apply = () => screen.findByRole('button', { name: 'Apply this order' });

  const batches = it.each([['hand', null], ['rule', 'project = p']] as const);

  batches('keeps an empty %s batch visible without a sort control', async (_, rule) => {
    show('witness:a', 'all', '', [], rule);
    expect(await screen.findByText('No live tasks')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Sort by dependencies' })).toBeNull();
  });

  it('reads and writes the same batch in a succession workspace, sending only the preview inputs', async () => {
    const workspace = queueApi({ kind: 'succession', residentId: 'r1', workspaceId: 'w1' });
    const fetch = vi.fn(async (_path: string, init: RequestInit) => Response.json(init.method === 'GET' ? preview : { ok: true }));
    vi.stubGlobal('fetch', fetch);
    const read = await workspace.queueSortPreview(1);
    await workspace.queueApplySort(1, read);
    const path = '/v1/residents/r1/succession/workspace/queue/backlog/sort/1';
    expect(fetch.mock.calls.map(([url, init]) => [url, init.method])).toEqual([[path, 'GET'], [path, 'PUT']]);
    expect(JSON.parse(String(fetch.mock.calls[1][1].body))).toEqual({ members: preview.members, waits: preview.waits, leftovers: preview.leftovers });
  });

  batches('15. Authority — a resident can preview a %s batch and sees why Apply is disabled', async (_, rule) => {
    vi.spyOn(api, 'queueSortPreview').mockResolvedValue(preview);
    show('resident:l', 'all', '', [1, 2], rule);
    await open();
    expect((await apply()).hasAttribute('disabled')).toBe(true);
    expect(screen.getByText('Only a witness applies a sort.')).toBeTruthy();
    expect(screen.getByText('#1 waits on #3, which waits on #2')).toBeTruthy();
  });

  batches('16. Filtered — either filter disables sorting a %s batch even when every task matches', async (_, rule) => {
    const read = vi.spyOn(api, 'queueSortPreview');
    for (const [whose, project] of [['witness:a', ''], ['all', 'p'], ['resident:l', '']]) {
      show('witness:a', whose, project, [1, 2], rule);
      const control = await screen.findByRole('button', { name: 'Sort by dependencies' });
      // Disabled is visible (sunna#244): aria-disabled, focusable, its reason the one line it points to.
      expect(control.getAttribute('aria-disabled')).toBe('true');
      expect(control.getAttribute('aria-describedby')).toBe(REORDER_REASON);
      expect(document.getElementById(REORDER_REASON)?.textContent).toBe('Clear filters to reorder: the order is stored for the whole backlog.');
      fireEvent.click(control);
      cleanup();
    }
    expect(read).not.toHaveBeenCalled();
  });

  it('reads again on opening and writes nothing on Cancel or Escape', async () => {
    const read = vi.spyOn(api, 'queueSortPreview').mockResolvedValue(preview);
    const write = vi.spyOn(api, 'queueApplySort');
    show('witness:a', 'all');
    await open();
    const proposed = await screen.findByRole('list', { name: 'Proposed order' });
    const [first, second] = within(proposed).getAllByRole('listitem');
    expect(first.textContent).toContain('#2 Build↑1');
    expect(within(first).getByText('#1 waits on #3, which waits on #2')).toBeTruthy();
    expect(second.textContent).toContain('#1 Spec↓1');
    expect(screen.getByText(/Going down your current order/)).toBeTruthy();
    expect(screen.getByText('#1 on #130 (#130 is complete)')).toBeTruthy();
    fireEvent.click(screen.getByText('Cancel'));
    await open();
    fireEvent.keyDown(await apply(), { key: 'Escape' });
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(read).toHaveBeenCalledTimes(2);
    expect(write).not.toHaveBeenCalled();
  });

  it('keeps a refused preview until Recompute, then shows the record from the refreshed backlog', async () => {
    const read = vi.spyOn(api, 'queueSortPreview').mockResolvedValue(preview);
    // Apply answers the backlog it wrote (sunna/backlog#14), its record of the sort with it.
    const sorted = {
      revision: 'new',
      entries: [{
        kind: 'batch' as const, name: 'Evaluation', number: 1, tasks: [2, 1], open: true, top: true,
        last_sort: { batch: 1, before: [1, 2], after: [2, 1], at: '2026-12-19T12:00:00Z', actor: 'witness:a' },
      }],
    };
    const write = vi.spyOn(api, 'queueApplySort')
      .mockRejectedValueOnce(new Error('A wait changed by Lily at noon.'))
      .mockResolvedValue({ ok: true, backlog: sorted });
    show('witness:a', 'all');
    await open();
    fireEvent.click(await apply());
    expect((await screen.findByRole('alert')).textContent).toBe('A wait changed by Lily at noon.');
    expect(write).toHaveBeenCalledWith(1, { members: preview.members, waits: preview.waits, leftovers: preview.leftovers });
    expect(screen.queryByText('Apply this order')).toBeNull();
    expect(read).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByText('Recompute'));
    fireEvent.click(await apply());
    expect(await screen.findByText('Order applied.')).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(2);
    fireEvent.click(await screen.findByText(/Last sorted by dependencies: by you/));
    expect(screen.getByText('Before: #1, #2')).toBeTruthy();
    expect(screen.getByText('After: #2, #1')).toBeTruthy();
    expect(screen.queryByText('Apply this order')).toBeNull();
  });

  it('already sorted offers no Apply, cycles disable it and link every wait in order', async () => {
    vi.spyOn(api, 'queueSortPreview').mockResolvedValueOnce({ ...preview, proposed: [1, 2], reasons: [], waits: [] })
      .mockResolvedValueOnce({ ...preview, proposed: null, cycles: [[1, 3, 2, 1]], reasons: [] });
    show('witness:a', 'all');
    await open();
    expect(await screen.findByText('Already in dependency order')).toBeTruthy();
    expect(screen.queryByText('Apply this order')).toBeNull();
    fireEvent.click(screen.getByText('Cancel'));
    await open();
    expect((await apply()).hasAttribute('disabled')).toBe(true);
    expect(screen.getByText(/1 cycle prevents sorting/)).toBeTruthy();
    expect(screen.queryByText('Proposed order')).toBeNull();
    expect(within(screen.getByRole('dialog')).getAllByRole('link').map((a) => a.textContent)).toEqual(['#1', '#3', '#3', '#2', '#2', '#1']);
  });
});

it('47: a stale save waits for an explicit fresh preview', async () => {
  const request = vi.spyOn(api, 'queueAction')
    .mockResolvedValueOnce({ preview: 'first', add: [], remove: [], held: [] })
    .mockRejectedValueOnce(new Error('Stale preview. Request a fresh preview.'))
    .mockResolvedValueOnce({ preview: 'second', add: [], remove: [], held: [] });
  render(
    <QueryClientProvider client={new QueryClient()}>
      <BatchControls rule="label = bug" />
    </QueryClientProvider>,
  );
  fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
  await waitFor(() => expect(screen.getByRole('button', { name: 'Make the batch' }).hasAttribute('disabled')).toBe(false));
  fireEvent.click(screen.getByRole('button', { name: 'Make the batch' }));
  await waitFor(() => expect(screen.getByRole('button', { name: 'Make the batch' }).hasAttribute('disabled')).toBe(true));
  expect(request).toHaveBeenCalledTimes(2);
  fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
  await waitFor(() => expect(screen.getByRole('button', { name: 'Make the batch' }).hasAttribute('disabled')).toBe(false));
  expect(request).toHaveBeenCalledTimes(3);
});

describe('a new rule batch', () => {
  const openRule = async () => {
    show('witness:a', 'all');
    await screen.findByRole('region', { name: 'Batch 1' });
    fireEvent.click(screen.getByRole('button', { name: 'New batch' }));
    fireEvent.click(screen.getByLabelText('Build by rule'));
  };
  const make = () => screen.getByRole('button', { name: 'Make the batch' });
  const write = (rule: string) => fireEvent.change(screen.getByLabelText('Rule'), { target: { value: rule } });

  it('always shows Make the batch, off with its reason until the current rule is previewed', async () => {
    const request = vi.spyOn(api, 'queueAction').mockResolvedValue({ preview: 'p1', add: [], remove: [], held: [] });
    await openRule();
    expect(make().hasAttribute('disabled')).toBe(true);
    expect(screen.getByText('Write a rule first')).toBeTruthy();
    write('label = bug');
    expect(make().hasAttribute('disabled')).toBe(true);
    expect(screen.getByText('Preview the rule first')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
    await waitFor(() => expect(make().hasAttribute('disabled')).toBe(false));
    expect(screen.queryByText('Preview the rule first')).toBeNull();
    // Editing the rule after the preview puts it off again.
    write('label = bug AND project = p');
    expect(make().hasAttribute('disabled')).toBe(true);
    expect(screen.getByText('Preview the rule first')).toBeTruthy();
    expect(request).toHaveBeenCalledTimes(1);
  });

  it('sends batch_make with the rule, preview, name, position and open', async () => {
    const request = vi.spyOn(api, 'queueAction').mockResolvedValue({ preview: 'p1', add: [], remove: [], held: [] });
    await openRule();
    fireEvent.change(screen.getByLabelText('Name (optional)'), { target: { value: 'Bugs' } });
    fireEvent.click(screen.getByLabelText('At the top (else at the bottom)'));
    fireEvent.click(screen.getByLabelText('Open it now'));
    write('label = bug');
    fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
    await waitFor(() => expect(make().hasAttribute('disabled')).toBe(false));
    expect(request).toHaveBeenLastCalledWith({ action: 'batch_preview', rule: 'label = bug', position: 'top' });
    fireEvent.click(make());
    await waitFor(() => expect(request).toHaveBeenCalledTimes(2));
    expect(request).toHaveBeenLastCalledWith({ action: 'batch_make', rule: 'label = bug', preview: 'p1', position: 'top', open: true, name: 'Bugs' });
  });

  it('a preview read for one position does not serve the other', async () => {
    vi.spyOn(api, 'queueAction').mockResolvedValue({ preview: 'p1', add: [], remove: [], held: [] });
    await openRule();
    write('label = bug');
    fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
    await waitFor(() => expect(make().hasAttribute('disabled')).toBe(false));
    fireEvent.click(screen.getByLabelText('At the top (else at the bottom)'));
    expect(make().hasAttribute('disabled')).toBe(true);
    expect((screen.getByLabelText('Rule') as HTMLInputElement).value).toBe('label = bug');
  });

  it('an existing rule batch still says Save rule under Manage batch', async () => {
    vi.spyOn(api, 'queueAction').mockResolvedValue({ preview: 'p1', add: [], remove: [], held: [] });
    show('witness:a', 'all', '', [1, 2], 'label = bug');
    await screen.findByRole('region', { name: 'Batch 1' });
    fireEvent.click(screen.getByText('Manage batch'));
    fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
    expect(await screen.findByRole('button', { name: 'Save rule' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Make the batch' })).toBeNull();
  });
});

// After a move, the next one was taken and dropped with nothing said while
// the first was still being read back (a rule batch moved, then moved again).
describe('a move while the backlog saves (screen:next-house)', () => {
  const entries = (order: 'batch-first' | 'task-first') => {
    const batch = { kind: 'batch' as const, number: 1, name: 'Bugs', open: true, top: order === 'batch-first', tasks: [1, 2], rule: 'label = bug', batch_kind: 'rule' };
    const loose = { kind: 'task' as const, number: 3, open: order === 'task-first', top: order === 'task-first' };
    return order === 'batch-first' ? [batch, loose] : [loose, batch];
  };
  const mount = () =>
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <Backlog overview={overview('witness:a')} names={{ 'witness:a': 'you', 'resident:l': 'Lily' }} cards={cards} />
      </QueryClientProvider>,
    );
  const move = (word: string) => within(screen.getByRole('group', { name: 'Move Batch 1' })).getByRole('button', { name: word });

  it('turns every arranging control off until the move answers, then the next move names the revision it answered', async () => {
    const read = vi.spyOn(api, 'queueBacklog')
      .mockResolvedValueOnce({ revision: 'r1', entries: entries('batch-first'), finished: [] })
      .mockResolvedValue({ revision: 'r9', entries: entries('batch-first'), finished: [] });
    // Every other queue read is slow, as production's database was: the save waits only for the backlog's.
    vi.spyOn(api, 'queueReviewEntries').mockResolvedValueOnce({ entries: [] }).mockReturnValue(new Promise(() => {}));
    let saved!: (v: QueueArranged) => void;
    const arrange = vi.spyOn(api, 'queueArrange')
      .mockImplementationOnce(() => new Promise((resolve) => { saved = resolve; }))
      .mockResolvedValue({ ok: true, backlog: { revision: 'r3', entries: entries('batch-first') } });
    mount();
    await screen.findByRole('region', { name: 'Batch 1' });
    fireEvent.click(move('Down'));
    await waitFor(() => expect(arrange).toHaveBeenCalledWith([{ task: 3, open: false }, { batch: 1, tasks: [1, 2], open: true }], 'r1'));
    expect(screen.getByRole('status').textContent).toBe('Saving backlog…');
    const controls = [...['Top', 'Up', 'Down', 'Bottom'].map(move), screen.getByRole('button', { name: 'Drag task #1' }), screen.getByRole('button', { name: 'Closed' })];
    for (const control of controls) {
      expect(control.hasAttribute('disabled')).toBe(true);
      expect(control.getAttribute('aria-describedby')).toBe(SAVING);
    }
    fireEvent.click(move('Up'));
    expect(arrange).toHaveBeenCalledTimes(1);
    saved({ ok: true, backlog: { revision: 'r2', entries: entries('task-first') } });
    await waitFor(() => expect(screen.queryByText('Saving backlog…')).toBeNull());
    // The answer is the backlog: it is never read again for the move (sunna/backlog#14).
    expect(read).toHaveBeenCalledTimes(1);
    expect(move('Top').hasAttribute('disabled')).toBe(false);
    fireEvent.click(move('Top'));
    await waitFor(() => expect(arrange).toHaveBeenCalledTimes(2));
    expect(arrange).toHaveBeenLastCalledWith([{ batch: 1, tasks: [1, 2], open: true }, { task: 3, open: true }], 'r2');
    expect(screen.queryByText(UNSENT_WORDS)).toBeNull();
  });

  it('says so when a change lands while another saves, rather than dropping it', async () => {
    vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: 'r1', entries: entries('batch-first'), finished: [] });
    let made!: (v: { number: number }) => void;
    vi.spyOn(api, 'queueMakeBatch').mockImplementation(() => new Promise((resolve) => { made = resolve; }));
    const arrange = vi.spyOn(api, 'queueArrange').mockReturnValue(new Promise(() => {}));
    mount();
    await screen.findByRole('region', { name: 'Batch 1' });
    // A hand batch asked for, and while it is being made, a move goes out and is still saving when it comes back.
    fireEvent.click(screen.getByRole('button', { name: 'New batch' }));
    fireEvent.click(screen.getByRole('button', { name: 'Make the batch' }));
    fireEvent.click(move('Down'));
    made({ number: 2 });
    expect(await screen.findByText(UNSENT_WORDS)).toBeTruthy();
    expect(arrange).toHaveBeenCalledTimes(1);
  });
});

describe('what one move reads (sunna/backlog#14)', () => {
  const entries: [Extract<BacklogEntry, { kind: 'batch' }>, BacklogEntry] = [
    { kind: 'batch' as const, number: 1, name: 'Hand', open: true, top: true, tasks: [1, 2], rule: null, batch_kind: 'hand' },
    { kind: 'task' as const, number: 3, open: false, top: false },
  ];
  // The Work page's other reads of the queue, mounted beside the backlog as the page mounts them.
  function Read({ name, read }: { name: string; read: () => Promise<unknown> }) {
    useQuery({ queryKey: name === 'overview' ? ['household', 'queue'] : ['household', 'queue', ...name.split('/')], queryFn: read });
    return null;
  }
  function Beside({ reads }: { reads: Record<string, () => Promise<unknown>> }) {
    return Object.entries(reads).map(([name, read]) => <Read key={name} name={name} read={read} />);
  }
  const reads = () => ({
    overview: vi.fn(() => Promise.resolve(overview('witness:a'))),
    'activities/anyone': vi.fn(() => Promise.resolve([])),
    'triage/week': vi.fn(() => Promise.resolve({ entries: [] })),
    plugins: vi.fn(() => Promise.resolve([])),
  });
  const mount = (beside: ReturnType<typeof reads>) =>
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <Beside reads={beside} />
        <Backlog overview={overview('witness:a')} names={{ 'witness:a': 'you', 'resident:l': 'Lily' }} cards={cards} />
      </QueryClientProvider>,
    );
  const move = (word: string) => within(screen.getByRole('group', { name: 'Move Batch 1' })).getByRole('button', { name: word });
  const settled = async (beside: ReturnType<typeof reads>) => {
    await screen.findByRole('region', { name: 'Batch 1' });
    await waitFor(() => Object.values(beside).forEach((read) => expect(read).toHaveBeenCalledTimes(1)));
  };

  it('a reorder writes once and reads only the order’s reads again: never the backlog, the overview, triage or the plugins', async () => {
    const backlogRead = vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: 'r1', entries, finished: [] });
    const reviews = vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries: [] });
    const arrange = vi.spyOn(api, 'queueArrange').mockResolvedValue({ ok: true, backlog: { revision: 'r2', entries: [entries[1], entries[0]] } });
    const beside = reads();
    mount(beside);
    await settled(beside);
    fireEvent.click(move('Down'));
    await waitFor(() => expect(arrange).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(beside['activities/anyone']).toHaveBeenCalledTimes(2));
    expect(backlogRead).toHaveBeenCalledTimes(1);
    expect(reviews).toHaveBeenCalledTimes(1);
    expect(beside.overview).toHaveBeenCalledTimes(1);
    expect(beside['triage/week']).toHaveBeenCalledTimes(1);
    expect(beside.plugins).toHaveBeenCalledTimes(1);
    // The move shows the order it answered, and the next names its revision.
    await waitFor(() => expect(move('Top').hasAttribute('disabled')).toBe(false));
    fireEvent.click(move('Top'));
    await waitFor(() => expect(arrange).toHaveBeenLastCalledWith([{ batch: 1, tasks: [1, 2], open: true }, { task: 3, open: false }], 'r2'));
  });

  it('a move that changes a task’s batch reads the overview again too, never the backlog', async () => {
    const backlogRead = vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: 'r1', entries, finished: [] });
    vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries: [] });
    // The server placed task 3 in the batch: its batch changed.
    vi.spyOn(api, 'queueArrange').mockResolvedValue({ ok: true, backlog: { revision: 'r2', entries: [{ ...entries[0], tasks: [1, 2, 3] }] } });
    const beside = reads();
    mount(beside);
    await settled(beside);
    fireEvent.click(move('Down'));
    await waitFor(() => expect(beside.overview).toHaveBeenCalledTimes(2));
    expect(backlogRead).toHaveBeenCalledTimes(1);
  });

  it('a refused move reads the whole queue again, as before', async () => {
    const backlogRead = vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: 'r1', entries, finished: [] });
    vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries: [] });
    vi.spyOn(api, 'queueArrange').mockRejectedValue(new Error('stale'));
    const beside = reads();
    mount(beside);
    await settled(beside);
    fireEvent.click(move('Down'));
    await waitFor(() => expect(backlogRead).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(beside.overview).toHaveBeenCalledTimes(2));
  });
});
