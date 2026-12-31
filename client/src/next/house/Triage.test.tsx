import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type TriageAccept, type TriageEntry, type TriageList } from '../../api/client';
import type { QueueTaskPage } from '../../api/types';
import { fail, installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { HouseWork } from './Work';
import { backlog, cards, filing207, filing208, overview, page196, triageApi, triageEntry, triageList } from './storyData';

// Triage (client#44, sunna/queue#13): its view at #/work/triage, the
// Backlog's tab and Work's header count, and the card behaviour of
// sunna/queue#15's examples, each test named by its example's number.
window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const residents = [{ id: 'r1', name: 'Lily', slug: 'lily', state: 'awake' }] as never;

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...triageApi, residents, ...mocks });
  startAt(at);
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={WORK}>
        <WorkHome />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  return queries;
}

const list = (open: TriageEntry[], extra: Partial<TriageList> = {}): TriageList => ({ ...triageList, open, count: open.length, holding: open.filter((e) => e.holds).length, ...extra });
const card = async (n: number) => screen.findByRole('region', { name: `Triage #${n}` });
const decide = (region: HTMLElement, name: string) => within(within(region).getByRole('group', { name: /^Decide/ })).getByRole<HTMLButtonElement>('button', { name });

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('Triage (client#44)', () => {
  it('lists the attached filings first, each card saying what it holds, its filer, its requirements and its decisions', async () => {
    mount('#/work/triage');
    expect(await screen.findByRole('heading', { name: 'Triage' })).toBeTruthy();
    const regions = screen.getAllByRole('region').filter((r) => r.getAttribute('aria-label')?.startsWith('Triage #'));
    expect(regions.map((r) => r.getAttribute('aria-label'))).toEqual(['Triage #207', 'Triage #216', 'Triage #208']);
    const c = await card(207);
    expect(c.textContent).toContain("holds 196.1, Lily's draft · closing: waits for triage");
    expect(c.textContent).toContain('filed by Lily on 2026-12-20 · from work work:196.1');
    expect(c.textContent).toContain('batch: missing · labels: proposed · layers (spot-fix): filled');
    expect(c.textContent).toContain('#196 does not wait on it');
    expect((await card(208)).textContent).toContain('holds nothing');
    // No fifth tab: Work keeps its four, Triage under Backlog.
    expect(within(screen.getByRole('navigation', { name: 'Work' })).getAllByRole('button')).toHaveLength(4);
  });

  it('example 32: a refused decision shows the server\'s words on its card, and the view is read again', async () => {
    const queueTriage = vi.fn(() => list([filing207]));
    mount('#/work/triage', {
      queueTriage,
      queueTriageFold: fail(409, "task #196's outcome has changed since it was read; read it again before folding"),
    });
    const c = await card(207);
    fireEvent.click(decide(c, 'Fold back'));
    fireEvent.click(await within(c).findByRole('button', { name: 'Fold back into #196' }));
    expect(await within(c).findByText("task #196's outcome has changed since it was read; read it again before folding")).toBeTruthy();
    await waitFor(() => expect(queueTriage.mock.calls.length).toBeGreaterThan(1));
  });

  it('example 33: fold back disabled, in the server\'s words: a promote takes no work; a loose filing is not attached', async () => {
    mount('#/work/triage');
    const promote = await card(216);
    expect(decide(promote, 'Fold back').disabled).toBe(true);
    expect(promote.textContent).toContain('fold back: 196.2 takes no work');
    const loose = await card(208);
    expect(decide(loose, 'Fold back').disabled).toBe(true);
    expect(loose.textContent).toContain('fold back: not attached to a step');
    // Accept and drop stay open.
    expect(decide(loose, 'Accept').disabled).toBe(false);
    expect(decide(loose, 'Drop').disabled).toBe(false);
  });

  it("example 36: the fold sends the source's outcome as the page read it, and a changed outcome is refused until it is read again", async () => {
    const fold = vi.fn((_n: number, _body: { read: string | null }) => Promise.reject(new Error("task #196's outcome has changed since it was read; read it again before folding")));
    mount('#/work/triage', { queueTriageFold: fold as never });
    const c = await card(207);
    fireEvent.click(decide(c, 'Fold back'));
    expect(await within(c).findByText(/#196's outcome as read now: The succession page reads as one screen\./)).toBeTruthy();
    fireEvent.click(within(c).getByRole('button', { name: 'Fold back into #196' }));
    await waitFor(() => expect(fold).toHaveBeenCalledWith(207, { owing: null, read: 'The succession page reads as one screen.' }));
    expect(await within(c).findByText(/outcome has changed since it was read/)).toBeTruthy();
  });

  it('example 40: accepted into open batch 7, the card says its first step becomes ready at once', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }] }));
    mount('#/work/triage', { queueTriageAccept: accept });
    const c = await card(207);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    fireEvent.change(within(form).getByRole('combobox', { name: 'Batch' }), { target: { value: '7' } });
    expect(form.textContent).toContain("Batch 7 is open: #207's first step becomes ready at once, last in the batch.");
    // The filer's proposed label is prefilled.
    expect(within(form).getByRole<HTMLInputElement>('checkbox', { name: 'bug (proposed)' }).checked).toBe(true);
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #207' }));
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207], batch: 7, labels: ['bug'], source_waits: false }));
    expect(await within(c).findByText('#207 is accepted into the backlog.')).toBeTruthy();
  });

  it('example 39: another template picked at the accept is sent with it, and the card says the task is rebuilt on it', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }] }));
    mount('#/work/triage', { queueTriageAccept: accept });
    const c = await card(207);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    const layers = within(form).getByRole<HTMLSelectElement>('combobox', { name: 'Layers' });
    expect(layers.value).toBe('');
    expect(within(layers).getByRole('option', { name: 'Keep its layers' })).toBeTruthy();
    fireEvent.change(layers, { target: { value: 'essay' } });
    expect(form.textContent).toContain('The task is rebuilt on the essay template as it is accepted.');
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #207' }));
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207], batch: null, labels: ['bug'], template: 'essay', source_waits: false }));
  });

  it('example 41 (several): selected and accepted with one batch and labels, each refusal on its own task', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }, { task: 208, ok: false, error: '#208 is marked questionable: its mark ends first' }] }));
    mount('#/work/triage', { queueTriageAccept: accept });
    for (const n of [207, 208]) fireEvent.click(within(await card(n)).getByRole('checkbox', { name: 'Select' }));
    const together = await screen.findByRole('region', { name: 'Accept the selected' });
    fireEvent.change(within(together).getByRole('combobox', { name: 'Batch' }), { target: { value: '12' } });
    const accept2 = within(together).getByRole<HTMLButtonElement>('button', { name: 'Accept 2' });
    // At least one label.
    expect(accept2.disabled).toBe(true);
    fireEvent.click(within(together).getByRole('checkbox', { name: 'bug' }));
    fireEvent.click(accept2);
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207, 208], batch: 12, labels: ['bug'] }));
    expect(await within(await card(208)).findByText('#208 is marked questionable: its mark ends first')).toBeTruthy();
    expect(within(await card(207)).getByText('#207 is accepted into the backlog.')).toBeTruthy();
  });

  it('example 49: a swept task, loose and unlabelled, holds nothing and says its labels are missing', async () => {
    const swept = triageEntry(78, 'An old loose task', { filer: 'platform', conversation: null, surface: 'platform', requirements: { batch: 'missing', labels: 'missing', layers: 'filled' }, template: 'essay' });
    mount('#/work/triage', { queueTriage: list([swept]) });
    const c = await card(78);
    expect(c.textContent).toContain('holds nothing');
    expect(c.textContent).toContain('batch: missing · labels: missing');
    expect(c.textContent).not.toContain('waits on it');
  });

  it('example 58: a review with no throwback asks which earlier work step takes the work; with none, folding is closed', async () => {
    const fromReview = triageEntry(210, 'Found in review', {
      attached: { task: 196, act: '196.3' },
      holds: { act: '196.3', holder: 'resident:r2', close_waiting: true, type: 'review', takes_work: true },
      actions: { accept: null, fold: null, drop: null },
    });
    const fold = vi.fn(() => ({ ok: true as const }));
    mount('#/work/triage', { queueTriage: list([fromReview]), queueTriageFold: fold });
    const c = await card(210);
    fireEvent.click(decide(c, 'Fold back'));
    const pick = await within(c).findByRole('combobox', { name: 'Which earlier work step takes the work' });
    const go = within(c).getByRole<HTMLButtonElement>('button', { name: 'Fold back into #196' });
    expect(go.disabled).toBe(true);
    fireEvent.change(pick, { target: { value: '196.1' } });
    fireEvent.click(go);
    await waitFor(() => expect(fold).toHaveBeenCalledWith(210, { owing: '196.1', read: 'The succession page reads as one screen.' }));
    cleanup();

    // With no earlier work step: no work step can take it.
    const bare: QueueTaskPage = { ...page196, layers: [page196.layers[2]] };
    mount('#/work/triage', { queueTriage: list([fromReview]), queueTask: bare });
    const again = await card(210);
    fireEvent.click(decide(again, 'Fold back'));
    expect(await within(again).findByText('No work step can take it: 196.3 has no earlier work step.')).toBeTruthy();
    expect(within(again).getByRole<HTMLButtonElement>('button', { name: 'Fold back into #196' }).disabled).toBe(true);
  });

  it('example 62: a filing that waits says, before the fold, that its source will wait on the same task', async () => {
    const waiting = { ...filing207, waits_on: [{ number: 150, title: 'The workspace route', reason: 'needs the route' }] };
    mount('#/work/triage', { queueTriage: list([waiting]) });
    const c = await card(207);
    expect(c.textContent).toContain('waits on #150 The workspace route');
    fireEvent.click(decide(c, 'Fold back'));
    const moves = await within(c).findByRole('list', { name: 'What the fold moves' });
    expect(moves.textContent).toContain('#196 will wait on #150 The workspace route.');
  });

  it("example 69: where the source already waits on it, the fold says the step won't be able to finish until that clears", async () => {
    const waiting = { ...filing207, waits_on: [{ number: 150, title: 'The workspace route', reason: 'needs the route' }] };
    mount('#/work/triage', { queueTriage: list([waiting]), queueTask: (n: number) => (n === 196 ? { ...page196, waits_on: [{ number: 150, title: 'The workspace route', reason: 'set by hand' }] } : { ...page196, waiting_tasks: [] }) });
    const c = await card(207);
    fireEvent.click(decide(c, 'Fold back'));
    const moves = await within(c).findByRole('list', { name: 'What the fold moves' });
    expect(moves.textContent).toContain("#196 already waits on #150; 196.1 won't be able to finish until that clears.");
  });

  it('example 72: hand-made layers are shown, and it is accepted with batch 12 and bug', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 208, ok: true }] }));
    mount('#/work/triage', { queueTriageAccept: accept });
    const c = await card(208);
    expect(c.textContent).toContain('layers (by hand): filled');
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #208' });
    expect(form.textContent).toContain('Layers: written by hand, confirmed by accepting.');
    fireEvent.change(within(form).getByRole('combobox', { name: 'Batch' }), { target: { value: '12' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #208' }));
    // A loose filing has no source: no wait is sent.
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [208], batch: 12, labels: ['bug'] }));
  });

  it('example 76: the box cleared at the accept needs a note, and is sent cleared with it', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }] }));
    mount('#/work/triage', { queueTriage: list([{ ...filing207, source_waits: true }]), queueTriageAccept: accept });
    const c = await card(207);
    expect(c.textContent).toContain('#196 waits on it');
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    fireEvent.change(within(form).getByRole('combobox', { name: 'Batch' }), { target: { value: '7' } });
    fireEvent.click(within(form).getByRole('checkbox', { name: '#196 waits on it' }));
    const go = within(form).getByRole<HTMLButtonElement>('button', { name: 'Accept #207' });
    expect(go.disabled).toBe(true);
    fireEvent.change(within(form).getByRole('textbox', { name: 'Why #196 no longer waits on it (required)' }), { target: { value: 'it can follow later' } });
    fireEvent.click(go);
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207], batch: 7, labels: ['bug'], source_waits: false, note: 'it can follow later' }));
  });

  it("example 83: not hers to clear: the peer sees the box ticked and cannot change it", async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }] }));
    const peer = { ...overview, me: 'resident:r2', labels: { bug: {} }, tasks: [...overview.tasks, ...(triageApi.queue as typeof overview).tasks.filter((t) => t.number >= 150)] };
    mount('#/work/triage', { queue: peer, queueTriage: list([{ ...filing207, source_waits: true }]), queueTriageAccept: accept });
    const c = await card(207);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    const box = within(form).getByRole<HTMLInputElement>('checkbox', { name: /#196 waits on it/ });
    expect(box.checked).toBe(true);
    expect(box.disabled).toBe(true);
    expect(form.textContent).toContain("only #196's owner or a witness changes this");
    fireEvent.change(within(form).getByRole('combobox', { name: 'Batch' }), { target: { value: '7' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #207' }));
    // Hers to leave: no wait is sent.
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207], batch: 7, labels: ['bug'] }));
  });

  it('example 84: into a closed batch, the card warns first that the source stays paused', async () => {
    mount('#/work/triage', { queueTriage: list([{ ...filing207, source_waits: true }]) });
    const c = await card(207);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    fireEvent.change(within(form).getByRole('combobox', { name: 'Batch' }), { target: { value: '12' } });
    expect(form.textContent).toContain('Batch 12 is closed: #196 stays paused until #207 is done or someone removes the wait.');
  });

  it('drops with a reason, required, saying first that a waiting source goes on', async () => {
    const drop = vi.fn((_n: number, _note: string) => ({ ok: true as const }));
    mount('#/work/triage', { queueTriage: list([{ ...filing207, source_waits: true }]), queueTriageDrop: drop });
    const c = await card(207);
    fireEvent.click(decide(c, 'Drop'));
    const form = within(c).getByRole('group', { name: 'Drop #207' });
    expect(form.textContent).toContain('#196 waits on it: dropping it lets #196 go on.');
    const go = within(form).getByRole<HTMLButtonElement>('button', { name: 'Drop #207' });
    expect(go.disabled).toBe(true);
    fireEvent.change(within(form).getByRole('textbox', { name: 'Why it is dropped (required)' }), { target: { value: 'a duplicate' } });
    fireEvent.click(go);
    await waitFor(() => expect(drop).toHaveBeenCalledWith(207, 'a duplicate'));
  });

  it('lists the decided of the last seven days, each naming who decided, with show all', async () => {
    const read = vi.fn((all?: boolean) => (all ? list([], { decided: [...triageList.decided, { ...triageList.decided[1], number: 100, title: 'Long ago' }] }) : triageList));
    mount('#/work/triage', { queueTriage: read });
    const decided = await screen.findByRole('region', { name: 'Decided' });
    expect(decided.textContent).toContain('Decided · last seven days');
    expect(decided.textContent).toContain('#205 An earlier find · accepted into batch 7 by you on 2026-12-24 · bug');
    expect(decided.textContent).toContain('#204 A duplicate · dropped by you on 2026-12-23 · a duplicate of 203');
    fireEvent.click(within(decided).getByRole('button', { name: 'Show all' }));
    await waitFor(() => expect(screen.getByRole('region', { name: 'Decided' }).textContent).toContain('#100 Long ago'));
    expect(read).toHaveBeenCalledWith(true);
    expect(window.location.hash).toBe('#/work/triage?all=true');
  });

  it('is read again on the queue notice, never polled', async () => {
    let state = triageList;
    const queries = mount('#/work/triage', { queueTriage: () => state });
    await card(207);
    state = list([filing208]);
    // What a household queue notice reads again (live/notices).
    await queries.invalidateQueries({ queryKey: ['household', 'queue'] });
    await waitFor(() => expect(screen.queryByRole('region', { name: 'Triage #207' })).toBeNull());
    expect(await card(208)).toBeTruthy();
  });

  it('96 (tabs 3, 13, 33) selects Triage with one header link and no separate Backlog button', async () => {
    const read = vi.fn(() => triageList);
    mount('#/work/triage?all=true', { queueTriage: read });
    expect(await card(207)).toBeTruthy();
    expect(read.mock.calls).toEqual([[true]]);
    expect(screen.getByRole('button', { name: 'Triage · 3' }).getAttribute('aria-current')).toBe('page');
    expect(screen.getByRole('link', { name: '3 in triage · 2 hold a step' }).getAttribute('href')).toBe('#/work/triage');
    expect(screen.queryByRole('link', { name: /^Triage/ })).toBeNull();
    expect(screen.queryByRole('button', { name: '‹ Backlog' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'History' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work/history'));
    fireEvent.click(await screen.findByRole('link', { name: /in triage/ }));
    await card(207);
    expect(window.location.hash).toBe('#/work/triage');
    fireEvent.click(screen.getByRole('button', { name: 'Queue' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
    expect(screen.queryByRole('region', { name: 'Triage #207' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Triage · 3' }));
    await card(207);
    window.history.back();
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
  });

  it.each(['triage', 'history', 'templates'])("23 succession keeps rows, Finished and Templates together at %s", async (path) => {
    const triage = vi.spyOn(api, 'queueTriage');
    const routes: Record<string, unknown> = {
      '/v1/residents/r1/succession/workspace/queue': { ...overview, household_id: 'ws1' },
      '/v1/residents/r1/succession/workspace/queue/activities?who=anyone': cards,
      '/v1/residents/r1/succession/workspace/queue/backlog': backlog,
    };
    vi.stubGlobal('fetch', (path: string) => {
      const body = routes[path];
      return Promise.resolve(new Response(body === undefined ? 'null' : JSON.stringify(body), { status: body === undefined ? 404 : 200 }));
    });
    startAt('#/r/lily/succession/workspace/work');
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <HouseWork space={{ kind: 'succession', residentId: 'r1', workspaceId: null }} path={path} nav={() => undefined} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText('On rivers')).toBeTruthy();
    expect(screen.queryByRole('heading', { name: 'Triage' })).toBeNull();
    expect(screen.queryByRole('link', { name: /^Triage/ })).toBeNull();
    expect(screen.queryByRole('navigation', { name: 'Backlog' })).toBeNull();
    const finished = screen.getByRole('region', { name: 'Finished' });
    expect(screen.getByText('On rivers').compareDocumentPosition(finished) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(finished.compareDocumentPosition(screen.getByText(/^Templates ·/)) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(triage).not.toHaveBeenCalled();
  });
});

// Priority in triage (sunna/queue#46, sunna/backlog#12, client#60): the
// card says a set priority, and Accept carries one where the server
// offers it to the reader.
describe('Triage priority (client#60)', () => {
  it("a card says a set priority by its level's number and name, and nothing when it has none", async () => {
    mount('#/work/triage', { queueTriage: list([{ ...filing207, priority: 2 }, filing208]) });
    expect(within(await card(207)).getByText('Priority 2 Next')).toBeTruthy();
    expect(within(await card(208)).queryByText(/Priority/)).toBeNull();
  });

  it("Accept's priority starts from the task's own and is sent with the accept when changed", async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }] }));
    mount('#/work/triage', { queueTriage: list([{ ...filing207, priority: 4 }]), queueTriageAccept: accept });
    const c = await card(207);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #207' });
    const priority = within(form).getByRole<HTMLSelectElement>('combobox', { name: 'Priority' });
    expect(priority.value).toBe('4');
    fireEvent.change(priority, { target: { value: '2' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #207' }));
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207], batch: null, labels: ['bug'], priority: '2', source_waits: false }));
  });

  it('a refused priority is said on its card, and the task stays in triage', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 208, ok: false, error: 'Priority is 1 (Now), 2 (Next), 3 (Soon), 4 (Later) or 5 (Maybe never), or none to clear it' }] }));
    mount('#/work/triage', { queueTriage: list([filing208]), queueTriageAccept: accept });
    const c = await card(208);
    fireEvent.click(decide(c, 'Accept'));
    const form = within(c).getByRole('group', { name: 'Accept #208' });
    fireEvent.change(within(form).getByRole('combobox', { name: 'Priority' }), { target: { value: '1' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Accept #208' }));
    expect(await within(c).findByText(/^Priority is 1 \(Now\)/)).toBeTruthy();
    expect(within(c).queryByText('#208 is accepted into the backlog.')).toBeNull();
  });

  it("several together keep each one's own unless one is picked, then each takes it", async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }, { task: 208, ok: true }] }));
    mount('#/work/triage', { queueTriage: list([{ ...filing207, priority: 1 }, filing208]), queueTriageAccept: accept });
    for (const n of [207, 208]) fireEvent.click(within(await card(n)).getByRole('checkbox', { name: 'Select' }));
    const together = await screen.findByRole('region', { name: 'Accept the selected' });
    const priority = within(together).getByRole<HTMLSelectElement>('combobox', { name: 'Priority' });
    expect(priority.value).toBe('');
    expect(within(priority).getByRole('option', { name: "Keep each one's own" })).toBeTruthy();
    fireEvent.click(within(together).getByRole('checkbox', { name: 'bug' }));
    fireEvent.click(within(together).getByRole('button', { name: 'Accept 2' }));
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207, 208], batch: null, labels: ['bug'] }));
  });

  it('several together each take the priority picked', async () => {
    const accept = vi.fn((_a: TriageAccept) => ({ results: [{ task: 207, ok: true }, { task: 208, ok: true }] }));
    mount('#/work/triage', { queueTriage: list([{ ...filing207, priority: 1 }, filing208]), queueTriageAccept: accept });
    for (const n of [207, 208]) fireEvent.click(within(await card(n)).getByRole('checkbox', { name: 'Select' }));
    const together = await screen.findByRole('region', { name: 'Accept the selected' });
    fireEvent.change(within(together).getByRole('combobox', { name: 'Priority' }), { target: { value: '3' } });
    fireEvent.click(within(together).getByRole('checkbox', { name: 'bug' }));
    fireEvent.click(within(together).getByRole('button', { name: 'Accept 2' }));
    await waitFor(() => expect(accept).toHaveBeenCalledWith({ tasks: [207, 208], batch: null, labels: ['bug'], priority: '3' }));
  });

  it("offers no priority where the server's offer refuses it, for one or for several together", async () => {
    const refused = { ...filing208, actions: { ...filing208.actions, priority: 'Only a witness or a resident sets a task\'s priority' } };
    mount('#/work/triage', { queueTriage: list([filing207, refused]) });
    const c = await card(208);
    fireEvent.click(decide(c, 'Accept'));
    expect(within(within(c).getByRole('group', { name: 'Accept #208' })).queryByRole('combobox', { name: 'Priority' })).toBeNull();
    for (const n of [207, 208]) fireEvent.click(within(await card(n)).getByRole('checkbox', { name: 'Select' }));
    const together = await screen.findByRole('region', { name: 'Accept the selected' });
    expect(within(together).queryByRole('combobox', { name: 'Priority' })).toBeNull();
  });
});
