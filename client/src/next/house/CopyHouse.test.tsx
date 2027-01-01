import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { ReactNode } from 'react';
import { afterEach, expect, it, vi } from 'vitest';
import { me } from '../../stories/data';
import { LILY } from '../../stories/env';
import { fail, installApi, PENDING, type ApiMocks } from '../../stories/mockApi';
import { SubjectContext } from '../state/resident';
import { StepChat } from '../succession/Thread';
import { thread as entries } from '../succession/storyData';
import { BookmarkPage } from '../soul/Memory';
import { bm } from '../soul/storyData';
import { Backlog } from './Backlog';
import { DocumentScreen, ThreadBar } from './DocumentScreen';
import { HouseRecords } from './HouseRecords';
import { api, type QueueRecord } from '../../api/client';
import { QueueSpaceContext, queueKey } from './queueSpace';
import { WorkQuestions } from './WorkQuestions';
import { WorkWaiting } from './WorkWaiting';
import { TriageView } from './Triage';
import { PostReacts } from './PostReacts';
import { QuestionsBeside } from './Questions';
import { ActivityPage, TaskPage } from './TaskPage';
import { TaskThread } from './TaskThread';
import { Threads, ThreadView } from './Threads';
import { WorkChat } from './WorkChat';
import { WorkRecords } from './WorkRecords';
import { HOUSE_SPACE } from './space';
import {
  activity,
  backlog,
  docContext,
  triageApi,
  taskPageQuestions,
  workThreads,
  overview,
  question,
  queueApi,
  records,
  shelf,
  task,
  taskPage,
  thread,
  weekDoc,
} from './storyData';

window.matchMedia ??= (query: string) =>
  ({
    matches: false,
    media: query,
    onchange: null,
    addEventListener: () => undefined,
    removeEventListener: () => undefined,
    addListener: () => undefined,
    removeListener: () => undefined,
    dispatchEvent: () => false,
  }) as MediaQueryList;

const path = 'shared/lily/design/ui-spike-04-promote.md';
const house = 'house/strut@home.example:';
const pr = 'github/SwaggerAllen/Oneiroi:pr/310';
const pull = { scope: 'github/SwaggerAllen/Oneiroi', kind: 'pr', ref: '310' };
const server = 'home.example';
const head = '3c1ff9fae876';
const named = { ...shelf, slug: 'strut', commit: head };
const context = { ...docContext, house: null, review: null };

function show(children: ReactNode, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, me: { ...me, server }, householdShelf: named, documentContext: context, ...mocks });
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  return render(
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={LILY}>{children}</SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

function documentView(commit: string | null, pin = '') {
  show(<DocumentScreen citation={house + 'doc/' + path + pin} onBack={vi.fn()} />, {
    householdRead: { ...weekDoc, path, commit, head: pin ? 'c47d0e1' : commit },
  });
}

const button = (text: string) => screen.findByRole('button', { name: 'Copy citation ' + text });
const controls = () => screen.queryAllByRole('button', { name: /^Copy citation/ });
async function copy(text: string) {
  const user = userEvent.setup();
  await user.click(await button(text));
  expect(await navigator.clipboard.readText()).toBe(text);
}

it('1. Document at the shown head', async () => {
  documentView(head);
  const text = house + 'doc/' + path + '@' + head;
  const control = await button(text);
  expect(control.textContent).toBe('Copy citation');
  userEvent.setup();
  const write = vi.spyOn(navigator.clipboard, 'writeText').mockResolvedValue();
  vi.useFakeTimers();
  await act(async () => control.click());
  expect(write).toHaveBeenCalledWith(text);
  const notice = screen.getByText('Copied');
  act(() => vi.advanceTimersByTime(4999));
  expect(notice?.textContent).toBe('Copied ' + text);
  act(() => vi.advanceTimersByTime(1));
  expect(notice?.isConnected).toBe(false);
});

it('2. Older version on screen', async () => {
  documentView('9f31c2a', '@9f31c2a');
  await copy(house + 'doc/' + path + '@9f31c2a');
});

it('reports a failed pinned read without referring to approval outside a review', async () => {
  show(<DocumentScreen citation={house + 'doc/' + path + '@9f31c2a'} onBack={vi.fn()} />, { householdRead: fail(404, 'Missing revision') });
  expect(await screen.findByText(/The revision at 9f31c2a could not be shown.*Missing revision/)).toBeTruthy();
  expect(screen.queryByText(/Approval at it stays off/)).toBeNull();
});

it('4. Task, step, question: no pin', async () => {
  const q = { ...overview, tasks: [task(196, 'The card')] };
  show(<Backlog names={{}} overview={q} cards={[]} />, {
    queueBacklog: { ...backlog, entries: [{ kind: 'task', number: 196, open: true, top: true }], finished: [] },
  });
  await copy(house + 'task/196');
  cleanup();
  show(
    <>
      <TaskPage number={196} names={{}} overview={q} />
      <QuestionsBeside questions={[question({ citation: '193.1/q2' })]} names={{}} href={() => '#'} />
    </>,
    { queueTask: { ...taskPage, task: q.tasks[0], layers: [[activity(0, { act_id: '196.3' })]] } },
  );
  await copy(house + 'step/196.3');
  await copy(house + 'question/193.1/q2');
});

it('5. House thread reply', async () => {
  const id = '2026-12-13-some-ui-changes-that-i-ve-been-mulling';
  const doc = { ...thread, path: 'threads/' + id, commit: '45f732b', replies: [{ path: 'r4', meta: { reply: '4' }, body: 'Fourth' }] };
  show(<ThreadView space={HOUSE_SPACE} path={doc.path} />, { householdRead: doc });
  await copy(house + 'thread/' + id + '/4@45f732b');
  await copy(house + 'thread/' + id + '@45f732b');
});

it('9. Clipboard refused', async () => {
  documentView(head);
  const text = house + 'doc/' + path + '@' + head;
  const user = userEvent.setup();
  vi.spyOn(navigator.clipboard, 'writeText').mockRejectedValue(new Error('refused'));
  const control = await button(text);
  await user.click(control);
  const field = await screen.findByLabelText<HTMLInputElement>("Couldn't copy — select and copy it");
  expect(field.value).toBe(text);
  expect([field.selectionStart, field.selectionEnd]).toEqual([0, text.length]);
  vi.useFakeTimers();
  fireEvent.blur(window);
  act(() => vi.advanceTimersByTime(5100));
  fireEvent.focus(window);
  expect(document.activeElement).toBe(field);
  vi.useRealTimers();
  await user.tab();
  expect(document.activeElement).toBe(control);
  expect(field.isConnected).toBe(false);
  await user.click(control);
  const again = await screen.findByLabelText<HTMLInputElement>("Couldn't copy — select and copy it");
  expect([again.selectionStart, again.selectionEnd]).toEqual([0, text.length]);
  await user.keyboard('{Escape}');
  expect(document.activeElement).toBe(control);
});

it('10. No kind, no control', async () => {
  // A house task's history is read in its thread (client#85): no event row there has a control.
  show(<TaskThread overview={overview} task={1} path="threads/work-task-1" events onJump={() => undefined} />, {
    householdRead: { path: 'threads/work-task-1', title: '', content: '', commit: head, replies: [] },
    unread: { residents: [], house: null },
  });
  const rows = within(await screen.findByRole('feed')).getAllByRole('article');
  expect(rows).toHaveLength(2);
  for (const row of rows) expect(row.querySelector('[aria-label^="Copy citation"]')).toBeNull();
  cleanup();
  show(<PostReacts thread="threads/test" post="trunk" canReact reacts={[{ number: 1, post: 'trunk', glyph: '🌿', by: 'Andrew', by_id: 'a1', at: '2026-12-10T09:05:00Z' }]} />);
  expect(controls()).toHaveLength(0);
  cleanup();
  const mine = { path: 'threads/idea', title: 'Idea', doc: 'design/idea.md' };
  show(<ThreadBar citation="lily@home.example:design/idea.md" />, {
    documentContext: { ...context, resident_id: 'r1', mine },
    residentThread: { ...mine, doc: null, text: 'Idea', trunk: { body: 'An idea', meta: {} }, replies: [{ number: 1, body: 'Words', meta: {} }] },
  });
  await screen.findByText('Thread · 2');
  expect(controls()).toHaveLength(0);
  fireEvent.click(screen.getByLabelText('Open the thread'));
  await copy('lily@home.example:thread/idea/1');
  expect(controls()).toHaveLength(1);
});

it('11. Disabled with a reason', async () => {
  documentView(null);
  const user = userEvent.setup();
  const write = vi.spyOn(navigator.clipboard, 'writeText');
  const control = await screen.findByRole('button', { name: 'Copy citation', description: 'No commit loaded for this view; reload' });
  expect(control.getAttribute('aria-disabled')).toBe('true');
  for (let i = 0; i < 10 && document.activeElement !== control; i++) await user.tab();
  expect(document.activeElement).toBe(control);
  const description = document.getElementById(control.getAttribute('aria-describedby')!);
  expect(description?.hidden).toBe(true);
  expect(control.parentElement?.contains(description)).toBe(false);
  await user.keyboard('{Enter}');
  expect(description?.hidden).toBe(false);
  await user.click(control);
  expect(description?.hidden).toBe(false);
  expect(write).not.toHaveBeenCalled();
});

it('14. Succession reply: none', async () => {
  show(<StepChat step="pool" />, {
    successionThread: { path: 'threads/step-pool', commit: 'f1a2b3c', entries, open: false },
    workspaceShelf: { ...named, slug: 'lily-7' },
  });
  await copy('succession/lily-7@home.example:thread/step-pool@f1a2b3c');
  expect(controls()).toHaveLength(1);
  cleanup();
  show(<ThreadView space={HOUSE_SPACE} path={thread.path} />, { householdRead: { ...thread, commit: head } });
  await button(house + 'thread/checkin-2026-11-30-morning/3@' + head);
  expect(controls()).toHaveLength(4);
});

function slots(citation: string, pin: string | null, target: QueueRecord['target'] = pull) {
  const result = structuredClone(records);
  const task = result.tasks[0];
  const row = task.groups[0].records[0];
  task.groups = [{ group: citation === pr ? 'pr' : 'supporting', records: [{ ...row, target, operative: { ...row.operative, citation, pin }, superseded: [] }] }];
  return result;
}

it('15. Code', async () => {
  show(<WorkRecords overview={overview} names={{}} />, { queueRecords: slots(pr, null) });
  await copy(pr);
  cleanup();
  const activityWithPR = activity(1, { artifact: 'github:pr/310', artifact_target: pull });
  show(<ActivityPage actId="1.2" names={{}} number={1} overview={overview} />, {
    queueTask: { ...taskPage, layers: [[activity(0)], [activityWithPR]] },
  });
  await copy(pr);
  await copy(house + 'step/1.2');
});

it('16. No server name', async () => {
  const view = (
    <>
      <BookmarkPage number={42} onBack={vi.fn()} />
      <DocumentScreen citation={house + 'doc/' + path} onBack={vi.fn()} />
      <WorkRecords overview={overview} names={{}} />
    </>
  );
  const mocks = { bookmarkDetail: { bookmark: bm({ number: 42 }), span: [] }, householdRead: { ...weekDoc, path, commit: head }, queueRecords: slots(pr, null) };
  show(view, { ...mocks, me: { ...me, server: null } });
  const reason = 'This server has no name yet (APSU_SERVER_NAME), so no citation can be formed';
  await waitFor(() => expect(screen.getAllByTitle(reason)).toHaveLength(2));
  for (const control of screen.getAllByTitle(reason)) expect(control.getAttribute('aria-disabled')).toBe('true');
  await copy(pr);
  cleanup();
  show(view, { ...mocks, me: fail(403, 'Account unavailable') });
  await waitFor(() => expect(screen.getAllByTitle(/Couldn't read your account.*Account unavailable/)).toHaveLength(2));
  for (const control of screen.getAllByTitle(/Couldn't read your account/)) expect(control.getAttribute('aria-disabled')).toBe('true');
  expect(screen.queryByTitle(reason)).toBeNull();
});

it.each([
  { householdShelf: PENDING, description: /Reading the house shelf…/ },
  { householdShelf: fail(403, 'Shelf unavailable'), description: /Couldn't read the house shelf.*Shelf unavailable/ },
] as const)('16. Shelf read $description', async ({ householdShelf, description }) => {
  show(<DocumentScreen citation={house + 'doc/' + path} onBack={vi.fn()} />, {
    householdShelf, householdRead: { ...weekDoc, path, commit: head },
  });
  const control = await screen.findByRole('button', { name: 'Copy citation', description });
  expect(control.getAttribute('aria-disabled')).toBe('true');
  expect(screen.queryByTitle('This house has no name for citations yet')).toBeNull();
});

it('18. No false success', async () => {
  show(
    <>
      <Backlog overview={{ ...overview, tasks: [] }} names={{}} cards={[]} />
      <TaskPage number={196} names={{}} overview={overview} />
      <DocumentScreen citation={house + 'doc/' + path + '@9f31c2a'} onBack={vi.fn()} />
    </>,
    {
      queueBacklog: { ...backlog, entries: [{ kind: 'task', number: 196, open: true, top: true }], finished: [] },
      // Its one layer the open one, so the layer list shows its step line (client#85).
      queueTask: { ...taskPage, task: { ...taskPage.task, open_layer: 0 }, layers: [[activity(0, { act_id: '196.' })]] },
      householdRead: { ...weekDoc, path, commit: head },
    },
  );
  const user = userEvent.setup();
  const write = vi.spyOn(navigator.clipboard, 'writeText');
  await waitFor(() => expect(screen.getAllByTitle("This id isn't a valid citation")).toHaveLength(2));
  const disabled = [...screen.getAllByTitle("This id isn't a valid citation"), screen.getByTitle('No commit loaded for this view; reload')];
  for (const control of disabled) {
    expect(control.getAttribute('aria-disabled')).toBe('true');
    await user.click(control);
  }
  expect(write).not.toHaveBeenCalled();
  expect(screen.queryByText(/^Copied /)).toBeNull();
});

it('22. A folder copied', async () => {
  const folder = 'lily@home.example:folder/work/influencer/task-12/@a1b2c3d';
  show(<WorkRecords overview={overview} names={{}} />, { queueRecords: slots(folder, 'a1b2c3d', { scope: 'lily', kind: 'folder', ref: 'work/influencer/task-12/' }) });
  await copy(folder);
});

it('House Records and the two thread lists use the commits from their own reads', async () => {
  show(<HouseRecords path="doc/plans/week.md" />, { householdRead: { ...weekDoc, commit: head } });
  await copy(house + 'doc/plans/week.md@' + head);
  cleanup();
  show(<Threads />);
  await copy(house + 'thread/herons@' + head);
  cleanup();
  show(<WorkChat overview={overview} thread={null} />);
  await copy(house + 'thread/work-task-1@45f732b');
});

it('the succession workspace scopes its Chat, Work and Records to the workspace', async () => {
  const space = { kind: 'succession' as const, residentId: 'r1', workspaceId: 'workspace' };
  const mocks = { workspaceShelf: { ...named, slug: 'lily-7' } };
  const prefix = 'succession/lily-7@home.example:';
  show(<Threads space={space} />, mocks);
  await copy(prefix + 'thread/herons@' + head);
  cleanup();
  show(<ThreadView space={space} path={thread.path} />, { ...mocks, workspaceRead: { ...thread, commit: '9f31c2a' } });
  await copy(prefix + 'thread/checkin-2026-11-30-morning@9f31c2a');
  expect(controls()).toHaveLength(1);
  cleanup();
  show(<HouseRecords space={space} path="doc/plans/week.md" />, { ...mocks, workspaceRead: { ...weekDoc, commit: head } });
  await copy(prefix + 'doc/plans/week.md@' + head);
  cleanup();
  show(
    <QueueSpaceContext.Provider value={{ api, space, key: queueKey(space) }}>
      <TaskPage number={1} overview={overview} names={{}} />
    </QueueSpaceContext.Provider>,
    { ...mocks, queueTask: taskPageQuestions },
  );
  await copy(prefix + 'task/1');
  await copy(prefix + 'step/1.2');
  await copy(prefix + 'question/1.2/q1');
});

it('the waiting view, Work Questions, question page and triage cite their targets', async () => {
  show(<WorkWaiting overview={overview} names={{}} who="witness:a1" />);
  await copy(house + 'question/1.2/q1');
  await copy(house + 'step/1.2');
  cleanup();
  show(<WorkQuestions overview={overview} names={{}} />);
  await copy(house + 'question/1.2/q1');
  cleanup();
  show(<ActivityPage actId="1.2/q1" number={1} overview={overview} names={{}} />, { queueTask: taskPageQuestions });
  await copy(house + 'question/1.2/q1');
  cleanup();
  show(<TriageView overview={overview} names={{}} />, { ...triageApi, me: { ...me, server }, householdShelf: named });
  await copy(house + 'task/207');
});

it('no citation for an unopened Work thread, or a house with no name', async () => {
  const tasks = structuredClone(workThreads.tasks);
  tasks[0].thread.last_at = null;
  show(<WorkChat overview={overview} thread={null} />, { householdWorkThreads: { tasks, commit: head } });
  expect((await screen.findAllByTitle("This id isn't a valid citation"))[0].getAttribute('aria-disabled')).toBe('true');
  expect(screen.queryByLabelText('Copy citation ' + house + 'thread/work-task-1@' + head)).toBeNull();
  cleanup();
  show(<TaskPage number={1} overview={overview} names={{}} />, { householdShelf: { ...named, slug: null } });
  expect((await screen.findAllByTitle('This house has no name for citations yet'))[0].getAttribute('aria-disabled')).toBe('true');
});

it('slots never copy an unresolved whole thread, a succession reply or a missing target', async () => {
  for (const target of [
    { scope: 'lily', kind: 'thread', ref: 'ours' },
    { scope: 'succession/lily-7', kind: 'thread', ref: 'step-pool/1' },
  ]) {
    const citation = target.scope + ':thread/' + target.ref;
    show(<WorkRecords overview={overview} names={{}} />, { queueRecords: slots(citation, null, target) });
    await screen.findByText(citation);
    expect(controls()).toHaveLength(0);
    cleanup();
  }
  show(<WorkRecords overview={overview} names={{}} />, { queueRecords: slots('slot:design', null, null) });
  expect((await screen.findByTitle("This id isn't a valid citation")).getAttribute('aria-disabled')).toBe('true');
});

it('the house document bar and sheet copy the loaded thread and replies', async () => {
  const summary = { path: thread.path, title: thread.title, doc: path };
  show(<ThreadBar citation={house + 'doc/' + path} />, {
    documentContext: { ...context, house: summary },
    householdRead: { ...thread, commit: head },
  });
  const whole = house + 'thread/checkin-2026-11-30-morning';
  await copy(whole + '@' + head);
  fireEvent.click(screen.getByLabelText('Open the thread'));
  await copy(whole + '/2@' + head);
  expect(screen.getAllByLabelText('Copy citation ' + whole + '@' + head)).toHaveLength(2);
});
