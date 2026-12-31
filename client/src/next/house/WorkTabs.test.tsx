import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fail, installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { here, startAt } from '../state/testing';
import { Shell } from '../shell/Shell';
import { Threads } from './Threads';
import { DocumentTasks } from './DocumentScreen';
import { backlog, overview, queueApi, questions, questionsRead, records, shelf, taskPage, taskPageCounted, workThreads } from './storyData';
import { replacedDocument } from './queueText';
import type { QueueArranged } from '../../api/types';

// Task #50's client (client#33 to #37): Work's four tabs as every Work
// page's skeleton, its Chat, Questions and Records, and the task page's
// three links in place of its Documents card.

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const MIRA: Subject = { id: 'r1', slug: 'mira', name: 'Mira' };
const HOUSE: Subject = { id: 'house', slug: 'house', name: 'The house', kind: 'house' };

function frame(subject: Subject, children: ReactNode, queries = new QueryClient({ defaultOptions: { queries: { retry: false } } })) {
  return (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const residents = [{ id: 'r1', name: 'Mira', slug: 'mira', state: 'awake' }] as never;

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, residents, ...mocks });
  startAt(at);
  return render(frame(WORK, <WorkHome />));
}

const workBar = () => screen.getByRole('navigation', { name: 'Work' });
const tab = (name: string) => within(workBar()).getByRole('button', { name: new RegExp(`^${name}`) });

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("Work's four tabs (client#33)", () => {
  it('waits for a batch closure to save before the witness can resume the queue', async () => {
    const batch = { kind: 'batch' as const, number: 12, name: null, open: true, top: false, tasks: [1, 2] };
    const entries = [{ kind: 'task' as const, number: 3, open: true, top: true }, batch];
    let saved = false;
    let finishSave!: () => void;
    // The arrangement answers the backlog it wrote (sunna/backlog#14): its revision is what Resume names next.
    const arrange = vi.fn(() => new Promise<QueueArranged>((resolve) => {
      finishSave = () => {
        saved = true;
        resolve({ ok: true, backlog: { revision: 'second', entries: [entries[0], { ...batch, open: false }] } });
      };
    }));
    const resume = vi.fn(() => ({ ok: true as const }));
    mount('#/work', {
      queue: { ...overview, paused: true },
      queueBacklog: () => ({ ...backlog, revision: saved ? 'second' : 'first', entries: [entries[0], { ...batch, open: !saved }] }),
      queueArrange: arrange,
      queueResume: resume,
    });

    const row = await screen.findByRole('region', { name: 'Batch 12' });
    const button = screen.getByRole<HTMLButtonElement>('button', { name: 'Resume' });
    act(() => {
      within(row).getByRole('button', { name: 'Open' }).click();
      button.click();
    });
    expect(resume).not.toHaveBeenCalled();
    await waitFor(() => expect(arrange).toHaveBeenCalledWith([
      { task: 3, open: true },
      { batch: 12, tasks: [1, 2], open: false },
    ], 'first'));
    expect(button.disabled).toBe(true);
    fireEvent.click(button);
    expect(resume).not.toHaveBeenCalled();

    await act(async () => finishSave());
    await waitFor(() => expect(button.disabled).toBe(false));
    expect(within(row).getByRole('button', { name: 'Closed' })).toBeTruthy();
    fireEvent.click(button);
    await waitFor(() => expect(resume).toHaveBeenCalledWith('running again', 'second'));
  });

  it('shows Backlog, Chat, Questions and Records, each opening its own', async () => {
    mount('#/work');
    expect(within(workBar()).getAllByRole('button').map((b) => b.textContent?.replace(/\d+ unread$/, ''))).toEqual(['Backlog', 'Chat', 'Questions', 'Records']);
    expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
    fireEvent.click(tab('Chat'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'chat' }));
    expect(await screen.findByRole('heading', { name: 'Chat' })).toBeTruthy();
    fireEvent.click(tab('Questions'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'questions' }));
    expect(await screen.findByRole('heading', { name: 'Questions' })).toBeTruthy();
    fireEvent.click(tab('Records'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'records' }));
    expect(await screen.findByRole('heading', { name: 'Records' })).toBeTruthy();
    fireEvent.click(tab('Backlog'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: '' }));
  });

  it("puts Work's header and bar on a task's page, with every action it had", async () => {
    mount('#/work/task/1');
    expect(await screen.findByRole('heading', { name: 'On rivers' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Work, choose a subject' })).toBeTruthy();
    expect(workBar()).toBeTruthy();
    expect(screen.getByRole('button', { name: 'New activity' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Drop the task' })).toBeTruthy();
  });

  it("opens a task's page from Work's list, and from the house's records, under Work's header and bar", async () => {
    mount('#/work');
    const row = (await screen.findAllByRole('link', { name: 'On rivers' }))[0];
    expect(row.getAttribute('href')).toBe('#/work/task/1');
    fireEvent.click(row);
    expect(await screen.findByRole('heading', { name: 'On rivers' })).toBeTruthy();
    expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
    cleanup();
    // From the house: its document's task line leads to Work's address, which opens under Work's skeleton.
    installApi({ ...queueApi, residents });
    startAt('#/house/records/doc/plans/week.md');
    render(frame(HOUSE, <DocumentTasks citation="house/rookery:doc/plans/week.md" />));
    fireEvent.click(await screen.findByRole('button', { name: /Part of task #1/ }));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'task/1' }));
  });

  it("puts Work's header and bar on an activity's page, opened by its address", async () => {
    mount('#/work/task/1/act/1.2');
    expect(await screen.findByRole('button', { name: 'Save changes' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Work, choose a subject' })).toBeTruthy();
    expect(workBar()).toBeTruthy();
  });

  it('shows an activity’s tool additions and submits only edited additions', async () => {
    const page = {
      ...taskPage,
      layers: taskPage.layers.map((layer) =>
        layer.map((a) => (a.act_id === '1.2' ? { ...a, surface_additions: ['book'], surface_additions_by: 'resident' } : a)),
      ),
    };
    const queueEditLayers = vi.fn(async () => ({ ok: true as const }));
    mount('#/work/task/1/act/1.2', { queueTask: page, queueEditLayers });

    expect(await screen.findByText('Expands book (added by the resident)')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Families or selections to expand'), { target: { value: 'book, substack' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(queueEditLayers).toHaveBeenCalledTimes(1));
    expect(queueEditLayers).toHaveBeenCalledWith(
      1,
      expect.arrayContaining([expect.arrayContaining([expect.objectContaining({ id: '1.2', surface_additions: ['book', 'substack'] })])]),
      expect.any(String),
    );
  });

  it("puts Work's bar on the document screen opened from Work", async () => {
    mount('#/work/doc/house/rookery:doc/plans/week.md');
    expect((await screen.findAllByRole('heading', { name: 'The week' })).length).toBeGreaterThan(0);
    expect(workBar()).toBeTruthy();
    expect(tab('Backlog').getAttribute('aria-current')).toBeNull();
  });

  it("shows a resident's document under her header and tab bar, and the house's under the house's, with no Work bar", async () => {
    installApi({ residents, me: queueApi.me as never, unread: { residents: [], house: null } });
    startAt('#/r/mira/records/doc/design/rivers.md');
    render(frame(MIRA, <Shell residentId="r1" residentName="Mira" waiting={0} onReconnect={() => undefined} renderTab={(t, p) => <p>{`${t} at ${p}`}</p>} />));
    expect(screen.getByRole('navigation', { name: 'Sections' })).toBeTruthy();
    expect(screen.getByText('records at doc/design/rivers.md')).toBeTruthy();
    expect(screen.queryByRole('navigation', { name: 'Work' })).toBeNull();
    cleanup();
    startAt('#/house/records/doc/plans/week.md');
    render(frame(HOUSE, <Shell residentId="house" residentName="The house" house waiting={0} onReconnect={() => undefined} renderTab={(t, p) => <p>{`${t} at ${p}`}</p>} />));
    expect(screen.getByRole('navigation', { name: 'Sections' }).textContent).toContain('Charter');
    expect(screen.queryByRole('navigation', { name: 'Work' })).toBeNull();
  });
});

describe("Work's tabs keep their places, as every bottom bar's do (the witness, 2026-12-11)", () => {
  it("keeps a task's page and an activity's under Backlog across tab switches, Backlog lit on them", async () => {
    mount('#/work');
    fireEvent.click((await screen.findAllByRole('link', { name: 'On rivers' }))[0]);
    expect(await screen.findByRole('heading', { name: 'On rivers' })).toBeTruthy();
    expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
    fireEvent.click(tab('Questions'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'questions' }));
    fireEvent.click(tab('Chat'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'chat' }));
    fireEvent.click(tab('Backlog'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'task/1' }));
    expect(await screen.findByRole('heading', { name: 'On rivers' })).toBeTruthy();
    expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
    // Backlog, the tab you are on, tapped again: its root.
    fireEvent.click(tab('Backlog'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: '' }));
  });

  it("returns Backlog to an activity's page, and each other tab to its filters", async () => {
    mount('#/work/task/1/act/1.2');
    expect(await screen.findByRole('button', { name: 'Save changes' })).toBeTruthy();
    expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
    fireEvent.click(tab('Questions'));
    await screen.findByRole('list', { name: 'Questions' });
    fireEvent.click(screen.getByRole('button', { name: 'Answered' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work/questions?state=answered'));
    fireEvent.click(tab('Backlog'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'task/1/act/1.2' }));
    fireEvent.click(tab('Questions'));
    await waitFor(() => expect(window.location.hash).toBe('#/work/questions?state=answered'));
    expect(screen.getByRole('button', { name: 'Answered' }).getAttribute('aria-pressed')).toBe('true');
  });

  it("keeps Backlog's own filters, in the query, across a tab switch", async () => {
    mount('#/work');
    await screen.findAllByRole('link', { name: 'On rivers' });
    fireEvent.click(within(screen.getByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Mine' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work?who=witness%3Aa1'));
    fireEvent.click(tab('Records'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'records' }));
    fireEvent.click(tab('Backlog'));
    await waitFor(() => expect(window.location.hash).toBe('#/work?who=witness%3Aa1'));
    expect(within(await screen.findByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Mine' }).getAttribute('aria-pressed')).toBe('true');
  });

  it("puts a task's page back where it was scrolled when Backlog returns to it, and opens it at its top otherwise", async () => {
    mount('#/work/task/1');
    await screen.findByRole('heading', { name: 'On rivers' });
    const page = () => screen.getByRole('region', { name: 'Work' });
    page().scrollTop = 240;
    fireEvent.scroll(page());
    fireEvent.click(tab('Records'));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'records' }));
    fireEvent.click(tab('Backlog'));
    await screen.findByRole('heading', { name: 'On rivers' });
    expect(page().scrollTop).toBe(240);
    // The list, then the task by its link: a fresh arrival, at the top.
    fireEvent.click(tab('Backlog'));
    fireEvent.click((await screen.findAllByRole('link', { name: 'On rivers' }))[0]);
    await screen.findByRole('heading', { name: 'On rivers' });
    expect(page().scrollTop).toBe(0);
  });
});

describe("the task's page (client#36)", () => {
  it('has three links, each opening its tab filtered to the task, and no Documents card or moves', async () => {
    mount('#/work/task/1');
    const links = await screen.findByRole('navigation', { name: 'The task in Work' });
    const anchors = within(links).getAllByRole('link');
    expect(anchors.map((a) => a.textContent)).toEqual(['Chat · 1 unread ›', 'Questions · 2 open ›', 'Records ›']);
    expect(anchors.map((a) => a.getAttribute('href'))).toEqual(['#/work/chat?task=1', '#/work/questions?task=1', '#/work/records?task=1']);
    expect(screen.queryByRole('region', { name: 'Documents' })).toBeNull();
    expect(screen.queryByRole('button', { name: '+ Add a document' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Change' })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Detach/ })).toBeNull();
    // Everything else as before: its layers, waits, history.
    expect(screen.getByRole('list', { name: 'Layers' })).toBeTruthy();
    expect(screen.getByText(/History · 2/)).toBeTruthy();
  });

  it("opens Records scoped to the task by its Records link, with the task's moves", async () => {
    const queueRecords = vi.fn(async () => records);
    mount('#/work/task/1', { queueRecords });
    fireEvent.click(await screen.findByRole('link', { name: 'Records ›' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work/records?task=1'));
    await waitFor(() => expect(queueRecords).toHaveBeenCalledWith({ task: 1, who: null }));
    expect(await screen.findByRole('button', { name: '+ Add a document' })).toBeTruthy();
  });
});

describe("Work's Chat (client#34)", () => {
  it("lists a task's thread and its work document thread under the task, the one unread said", async () => {
    mount('#/work/chat');
    const one = await screen.findByRole('region', { name: 'Task #1 threads' });
    expect(within(one).getByRole('button', { name: "The task's thread" })).toBeTruthy();
    expect(within(one).getByRole('button', { name: 'lily:doc/essays/rivers.md' })).toBeTruthy();
    expect(within(one).getByText('1 new')).toBeTruthy();
    expect(screen.getByRole('region', { name: 'Task #2 threads' })).toBeTruthy();
  });

  it('narrows by each filter, in the query', async () => {
    const householdWorkThreads = vi.fn(async () => workThreads);
    mount('#/work/chat', { householdWorkThreads });
    await screen.findByRole('region', { name: 'Task #1 threads' });
    fireEvent.change(screen.getByLabelText('Task'), { target: { value: '1' } });
    await waitFor(() => expect(householdWorkThreads).toHaveBeenLastCalledWith({ task: 1, project: null, who: null, unread: false }));
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'oneiroi' } });
    await waitFor(() => expect(householdWorkThreads).toHaveBeenLastCalledWith({ task: 1, project: 'oneiroi', who: null, unread: false }));
    fireEvent.click(screen.getByRole('button', { name: 'Mine' }));
    await waitFor(() => expect(householdWorkThreads).toHaveBeenLastCalledWith({ task: 1, project: 'oneiroi', who: 'witness:a1', unread: false }));
    fireEvent.click(screen.getByLabelText('Unread only'));
    await waitFor(() => expect(householdWorkThreads).toHaveBeenLastCalledWith({ task: 1, project: 'oneiroi', who: 'witness:a1', unread: true }));
    expect(window.location.hash).toBe('#/work/chat?task=1&project=oneiroi&who=witness%3Aa1&unread=1');
  });

  it("opens a task's thread: a link line as one line with a jump, never unread; no mention, but a queue question", async () => {
    const markRead = vi.fn(async () => undefined);
    mount('#/work/chat/threads/work-task-1', { markRead });
    const line = await screen.findByLabelText('Scarlett in lily:doc/essays/rivers.md');
    expect(line.textContent).toContain('The second river reads as a');
    expect(screen.getByText('1.1 Draft finished at abc1234.')).toBeTruthy();
    // Only Lily's post is new; the platform's line and the link line never are.
    expect(screen.getAllByText('new')).toHaveLength(1);
    const ask = screen.getByRole('link', { name: 'Ask with a queue question' });
    await waitFor(() => expect(ask.getAttribute('href')).toBe('#/work/task/1/act/1.2'));
    // Work's marks are Work's own.
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', '2026-11-29T10:30:00Z', 'threads/work-task-1'));
    fireEvent.click(within(line).getByRole('button', { name: 'Jump to it ›' }));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'chat/threads/work-doc-1-rivers' }));
  });

  it("says the server's note when a reply in a task's thread mentions someone", async () => {
    const householdReply = vi.fn(async () => ({ number: 4, note: "Nobody was woken by @T90: task #90 does not exist." }));
    mount('#/work/chat/threads/work-task-1', { householdReply });
    const box = await screen.findByLabelText('Your reply');
    fireEvent.change(box, { target: { value: '@Lily is the middle right?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    expect(await screen.findByText("Nobody was woken by @T90: task #90 does not exist.")).toBeTruthy();
    expect(householdReply).toHaveBeenCalledWith('threads/work-task-1', '@Lily is the middle right?');
  });
});

describe("Work's Questions (client#34, sunna#197)", () => {
  it("lists one answerer's open questions across tasks, oldest first, from the questions read; each status holds its own", async () => {
    const queueQuestions = vi.fn(async (f?: { answerer?: string | null; task?: number | null; status?: string[] }) => questionsRead(questions)(f));
    mount('#/work/questions', { queueQuestions });
    await screen.findByRole('list', { name: 'Questions' });
    fireEvent.change(screen.getByLabelText('Who answers'), { target: { value: 'resident:r1' } });
    await waitFor(() => expect(queueQuestions).toHaveBeenLastCalledWith({ answerer: 'resident:r1', task: undefined, status: ['open'] }));
    await waitFor(() => expect(within(screen.getByRole('list', { name: 'Questions' })).getAllByRole('listitem')).toHaveLength(1));
    fireEvent.change(screen.getByLabelText('Who answers'), { target: { value: '' } });
    await waitFor(() => expect(within(screen.getByRole('list', { name: 'Questions' })).getAllByRole('listitem')).toHaveLength(2));
    const rows = within(screen.getByRole('list', { name: 'Questions' })).getAllByRole('link');
    // Oldest first, across tasks; each opens the question's page by its citation.
    expect(rows.map((r) => r.textContent)).toEqual(['Is the river essay one piece or two?', 'Which heron colony does it follow?']);
    expect(rows[0].getAttribute('href')).toBe('#/work/task/1/act/1.2/q1');
    expect(screen.getAllByText(/answers · #/)[0].textContent).toMatch(/^you answers · #1 On rivers · 1\.2\/q1 · open /);
    fireEvent.click(screen.getByRole('button', { name: 'Answered' }));
    await waitFor(() => expect(queueQuestions).toHaveBeenLastCalledWith({ answerer: null, task: undefined, status: ['answered'] }));
    expect(await screen.findByRole('link', { name: 'Keep the title?' })).toBeTruthy();
  });

  it('filters by open, answered, withdrawn and superseded, and never by skipped', async () => {
    const queueQuestions = vi.fn(async (f?: { answerer?: string | null; task?: number | null; status?: string[] }) => questionsRead(questions)(f));
    mount('#/work/questions?task=1', { queueQuestions });
    const status = await screen.findByRole('group', { name: 'Status' });
    expect(within(status).getAllByRole('button').map((b) => b.textContent)).toEqual(['Open', 'Answered', 'Withdrawn', 'Superseded']);
    expect(screen.queryByRole('button', { name: /skipped/i })).toBeNull();
    fireEvent.click(within(status).getByRole('button', { name: 'Withdrawn' }));
    await waitFor(() => expect(queueQuestions).toHaveBeenLastCalledWith({ answerer: null, task: 1, status: ['withdrawn'] }));
    const withdrawn = await screen.findByRole('link', { name: 'Move the essay to the house?' });
    expect(withdrawn.getAttribute('href')).toBe('#/work/task/1/act/1.1/q2');
    expect(screen.getByText(/· 1\.1\/q2 · withdrawn /)).toBeTruthy();
    fireEvent.click(within(status).getByRole('button', { name: 'Superseded' }));
    await waitFor(() => expect(queueQuestions).toHaveBeenLastCalledWith({ answerer: null, task: 1, status: ['superseded'] }));
    expect(await screen.findByRole('link', { name: 'Two sections or three?' })).toBeTruthy();
  });
});

describe("Work's Records (client#35)", () => {
  it('17: keeps the prior approval annotated apart from the operative pin', async () => {
    const at = '2026-12-19T12:00:00Z';
    const line = { at, actor_kind: 'resident', actor_id: 'lily', act_id: '1.2', what: 'decided', outcome: 'approved', pin: '1234567', note: 'of the outcome before ' + at };
    const queueRecords = vi.fn(async () => ({ tasks: [{ ...records.tasks[0], earlier: [line] }] }));
    mount('#/work/records', { queueRecords });
    fireEvent.click(await screen.findByText('Earlier outcomes'));
    expect(screen.getByText(/1.2 · decided · approved · 1234567 · of the outcome before/)).toBeTruthy();
    expect(screen.getByRole('link', { name: 'lily:doc/essays/rivers.md @c3c3c3c' })).toBeTruthy();
  });

  it("opens a task's design on its operative pin, its two earlier pins collapsed, a tap showing each superseded", async () => {
    mount('#/work/records');
    const design = await screen.findByRole('link', { name: 'lily:doc/essays/rivers.md @c3c3c3c' });
    expect(design.getAttribute('href')).toBe('#/work/doc/lily%3Adoc/essays/rivers.md%40c3c3c3c');
    expect(screen.queryByRole('list', { name: 'Earlier pins' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: '▸ 2 earlier pins' }));
    const earlier = screen.getByRole('list', { name: 'Earlier pins' });
    expect(within(earlier).getAllByRole('listitem').map((li) => li.textContent)).toEqual([
      'lily:doc/essays/rivers.md @b2b2b2b · superseded by @c3c3c3c',
      'lily:doc/essays/rivers.md @a1a1a1a · superseded by @b2b2b2b',
    ]);
  });

  it('offers no moves across tasks, the picker cleared, even to one who may move', async () => {
    mount('#/work/records');
    await screen.findByRole('region', { name: 'Task #1 records' });
    expect(screen.queryByRole('button', { name: '+ Add a document' })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Change/ })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Detach/ })).toBeNull();
  });

  it('scoped by its picker, offers Add a document, Change and Detach to one who may move them, and combines with whose', async () => {
    const queueRecords = vi.fn(async () => records);
    mount('#/work/records', { queueRecords });
    await screen.findByRole('region', { name: 'Task #1 records' });
    fireEvent.click(screen.getByRole('button', { name: 'Mine' }));
    await waitFor(() => expect(queueRecords).toHaveBeenLastCalledWith({ task: null, who: 'witness:a1' }));
    fireEvent.change(screen.getByLabelText('Task'), { target: { value: '1' } });
    await waitFor(() => expect(queueRecords).toHaveBeenLastCalledWith({ task: 1, who: 'witness:a1' }));
    expect(await screen.findByRole('button', { name: '+ Add a document' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Change lily:doc/essays/rivers.md' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Detach lily:doc/notes/the-lake.md' })).toBeTruthy();
    // Clearing the task goes back across tasks, the moves gone.
    fireEvent.change(screen.getByLabelText('Task'), { target: { value: '' } });
    await waitFor(() => expect(queueRecords).toHaveBeenLastCalledWith({ task: null, who: 'witness:a1' }));
    await waitFor(() => expect(screen.queryByRole('button', { name: '+ Add a document' })).toBeNull());
  });

  it('offers none of the moves, scoped, to one the server says may not move them', async () => {
    mount('#/work/records?task=1', { queueRecords: { tasks: records.tasks.map((t) => ({ ...t, may_move: false })) } });
    await screen.findByRole('region', { name: 'Task #1 records' });
    await act(async () => new Promise((r) => setTimeout(r, 10)));
    expect(screen.queryByRole('button', { name: '+ Add a document' })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Change/ })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Detach/ })).toBeNull();
  });

  it('sends each move as sunna#91 and #95 name it', async () => {
    const queueDetachDocument = vi.fn(async () => ({ ok: true as const }));
    const queueAttachDocument = vi.fn(async () => ({ ok: true as const }));
    const queueEditLayers = vi.fn(async () => ({ ok: true as const }));
    const page = { ...taskPageCounted, task: { ...taskPageCounted.task, documents: [{ role: 'draft', citation: 'lily:doc/essays/rivers.md', key: 'lily:doc/essays/rivers.md', attached: false }, { role: 'source', citation: 'lily:doc/notes/the-lake.md', key: 'source:lily:doc/notes/the-lake.md', attached: true }] }, layers: [[{ ...taskPage.layers[0][0] }], [{ ...taskPage.layers[1][0], status: 'pending', artifact: 'lily:doc/essays/rivers.md' }]] };
    const rec = { tasks: [{ ...records.tasks[0], groups: records.tasks[0].groups.map((g) => ({ ...g, records: g.records.map((r) => (r.key === 'slot:draft' ? { ...r, key: 'lily:doc/essays/rivers.md' } : r)) })) }] };
    mount('#/work/records?task=1', { queueTask: page, queueRecords: rec, queueDetachDocument, queueAttachDocument, queueEditLayers });
    fireEvent.click(await screen.findByRole('button', { name: 'Detach lily:doc/notes/the-lake.md' }));
    await waitFor(() => expect(queueDetachDocument).toHaveBeenCalledWith(1, 'lily:doc/notes/the-lake.md'));
    fireEvent.click(screen.getByRole('button', { name: 'Change lily:doc/essays/rivers.md' }));
    fireEvent.change(screen.getByLabelText(/The document it should be/), { target: { value: 'lily:doc/essays/rivers-2.md' } });
    fireEvent.click(screen.getByRole('button', { name: 'Change it' }));
    await waitFor(() => expect(queueEditLayers).toHaveBeenCalledTimes(1));
    expect(queueEditLayers.mock.calls[0]).toEqual([1, replacedDocument(page.layers, 'lily:doc/essays/rivers.md', 'lily:doc/essays/rivers-2.md').arrangement, 'the draft is lily:doc/essays/rivers-2.md, not lily:doc/essays/rivers.md']);
    fireEvent.click(screen.getByRole('button', { name: '+ Add a document' }));
    fireEvent.change(screen.getByLabelText(/Its citation/), { target: { value: 'lily:doc/notes/herons.md' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add it' }));
    await waitFor(() => expect(queueAttachDocument).toHaveBeenCalledWith(1, 'lily:doc/notes/herons.md', 'source'));
  });
});

describe("the house's Chat (seshat#128)", () => {
  it('shows no task or work document thread, even one the server sent', async () => {
    installApi({
      ...queueApi,
      householdShelf: { ...shelf, threads: [...shelf.threads, { ...shelf.threads[0], path: 'threads/work-task-1', title: 'Task #1 · On rivers', thread_kind: 'task', task: 1 }] },
      householdTurns: { round_threads: [] } as never,
      householdMentions: { house: false, threads: {} },
      householdWorking: { working: [] },
    });
    render(frame(HOUSE, <Threads />));
    expect(await screen.findByText(new RegExp(shelf.threads[0].title))).toBeTruthy();
    expect(screen.queryByText(/Task #1 · On rivers/)).toBeNull();
  });
});

describe('the document screen (seshat#129)', () => {
  it('lists each of its threads with its kind', async () => {
    mount('#/work/doc/house/rookery:doc/plans/week.md');
    fireEvent.click(await screen.findByRole('button', { name: 'Open the thread' }));
    const kinds = await screen.findByRole('list', { name: 'Its threads' });
    expect(within(kinds).getAllByRole('listitem').map((li) => li.textContent)).toEqual(['House · On the week', 'Work · task #1 · The week, for task #1 ›']);
    expect(within(kinds).getByRole('link').getAttribute('href')).toBe('#/work/chat/threads/work-doc-1-week');
  });
});

describe("Changing a task's project (sunna/queue#105)", () => {
  const oldPath = 'tasks/ui/t1.md';
  const newPath = 'tasks/oneiroi/t1.md';
  const initial = { ...taskPage.task, project: 'ui', index_doc: oldPath };
  const page = { ...taskPage, task: initial, move_projects: ['oneiroi'] };
  const pending = {
    id: 'm1', old_project: 'ui', new_project: 'oneiroi', old_path: oldPath, new_path: newPath,
    since: '2026-11-30T09:00:00Z', actor: 'resident:r1', phase: 'record' as const, stopped: false, last_failure: null,
  };
  const after = {
    ...taskPage, task: { ...initial, project: 'oneiroi', index_doc: newPath },
    move_projects: ['ui'], index_citation: `house/rookery:doc/${newPath}`,
  };
  const answer = {
    old_project: 'ui', new_project: 'oneiroi', left: 12, joined: 13, opened: [1], closed: [3],
    unfinished_move: null, message: 'Left batch 12 and joined batch 13. Opened #1 and closed #3.',
  };

  it('2. A witness moves a task and sees its new project on the page, card and filters without reloading', async () => {
    let moved = false;
    const send = vi.fn(() => { moved = true; return answer; });
    mount('#/work/task/1', {
      queueTask: () => moved ? after : page,
      queue: () => ({
        ...overview, projects: [...overview.projects, { ...overview.projects[0], slug: 'ui', name: 'UI' }],
        tasks: [moved ? after.task : initial, ...overview.tasks.slice(1)],
      }),
      queueTaskProject: send,
    });
    fireEvent.click(await screen.findByRole('button', { name: 'ui · Move…' }));
    fireEvent.change(screen.getByLabelText('Move to project'), { target: { value: 'oneiroi' } });
    fireEvent.change(screen.getByLabelText('Move note (optional)'), { target: { value: 'For the house' } });
    fireEvent.click(screen.getByRole('button', { name: 'Move task' }));
    expect(await screen.findByText(answer.message)).toBeTruthy();
    expect(send).toHaveBeenCalledWith(1, 'oneiroi', 'For the house');
    expect(await screen.findByRole('button', { name: 'oneiroi · Move…' })).toBeTruthy();
    fireEvent.click(tab('Backlog'));
    expect(await screen.findByText('#1 · oneiroi')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'ui' } });
    await waitFor(() => expect(screen.queryByText('#1 · oneiroi')).toBeNull());
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'oneiroi' } });
    expect(await screen.findByText('#1 · oneiroi')).toBeTruthy();
  });

  it('3. A peer sees the project as plain text', async () => {
    mount('#/work/task/1', { queue: { ...overview, me: 'resident:r2' }, queueTask: { ...page, move_projects: null } });
    expect(await screen.findByText(/^#1 · ui/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Move…/ })).toBeNull();
  });

  it('4. The picker offers only the server’s destinations and displays its refusal', async () => {
    const message = 'Project oneiroi is closed.';
    mount('#/work/task/1', { queueTask: page, queueTaskProject: fail(422, message) });
    fireEvent.click(await screen.findByRole('button', { name: 'ui · Move…' }));
    const select = screen.getByLabelText<HTMLSelectElement>('Move to project');
    expect(Array.from(select.options).filter(o => !o.disabled).map(o => o.value)).toEqual(['oneiroi']);
    fireEvent.change(select, { target: { value: 'oneiroi' } });
    fireEvent.click(screen.getByRole('button', { name: 'Move task' }));
    expect(await screen.findByText(message)).toBeTruthy();
  });

  it.each(['index', 'record', 'finish'] as const)('31, 33. A peer loading phase %s sees the unfinished move and the index where it is', async (phase) => {
    const path = phase === 'index' ? oldPath : newPath;
    mount('#/work/task/1', {
      queue: { ...overview, me: 'resident:r2' },
      queueTask: { ...after, move_projects: null, task: { ...after.task, index_doc: path }, index_citation: `house/rookery:doc/${path}`, unfinished_move: { ...pending, phase } },
    });
    const words = await screen.findByLabelText('Unfinished index move');
    expect(words.textContent).toContain('Lily moved this task from ui to oneiroi');
    expect(words.querySelector('time')?.dateTime).toBe(pending.since);
    expect(words.textContent).toContain(`phase ${phase}`);
    expect(words.textContent).toContain(`${oldPath} → ${newPath}`);
    expect(screen.getByRole('link', { name: 'Index' }).getAttribute('href')).toBe(`#/work/doc/house/rookery%3Adoc/${path}`);
  });

  it('33. A completion notice clears the unfinished answer and the page’s status together', async () => {
    const queries = new QueryClient();
    let moved = false;
    let done = false;
    const message = 'Moved, index unfinished (record).';
    installApi({
      ...queueApi, residents,
      queueTask: () => !moved ? page : done ? after : { ...after, move_projects: [], unfinished_move: pending },
      queueTaskProject: () => { moved = true; return { ...answer, message, unfinished_move: pending }; },
    });
    startAt('#/work/task/1');
    render(frame(WORK, <WorkHome />, queries));
    fireEvent.click(await screen.findByRole('button', { name: 'ui · Move…' }));
    fireEvent.change(screen.getByLabelText('Move to project'), { target: { value: 'oneiroi' } });
    fireEvent.click(screen.getByRole('button', { name: 'Move task' }));
    expect(await screen.findByText(message)).toBeTruthy();
    expect(screen.getByLabelText('Unfinished index move')).toBeTruthy();
    done = true;
    await act(() => queries.invalidateQueries({ queryKey: ['household', 'queue'] }));
    expect(await screen.findByRole('button', { name: 'oneiroi · Move…' })).toBeTruthy();
    expect(screen.queryByLabelText('Unfinished index move')).toBeNull();
    expect(screen.queryByText(message)).toBeNull();
  });

  it('Hides the index link while its location is unknown', async () => {
    mount('#/work/task/1', {
      queueTask: { ...after, task: { ...after.task, index_doc: null }, index_citation: null, unfinished_move: { ...pending, phase: 'unknown' } },
    });
    expect((await screen.findByLabelText('Unfinished index move')).textContent).toContain('phase unknown');
    expect(screen.queryByRole('link', { name: 'Index' })).toBeNull();
  });

  it('Includes check-ins in the filter when a task with a backlog place moves there', async () => {
    mount('#/work', { queue: {
      ...overview, projects: [...overview.projects, { ...overview.projects[0], slug: 'check-ins', name: 'Check-ins' }],
      tasks: [{ ...initial, project: 'check-ins' }, ...overview.tasks.slice(1)],
    } });
    expect(await screen.findByRole('option', { name: 'Check-ins' })).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'check-ins' } });
    await waitFor(() => expect(screen.queryByText('#2 · oneiroi')).toBeNull());
    expect(await screen.findByText('#1 · check-ins')).toBeTruthy();
  });

  it('36. Recovery stopped names the failure and asking again resumes the same move', async () => {
    let done = false;
    const send = vi.fn(() => { done = true; return answer; });
    mount('#/work/task/1', {
      queueTask: () => done ? after : { ...after, move_projects: [], unfinished_move: { ...pending, stopped: true, last_failure: 'The record failed.' } },
      queueTaskProject: send,
    });
    expect(await screen.findByText('Recovery stopped. The record failed.')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Resume index move' }));
    expect(send).toHaveBeenCalledWith(1, 'oneiroi', undefined);
    await waitFor(() => expect(screen.queryByLabelText('Unfinished index move')).toBeNull());
  });
});
