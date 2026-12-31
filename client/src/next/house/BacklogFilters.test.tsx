import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { BacklogEntry, BacklogFinished, QueueCard, QueueOverview, QueueTask } from '../../api/types';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { Backlog } from './Backlog';
import { BACKLOG_NOTE, REORDER_REASON, REORDER_WORDS } from './queueText';
import { cards as storyCards, overview as storyOverview, question, queueApi } from './storyData';

// The Backlog's Label and Status filters (screen:next-house, *Label and
// Status filters*): its 22 acceptance examples, each a test named by its
// number. Views only: nothing here writes.

globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;
window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const R = 'resident:r';
const task = (number: number, labels: string[] = [], extra: Partial<QueueTask> = {}): QueueTask => ({
  number, project: 'p', slug: `t${number}`, title: `Task ${number}`, outcome: '', owner: 'witness:a', index_doc: '', template: null, template_version: null,
  resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 0, opened_by: '', opened_at: '',
  completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null, labels, ...extra,
});
const card = (taskN: number, assignee: string, view: string, layer = 0, type = 'draft') =>
  ({ act: `${taskN}.${layer + 1}${assignee}`, task: taskN, layer, name: `Step of ${taskN}`, type, assignee, status: 'pending', view, gated: false, artifact: null, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null }) as unknown as QueueCard;
const mark = { answerer: 'witness:a', at: '', concerns: [], marker: R, merges: [], question: 'Is this still wanted?' };
const loose = (...ns: number[]): BacklogEntry[] => ns.map((number, i) => ({ kind: 'task', number, open: true, top: i === 0 }));

const LABELS = { bug: {}, feature: {}, 'future-work': {} };

function show({ tasks, cards = [], entries, finished = [], me = 'witness:a', whose = 'all', project = '', labels = [], status = null, known = LABELS }: {
  tasks: QueueTask[]; cards?: QueueCard[]; entries?: BacklogEntry[]; finished?: BacklogFinished[]; me?: string; whose?: string; project?: string; labels?: string[]; status?: string | null; known?: QueueOverview['labels'];
}) {
  const arrange = vi.spyOn(api, 'queueArrange').mockResolvedValue({ ok: true } as never);
  vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: 'r1', entries: entries ?? loose(...tasks.map((t) => t.number)), finished });
  const q: QueueOverview = {
    household_id: 'h', me, paused: false, paused_at: null, parallel: null, projects: [], templates: [], starters: [], tasks, labels: known,
    members: [{ assignee: 'witness:a', kind: 'witness', name: 'Andrew' }, { assignee: R, kind: 'resident', name: 'Rhea' }] as QueueOverview['members'],
  };
  const names = { 'witness:a': 'Andrew', [R]: 'Rhea', [me]: 'you' };
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const view = (props: { whose?: string; project?: string; labels?: string[]; status?: string | null }) => (
    <QueryClientProvider client={queries}>
      <Backlog overview={q} names={names} cards={cards} whose={props.whose ?? whose} project={props.project ?? project} labels={props.labels ?? labels} status={props.status === undefined ? status : props.status} />
    </QueryClientProvider>
  );
  const r = render(view({}));
  return { arrange, rerender: (props: { whose?: string; project?: string; labels?: string[]; status?: string | null }) => r.rerender(view(props)) };
}

const titles = () => screen.queryAllByRole('link').map((a) => a.textContent);
const note = () => document.getElementById(BACKLOG_NOTE)?.textContent;

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

// #200 bug, #151 feature, #149 feature and future-work.
const three = [task(200, ['bug']), task(151, ['feature']), task(149, ['feature', 'future-work'])];

describe('Label', () => {
  it('1. Label narrows: #200 alone at its unfiltered rank, with the count', async () => {
    show({ tasks: three, labels: ['bug'] });
    expect(await screen.findByText('Task 200')).toBeTruthy();
    expect(titles()).toEqual(['Task 200']);
    expect(screen.getByText('1')).toBeTruthy();
    expect(note()).toBe('1 of 3 open tasks shown');
  });

  it('1. keeps a later rank: #151 is still 2', async () => {
    show({ tasks: three, labels: ['feature'] });
    await screen.findByText('Task 151');
    expect(screen.getByText('2')).toBeTruthy();
    expect(screen.getByText('3')).toBeTruthy();
    expect(screen.queryByText('1')).toBeNull();
  });

  it('2. Two labels AND: feature + future-work shows #149 only', async () => {
    show({ tasks: three, labels: ['feature', 'future-work'] });
    await screen.findByText('Task 149');
    expect(titles()).toEqual(['Task 149']);
  });

  it('3. A retired label still finds the task that keeps it', async () => {
    show({ tasks: three, labels: ['bug'], known: { ...LABELS, bug: { retired: true } } });
    expect(await screen.findByText('Task 200')).toBeTruthy();
  });
});

describe('Status', () => {
  it('4. Status from the record: an active open-layer step', async () => {
    const tasks = [task(151)];
    const cards = [card(151, R, 'active')];
    const { rerender } = show({ tasks, cards, status: 'active' });
    expect(await screen.findByText('Task 151')).toBeTruthy();
    rerender({ status: 'ready' });
    await waitFor(() => expect(screen.queryByText('Task 151')).toBeNull());
  });

  it('5. A parallel open layer shows under each of its views', async () => {
    const tasks = [task(7)];
    const cards = [card(7, R, 'ready'), card(7, 'witness:a', 'blocked')];
    const { rerender } = show({ tasks, cards, status: 'ready' });
    expect(await screen.findByText('Task 7')).toBeTruthy();
    rerender({ status: 'blocked' });
    expect(screen.getByText('Task 7')).toBeTruthy();
    rerender({ status: 'active' });
    await waitFor(() => expect(screen.queryByText('Task 7')).toBeNull());
  });

  it('Waiting on input (client#61) by the server\'s entries on the task, never by its steps', async () => {
    const waiting = { kind: 'question' as const, act: '150.1', question: '150.1/q1', task: null, who: 'witness:a' };
    const tasks = [task(149), task(150, [], { input: [waiting] }), task(151, [], { input: [] })];
    const cards = [card(149, R, 'ready'), card(150, R, 'active'), card(151, R, 'active')];
    show({ tasks, cards, status: 'input' });
    expect(await screen.findByText('Task 150')).toBeTruthy();
    expect(screen.queryByText('Task 149')).toBeNull();
    expect(screen.queryByText('Task 151')).toBeNull();
    expect(screen.getByRole('status', { name: 'Task #150 is waiting on input' }).textContent).toBe('Waiting on input · you: 150.1/q1');
  });

  it('6. Questionable by the open mark, and ready by its step, banner and all', async () => {
    const tasks = [task(149, [], { mark }), task(150)];
    const cards = [card(149, R, 'ready'), card(150, R, 'ready')];
    const { rerender } = show({ tasks, cards, status: 'questionable' });
    expect(await screen.findByText('Task 149')).toBeTruthy();
    expect(titles()).toEqual(['Task 149']);
    expect(screen.getByText(/^Questionable/)).toBeTruthy();
    rerender({ status: 'ready' });
    expect(titles()).toEqual(['Task 149', 'Task 150']);
    expect(screen.getByText(/^Questionable/)).toBeTruthy();
  });

  it('8. Between steps: no Status matches, Label does', async () => {
    const tasks = [task(8, ['bug']), task(9, ['bug'], { open_layer: null })];
    const cards = [card(8, R, 'done', 0)];
    const { rerender } = show({ tasks, cards, status: 'ready' });
    expect(await screen.findByText('No open task is ready.')).toBeTruthy();
    for (const s of ['active', 'waiting', 'blocked', 'failed', 'listening']) {
      rerender({ status: s });
      expect(titles()).toEqual([]);
    }
    rerender({ status: null, labels: ['bug'] });
    expect(titles()).toEqual(['Task 8', 'Task 9']);
  });

  it('a question card in the open layer is no step', async () => {
    show({ tasks: [task(5)], cards: [card(5, R, 'ready', 0, 'question')], status: 'ready' });
    expect(await screen.findByText('No open task is ready.')).toBeTruthy();
  });

  it('a value not among the choices matches nothing', async () => {
    show({ tasks: [task(5)], cards: [card(5, R, 'ready')], status: 'urgent' });
    expect(await screen.findByText('No open task is urgent.')).toBeTruthy();
  });
});

describe('Whose with Status', () => {
  // #10: the witness's ready review now, R's failed step later; #20: R's coder's ready implement; #30: R's active draft.
  const tasks = [task(10), task(20), task(30)];
  const cards = [card(10, 'witness:a', 'ready', 0), card(10, R, 'failed', 1), card(20, 'coder:r', 'ready', 0), card(30, R, 'active', 0)];

  it('7. Whose + Status, the later-step boundary', async () => {
    const { rerender } = show({ tasks, cards, whose: R });
    await screen.findByText('Task 10');
    expect(titles()).toEqual(['Task 10', 'Task 20', 'Task 30']);
    rerender({ status: 'ready' });
    expect(titles()).toEqual(['Task 20']);
    rerender({ status: 'failed' });
    expect(titles()).toEqual([]);
    rerender({ status: null });
    expect(titles()).toEqual(['Task 10', 'Task 20', 'Task 30']);
    expect(['1', '2', '3'].every((rank) => screen.getByText(rank))).toBe(true);
  });

  it('20. Questionable under a person: a later step of hers is enough', async () => {
    show({ tasks: [task(149, [], { mark })], cards: [card(149, 'witness:a', 'ready', 0), card(149, R, 'waiting', 1)], whose: R, status: 'questionable' });
    expect(await screen.findByText('Task 149')).toBeTruthy();
  });

  it('22. Her own blocked open-layer step: shown, reading later; blocked shows it, ready does not', async () => {
    const { rerender } = show({ tasks: [task(40)], cards: [card(40, R, 'blocked', 0)], whose: R });
    expect(await screen.findByText('Task 40')).toBeTruthy();
    expect(screen.getByText("Rhea's later")).toBeTruthy();
    rerender({ status: 'blocked' });
    expect(screen.getByText('Task 40')).toBeTruthy();
    rerender({ status: 'ready' });
    expect(screen.queryByText('Task 40')).toBeNull();
    rerender({ status: null });
    expect(screen.getByText('Task 40')).toBeTruthy();
    expect(screen.getByText('1')).toBeTruthy();
  });
});

describe('counts, the empty result and What finished', () => {
  it('10. Batch counts: "2 of 10 shown", and a batch with none left out', async () => {
    const eleven = Array.from({ length: 10 }, (_, i) => 1100 + i);
    const twelve = [1200, 1201];
    const tasks = [...eleven.map((n) => task(n, n < 1102 ? ['bug'] : [])), ...twelve.map((n) => task(n))];
    show({
      tasks,
      labels: ['bug'],
      entries: [
        { kind: 'batch', number: 11, name: 'tools', open: true, top: true, tasks: eleven },
        { kind: 'batch', number: 12, name: null, open: true, top: false, tasks: twelve },
      ],
    });
    const batch = await screen.findByRole('region', { name: 'Batch 11' });
    expect(within(batch).getByText(/Batch 11/).parentElement?.textContent).toBe('1 Batch 11 · tools · 2 of 10 shown');
    expect(screen.queryByRole('region', { name: 'Batch 12' })).toBeNull();
    expect(note()).toBe('2 of 12 open tasks shown');
  });

  it('an empty batch is left out under Label, kept unfiltered', async () => {
    const entries: BacklogEntry[] = [{ kind: 'batch', number: 4, name: null, open: true, top: true, tasks: [] }, ...loose(200)];
    const { rerender } = show({ tasks: [task(200, ['bug'])], entries });
    expect(await screen.findByRole('region', { name: 'Batch 4' })).toBeTruthy();
    rerender({ labels: ['bug'] });
    expect(screen.queryByRole('region', { name: 'Batch 4' })).toBeNull();
  });

  it('11. Empty result: the sentence names the filters', async () => {
    show({ tasks: three, cards: [card(200, R, 'ready')], labels: ['bug'], status: 'failed' });
    expect(await screen.findByText('No open task is labelled bug and failed.')).toBeTruthy();
    expect(titles()).toEqual([]);
  });

  it('13. Finished under each: Label narrows it, Status hides it behind its line', async () => {
    const tasks = [task(1, ['bug'], { status: 'complete', title: 'Old bug' } as Partial<QueueTask>), task(2, [], { status: 'complete', title: 'Old essay' } as Partial<QueueTask>), task(3, ['bug'])];
    const finished: BacklogFinished[] = [
      { kind: 'task', number: 1, status: 'complete', batch: null, at: '2026-12-01T10:00:00Z' },
      { kind: 'task', number: 2, status: 'complete', batch: null, at: '2026-12-01T11:00:00Z' },
    ];
    mount('#/work/history', { queue: { ...house, tasks }, queueBacklog: { revision: 'r', entries: loose(3), finished } });
    const done = await screen.findByRole('region', { name: 'Finished' });
    expect(within(done).getByText(/Old essay/)).toBeTruthy();
    await openLabels();
    fireEvent.click(screen.getByRole('checkbox', { name: /bug/ }));
    await waitFor(() => expect(within(done).queryByText(/Old essay/)).toBeNull());
    expect(within(done).getByText(/Old bug/)).toBeTruthy();
    setStatus('blocked');
    await waitFor(() => expect(note()).toMatch(/Finished tasks have no current status/));
    expect(screen.queryByRole('region', { name: 'Finished' })).toBeNull();
    expect(note()).toBe('Finished tasks have no current status; clear Status to see them.');
  });
});

describe('9. Views only, disabled with a reason', () => {
  const entries: BacklogEntry[] = [
    { kind: 'batch', number: 1, name: 'Evaluation', open: true, top: true, tasks: [200, 151] },
    { kind: 'task', number: 149, open: false, top: false },
    { kind: 'task', number: 300, open: true, top: false },
  ];
  const tasks = [task(200, ['bug']), task(151, ['bug']), task(149, ['bug']), task(300, ['bug'])];
  const arranging = () => [
    ...screen.getAllByRole('button', { name: /^Drag task/ }),
    ...screen.getAllByRole('button', { name: /^Move task/ }),
    ...within(screen.getByRole('group', { name: 'Move Batch 1' })).getAllByRole('button'),
    screen.getByRole('button', { name: 'Closed' }),
    screen.getByRole('button', { name: 'Open' }),
    screen.getByRole('button', { name: 'New batch' }),
    screen.getByRole('button', { name: 'Sort by dependencies' }),
    screen.getByText('Manage batch'),
  ];

  it("keeps a witness's every arranging control, each aria-disabled, focusable, pointing to the visible reason, moving nothing", async () => {
    const read = vi.spyOn(api, 'queueSortPreview');
    const made = vi.spyOn(api, 'queueMakeBatch');
    const { arrange, rerender } = show({ tasks, entries, labels: ['bug'] });
    await screen.findByText('Task 200');
    const reason = document.getElementById(REORDER_REASON);
    expect(reason?.textContent).toBe(REORDER_WORDS);
    for (const control of arranging()) {
      expect(control.getAttribute('aria-disabled')).toBe('true');
      expect(control.getAttribute('aria-describedby')).toBe(REORDER_REASON);
      expect(control.hasAttribute('disabled')).toBe(false);
    }
    const handle = screen.getByRole('button', { name: 'Drag task #200' });
    handle.focus();
    expect(document.activeElement).toBe(handle);
    fireEvent.keyDown(handle, { key: 'Enter' });
    fireEvent.pointerDown(handle, { pointerId: 1 });
    fireEvent.pointerUp(screen.getByText('Task 151'), { pointerId: 1 });
    for (const control of arranging()) fireEvent.click(control);
    expect(screen.queryByText('Its batch')).toBeNull();
    expect(screen.queryByText('Make the batch')).toBeNull();
    expect(screen.queryByLabelText('Rule')).toBeNull();
    expect(screen.queryByLabelText('Deletion note')).toBeNull();
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(arrange).not.toHaveBeenCalled();
    expect(read).not.toHaveBeenCalled();
    expect(made).not.toHaveBeenCalled();
    // Clearing enables them again.
    rerender({ labels: [] });
    for (const control of arranging()) expect(control.getAttribute('aria-disabled')).toBeNull();
    expect(document.getElementById(REORDER_REASON)).toBeNull();
  });

  it('puts away a menu, a New batch form and a Manage batch opened before the filter came on', async () => {
    const { arrange, rerender } = show({ tasks, entries });
    await screen.findByText('Task 200');
    fireEvent.click(screen.getByRole('button', { name: 'Move task #200' }));
    fireEvent.click(screen.getByRole('button', { name: 'New batch' }));
    fireEvent.click(screen.getByText('Manage batch'));
    expect(screen.getByText('Its batch')).toBeTruthy();
    expect(screen.getByText('Make the batch')).toBeTruthy();
    expect(screen.getByLabelText('Deletion note')).toBeTruthy();
    rerender({ labels: ['bug'] });
    expect(screen.queryByText('Its batch')).toBeNull();
    expect(screen.queryByText('Make the batch')).toBeNull();
    expect(screen.queryByLabelText('Deletion note')).toBeNull();
    expect(arrange).not.toHaveBeenCalled();
  });

  it('Whose and Project count as filters: disabled with the reason, never hidden', async () => {
    for (const props of [{ whose: 'witness:a' }, { project: 'p' }]) {
      show({ tasks, entries, cards: tasks.map((t) => card(t.number, 'witness:a', 'ready')), ...props });
      await screen.findByText('Task 200');
      for (const control of arranging()) expect(control.getAttribute('aria-disabled')).toBe('true');
      cleanup();
    }
  });

  it('a resident sees no arranging control, filtered or not, but the sort, disabled with the same reason under a filter', async () => {
    const read = vi.spyOn(api, 'queueSortPreview');
    const { rerender } = show({ tasks, entries, me: R });
    await screen.findByText('Task 200');
    const none = () => {
      expect(screen.queryByRole('button', { name: /^Drag task/ })).toBeNull();
      expect(screen.queryByRole('button', { name: /^Move task/ })).toBeNull();
      expect(screen.queryByRole('button', { name: 'New batch' })).toBeNull();
      expect(screen.queryByText('Manage batch')).toBeNull();
      // Her pills are a status display, natively disabled.
      expect(screen.getByRole('button', { name: 'Open' }).hasAttribute('disabled')).toBe(true);
    };
    none();
    expect(screen.getByRole('button', { name: 'Sort by dependencies' }).getAttribute('aria-disabled')).toBeNull();
    rerender({ labels: ['bug'] });
    none();
    const sort = screen.getByRole('button', { name: 'Sort by dependencies' });
    expect(sort.getAttribute('aria-disabled')).toBe('true');
    expect(sort.getAttribute('aria-describedby')).toBe(REORDER_REASON);
    expect(document.getElementById(REORDER_REASON)?.textContent).toBe(REORDER_WORDS);
    fireEvent.click(sort);
    expect(read).not.toHaveBeenCalled();
  });
});

describe('21. The note announced, by reference', () => {
  it('speaks again when a different filter leaves the same words: a new node for each change', async () => {
    const tasks = [task(1), task(2)];
    const cards = [card(1, R, 'ready'), card(2, R, 'blocked')];
    const { rerender } = show({ tasks, cards });
    await screen.findByText('Task 1');
    const region = document.querySelector('[aria-live]') as HTMLElement;
    rerender({ status: 'ready' });
    await waitFor(() => expect(region.textContent).toBe('1 of 2 open tasks shown'));
    const first = region.firstChild;
    const seen: MutationRecord[] = [];
    const watch = new MutationObserver((m) => seen.push(...m));
    watch.observe(region, { childList: true, subtree: true, characterData: true });
    rerender({ status: 'blocked' });
    await waitFor(() => expect(region.firstChild).not.toBe(first));
    expect(region.textContent).toBe('1 of 2 open tasks shown');
    expect(region.childNodes).toHaveLength(1);
    expect(seen.length).toBeGreaterThan(0);
    // A re-render with no filter change touches nothing.
    const now = region.firstChild;
    seen.length = 0;
    rerender({ status: 'blocked' });
    expect(region.firstChild).toBe(now);
    watch.takeRecords();
    expect(seen).toHaveLength(0);
    watch.disconnect();
  });

  it('announces the new count once, politely, and nothing on a re-render or at first', async () => {
    const { rerender } = show({ tasks: three });
    await screen.findByText('Task 200');
    const region = document.querySelector('[aria-live]') as HTMLElement;
    expect(region.getAttribute('aria-live')).toBe('polite');
    expect(region.getAttribute('aria-atomic')).toBe('true');
    expect(region.textContent).toBe('');
    rerender({ labels: ['bug'] });
    await waitFor(() => expect(region.textContent).toBe('1 of 3 open tasks shown'));
    expect(document.querySelectorAll('[aria-live]')).toHaveLength(1);
    expect(document.querySelector('[aria-live="assertive"]')).toBeNull();
    const node = region.firstChild;
    rerender({ labels: ['bug'] });
    expect(region.firstChild).toBe(node);
    expect(document.getElementById(BACKLOG_NOTE)?.hasAttribute('aria-describedby')).toBe(false);
  });
});

// Work's own address: the filters' controls and the URL (examples 3, 12, 14 to 19, 21).

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const residents = [{ id: 'r1', name: 'Mira', slug: 'mira', state: 'awake' }] as never;
const house: QueueOverview = {
  ...storyOverview,
  labels: { bug: { retired: true }, feature: {}, 'future-work': {} },
  projects: [...storyOverview.projects, { slug: 'tools', name: 'Tools', owner: 'witness:a1', status: 'open', opened_at: '2026-11-20T10:00:00Z', closed_at: null, note: null }],
  tasks: storyOverview.tasks.map((t) => ({ ...t, labels: t.number === 1 ? ['bug'] : t.number === 2 ? ['feature'] : ['feature', 'future-work'] })),
};

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, queue: house, residents, ...mocks });
  startAt(at);
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const frame = (children: ReactNode) => (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={WORK}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
  return render(frame(<WorkHome />));
}

const filters = () => screen.getByRole('group', { name: 'Filters' });
const query = () => new URLSearchParams(window.location.hash.split('?')[1] ?? '');
const openLabels = async () => fireEvent.click(await screen.findByRole('button', { name: 'Label' }));
const pick = (label: string) => fireEvent.click(within(screen.getByRole('group', { name: 'Labels' })).getByRole('checkbox', { name: label }));
const setStatus = (v: string) => fireEvent.change(screen.getByRole('combobox', { name: 'Status' }), { target: { value: v } });

describe("Work's address is the filter", () => {
  beforeEach(() => {
    useShell.setState(useShell.getInitialState(), true);
    useNavMemory.setState(useNavMemory.getInitialState(), true);
  });

  it('3. Label lists the live labels, then the retired ones under "Retired"; choosing a retired one finds its task', async () => {
    mount('#/work');
    await screen.findAllByRole('link', { name: 'On rivers' });
    await openLabels();
    const list = screen.getByRole('group', { name: 'Labels' });
    expect(list.textContent).toBe('featurefuture-workRetiredbug');
    pick('bug');
    await waitFor(() => expect(query().getAll('label')).toEqual(['bug']));
    await waitFor(() => expect(screen.queryAllByRole('link', { name: 'The herons' })).toHaveLength(0));
    expect(screen.getAllByRole('link', { name: 'On rivers' }).length).toBeGreaterThan(0);
  });

  it('12. A stale label says so, matches nothing, and Clear removes it', async () => {
    mount('#/work?label=urgent');
    expect(await within(await screen.findByRole('group', { name: 'Filters' })).findByText('label: urgent (no such label) ×')).toBeTruthy();
    expect(await screen.findByText('No open task is labelled urgent.')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Clear filters' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
  });

  it('14. Both waiting groups are unmoved by Label and Status: the counted now group with its question and activity rows, and the later group', async () => {
    // His now: one open question and two activity rows; his later: two rows, each "after …".
    const [ready, waiting] = [storyCards[3], storyCards[1]];
    const now = [ready, { ...ready, act: '1.1', task: 1, task_title: 'On rivers', view: 'active' as const }];
    const later = [{ ...waiting, until: "task #1's layer 2 opens" }, { ...waiting, act: '2.2', task: 2, task_title: 'The herons', until: "task #2's layer 2 opens" }];
    const asked = question({ citation: '3.1/q1', task: 3, asks: '3.1', answerer: 'witness:a1', status: 'open', decision: 'One page or two?' });
    mount('#/work?who=witness%3Aa1', { queueWaiting: (who: string) => ({ who, now, later, questions: [asked], ready: [], not_scheduled: [], owned: [] }) });
    const nowGroup = () => screen.getByRole('region', { name: 'Needs my decision or action now' });
    const laterGroup = () => screen.getByRole('region', { name: 'Will come to me later' });
    const read = () => ({
      now: [within(nowGroup()).getByRole('heading').textContent, ...within(nowGroup()).getAllByRole('listitem').map((li) => li.textContent)],
      later: [within(laterGroup()).getByRole('heading').textContent, ...within(laterGroup()).getAllByRole('listitem').map((li) => li.textContent)],
    });
    await screen.findByRole('region', { name: 'Needs my decision or action now' });
    await waitFor(() => expect(within(nowGroup()).getAllByRole('listitem')).toHaveLength(3));
    const before = read();
    expect(before.now[0]).toBe('Needs my decision or action now · 3');
    expect(before.now[1]).toContain('a question to answer');
    expect(before.now.slice(2).every((row) => !row?.includes('a question to answer'))).toBe(true);
    expect(before.later).toHaveLength(3);
    expect(before.later.slice(1).every((row) => row?.includes('after task #'))).toBe(true);
    await openLabels();
    pick('feature');
    setStatus('blocked');
    await waitFor(() => expect(query().get('status')).toBe('blocked'));
    await waitFor(() => expect(query().getAll('label')).toEqual(['feature']));
    expect(read()).toEqual(before);
  });

  it('15. An in-place change replaces history; Back leaves the Backlog view', async () => {
    window.history.replaceState(null, '', '#/chat');
    window.history.pushState(null, '', '#/work?who=witness%3Aa1');
    const length = window.history.length;
    mount(window.location.hash);
    await openLabels();
    pick('feature');
    await waitFor(() => expect(window.location.hash).toBe('#/work?who=witness%3Aa1&label=feature'));
    setStatus('blocked');
    await waitFor(() => expect(window.location.hash).toBe('#/work?who=witness%3Aa1&label=feature&status=blocked'));
    expect(window.history.length).toBe(length);
    window.history.back();
    await waitFor(() => expect(window.location.hash).toBe('#/chat'));
    window.history.forward();
    await waitFor(() => expect(window.location.hash).toBe('#/work?who=witness%3Aa1&label=feature&status=blocked'));
  });

  it('16. A bookmark rebuilds the view', async () => {
    mount('#/work?project=tools&label=bug&label=feature&status=ready');
    const row = await screen.findByRole('group', { name: 'Filters' });
    expect((within(row).getByRole('combobox', { name: 'Project' }) as HTMLSelectElement).value).toBe('tools');
    expect(within(row).getByRole('button', { name: 'Remove label bug' })).toBeTruthy();
    expect(within(row).getByRole('button', { name: 'Remove label feature' })).toBeTruthy();
    expect((within(row).getByRole('combobox', { name: 'Status' }) as HTMLSelectElement).value).toBe('ready');
    expect(await screen.findByText(/open task/)).toBeTruthy();
  });

  it('17. Repeated labels survive every other change, and one chip removes one', async () => {
    mount('#/work?label=bug&label=feature');
    const row = await screen.findByRole('group', { name: 'Filters' });
    fireEvent.click(within(screen.getByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Mine' }));
    await waitFor(() => expect(query().get('who')).toBe('witness:a1'));
    expect(query().getAll('label')).toEqual(['bug', 'feature']);
    fireEvent.change(within(row).getByRole('combobox', { name: 'Project' }), { target: { value: 'tools' } });
    await waitFor(() => expect(query().get('project')).toBe('tools'));
    expect(query().getAll('label')).toEqual(['bug', 'feature']);
    setStatus('ready');
    await waitFor(() => expect(query().get('status')).toBe('ready'));
    expect(query().getAll('label')).toEqual(['bug', 'feature']);
    fireEvent.click(within(row).getByRole('button', { name: 'Remove label feature' }));
    await waitFor(() => expect(query().getAll('label')).toEqual(['bug']));
    expect([query().get('who'), query().get('project'), query().get('status')]).toEqual(['witness:a1', 'tools', 'ready']);
  });

  it('18. The Status setter removes repeats', async () => {
    mount('#/work?status=ready&status=blocked');
    const row = await screen.findByRole('group', { name: 'Filters' });
    expect((within(row).getByRole('combobox', { name: 'Status' }) as HTMLSelectElement).value).toBe('ready');
    expect(within(row).getByText('status: blocked (second status ignored)')).toBeTruthy();
    setStatus('failed');
    await waitFor(() => expect(query().getAll('status')).toEqual(['failed']));
    expect(within(row).queryByText(/second status ignored/)).toBeNull();
    setStatus('');
    await waitFor(() => expect(query().getAll('status')).toEqual([]));
  });

  it('a label named like an inherited property is still no such label', async () => {
    mount('#/work?label=constructor');
    expect(await within(await screen.findByRole('group', { name: 'Filters' })).findByText('label: constructor (no such label) ×')).toBeTruthy();
  });

  it('a status not among the choices says so', async () => {
    mount('#/work?status=urgent');
    expect(await within(await screen.findByRole('group', { name: 'Filters' })).findByText('status: urgent (not a status)')).toBeTruthy();
  });

  it('19. Clear removes all four in one replaced entry, keeping any other key', async () => {
    const length = window.history.length;
    mount('#/work?who=resident%3Ar1&project=tools&label=bug&label=feature&status=blocked');
    fireEvent.click(await screen.findByRole('button', { name: 'Clear filters' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
    expect(window.history.length).toBe(length);
    expect(within(screen.getByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Everyone' }).getAttribute('aria-pressed')).toBe('true');
    expect(screen.queryByRole('button', { name: 'Clear filters' })).toBeNull();
  });

  it('21. Label, Status, Project, the Whose work group and the Filters group point to the note line', async () => {
    mount('#/work');
    await screen.findAllByRole('link', { name: 'On rivers' });
    expect(filters().getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(screen.getByRole('group', { name: 'Whose work' }).getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(screen.getByRole('combobox', { name: 'Project' }).getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(screen.getByRole('button', { name: 'Label' }).getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(screen.getByRole('combobox', { name: 'Status' }).getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(document.getElementById(BACKLOG_NOTE)).toBeTruthy();
  });
});
