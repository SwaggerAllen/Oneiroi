import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type HouseDoc, type HousePost } from '../../api/client';
import { me } from '../../stories/data';
import { fail, installApi, PENDING, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useDrafts } from '../state/drafts';
import { useNavMemory } from '../state/nav';
import { SubjectContext } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { HOUSE, thread } from './keys';
import { QueueSpaceContext } from './queueSpace';
import type { QueueAction } from '../../api/types';
import { activity, cannot, overview, queueApi, shelf, taskPage, twoRuns } from './storyData';
import { TaskPage } from './TaskPage';

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const path = 'threads/work-task-1';
const chat = `#/work/chat/${path}`;
const task = '#/work/task/1';
const at = (minute: number) => `2026-12-30T20:${String(minute).padStart(2, '0')}:00Z`;
const event = (n: number, minute = n) => ({ ...taskPage.history[0], id: n, event_number: n, what: 'decided', outcome: 'changes', act_id: '199.3', note: `Decision ${n}`, at: at(minute) });
const page = (...history: typeof taskPage.history) => ({ ...taskPage, history });
const post = (n: number, minute = n): HousePost => ({ path: `${path}/replies/${n}`, meta: { reply: String(n), by: 'Lily', by_id: 'r1', by_kind: 'resident', at: at(minute) }, body: `Post ${n}` });
const line = { ...post(1), meta: { ...post(1).meta, by_kind: 'platform', line: 'review:9001' }, body: 'Review line' };
const doc = (...replies: HousePost[]): HouseDoc => ({ path, title: 'On rivers', content: '', replies, commit: '0123456' });
const unread = (count: number, seen: string | null = at(0)): Awaited<ReturnType<typeof api.unread>> => ({
  residents: [],
  house: null,
  work: {
    count,
    threads: count ? { [path]: count } : {},
    seen: seen ? { [path]: seen } : {},
  },
});
const button = (name: string) => screen.getByRole('button', { name });
const click = (name: string) => fireEvent.click(button(name));
const articles = () => within(screen.getByRole('feed')).getAllByRole('article');

function mount(mocks: ApiMocks = {}, start = chat) {
  const markRead = vi.fn(async () => undefined);
  installApi({ ...queueApi, residents: [], queueTask: page(), householdRead: doc(), unread: unread(0), markRead, ...mocks });
  startAt(start);
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: 'work', slug: 'work', name: 'Work', kind: 'work' }}>
        <WorkHome />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  return { queries, markRead };
}

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
  localStorage.clear();
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  useDrafts.setState({ drafts: {} });
});

describe("The task's thread with its history (client#80 to #85)", () => {
  it('1 opens on the newest event, tagged with its step', async () => {
    const rows = Array.from({ length: 40 }, (_, i) => event(i + 1, 1));
    rows[39].at = '2026-12-30T20:10:05.120000Z';
    mount({ queueTask: page(...rows), householdRead: doc(post(1), post(2), post(3)) });
    await screen.findByRole('feed');
    expect(articles()).toHaveLength(30);
    expect(articles()[0].textContent).toContain('199.3 decided changes');
    expect(articles()[0].textContent).toContain('Decision 40');
    expect(within(articles()[0]).getByText('199.3')).toBeTruthy();
    expect(button('Load older (13)')).toBeTruthy();
  });

  it('2 scrolling and filtering keep the thread commit and the queue read intact', async () => {
    const record = { thread: doc(post(2), post(1)), page: page(...Array.from({ length: 40 }, (_, i) => event(i))) };
    const before = structuredClone(record);
    const householdReply = vi.fn();
    const queueNote = vi.fn();
    mount({ queueTask: () => record.page, householdRead: () => record.thread, householdReply, queueNote });
    fireEvent.scroll(await screen.findByRole('feed'));
    click('Load older (12)');
    click('Newest first');
    click('Posts only');
    expect(articles().map((e) => e.textContent)).toEqual([expect.stringContaining('Post 1'), expect.stringContaining('Post 2')]);
    expect(await api.householdRead(path)).toEqual(before.thread);
    expect(await api.queueTask(1)).toEqual(before.page);
    expect(householdReply).not.toHaveBeenCalled();
    expect(queueNote).not.toHaveBeenCalled();
  });

  it('3 announces a platform line giving way to its row and retains the match on stale history', async () => {
    let stale = false;
    const { queries } = mount({ householdRead: doc(line), queueTask: async () => {
      if (stale) throw new Error('failed');
      return page();
    } });
    await screen.findByText('Review line');
    act(() => queries.setQueryData([...HOUSE, 'queue', 'task', 1], page(event(9001, 1))));
    expect(await screen.findByText(/platform's line for 199.3 is now shown as its event/)).toBeTruthy();
    expect(articles()).toHaveLength(1);
    expect(articles()[0].textContent).toContain('Decision 9001');
    stale = true;
    await act(() => queries.invalidateQueries({ queryKey: [...HOUSE, 'queue', 'task', 1] }));
    await screen.findByText(/history is stale/);
    expect(screen.queryByText('Review line')).toBeNull();
    expect(articles()).toHaveLength(1);
  });

  it('7 History opens Events only in the viewer’s order and plain Chat opens All', async () => {
    const data = { queueTask: page(event(1), event(2)), householdRead: doc(post(3)) };
    mount(data);
    await screen.findByRole('feed');
    click('Newest first');
    cleanup();
    mount(data, task);
    fireEvent.click(await screen.findByRole('link', { name: 'History ›' }));
    await screen.findByRole('feed');
    expect(button('Events only').getAttribute('aria-pressed')).toBe('true');
    expect(articles()[0].textContent).toContain('Decision 1');
    expect(screen.queryByText('Post 3')).toBeNull();
    click('‹ Chat');
    fireEvent.click((await screen.findAllByRole('button', { name: "The task's thread" }))[0]);
    await screen.findByText('Post 3');
    expect(button('All').getAttribute('aria-pressed')).toBe('true');
    expect(button('Oldest first')).toBeTruthy();
    cleanup();
    mount({ ...data, queue: { ...overview, me: 'witness:a2' } });
    await screen.findByRole('feed');
    expect(articles()[0].textContent).toContain('Post 3');
  });

  it('8 a thread not opened yet has an empty Posts only view', async () => {
    mount({ householdRead: fail(404), queueTask: page(event(1)) });
    await screen.findByRole('feed');
    click('Posts only');
    expect(screen.getByText('No posts on this task yet.')).toBeTruthy();
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('8 announces the first post after a 404 thread', async () => {
    const { queries } = mount({ householdRead: fail(404), queueTask: page(event(1)) });
    await screen.findByRole('feed');
    act(() => queries.setQueryData(thread(path), doc(post(2))));
    await screen.findByText('Post 2');
    expect(screen.getByText('1 new entry')).toBeTruthy();
  });

  it('9 the sole note control and live runs stay under Layers and the note event is tagged task', async () => {
    const queueTask = { ...page({ ...event(1), what: 'note', act_id: null, note: 'The note' }), layers: [[activity(1, { assignee: 'resident:r1', status: 'active', view: 'active' })]] };
    mount({ queueTask, work: twoRuns }, task);
    const card = await screen.findByRole('region', { name: 'Task note and live runs' });
    // Under the layers and the controls row, where a succession's History card is; Note… is offered once, here (client#85).
    const controls = screen.getByRole('region', { name: 'Controls' });
    expect(screen.getByRole('region', { name: 'Layers' }).nextElementSibling).toBe(controls);
    expect(controls.compareDocumentPosition(card) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(within(controls).queryByRole('button', { name: 'Note…' })).toBeNull();
    expect(within(controls).getAllByRole('button').length).toBeGreaterThan(0);
    expect(screen.queryByText(/^History ·/)).toBeNull();
    expect(screen.getByLabelText('A note on the task (it moves nothing)')).toBe(within(card).getByLabelText('A note on the task (it moves nothing)'));
    await within(card).findByText(/1.2 running on Lily's line/);
    fireEvent.click(screen.getByRole('link', { name: 'History ›' }));
    await screen.findByRole('feed');
    expect(articles()[0].textContent).toContain('The note');
    expect(within(articles()[0]).getByText('task')).toBeTruthy();
    expect(screen.queryByLabelText('A note on the task (it moves nothing)')).toBeNull();
    expect(screen.queryByText(/1.2 running on Lily's line/)).toBeNull();
  });

  it("9 the card's note is the server's list's: held with its reasons, or absent with no live run", async () => {
    const held = 'The task is marked questionable: answer the mark first.';
    const withNote = (note: QueueAction[]) => ({ ...page(), actions: { ...taskPage.actions!, task: [...taskPage.actions!.task.filter((x) => x.action !== 'note'), ...note] } });
    mount({ queueTask: withNote([cannot('note', held)]) }, task);
    const card = await screen.findByRole('region', { name: 'Task note and live runs' });
    const note = within(card).getByRole('button', { name: 'Note…' });
    expect(note.getAttribute('aria-disabled')).toBe('true');
    expect(document.getElementById(note.getAttribute('aria-describedby')!)?.textContent).toBe(held);
    expect(within(card).queryByLabelText('A note on the task (it moves nothing)')).toBeNull();
    cleanup();
    mount({ queueTask: withNote([]) }, task);
    await screen.findByRole('region', { name: 'Layers' });
    expect(screen.queryByRole('region', { name: 'Task note and live runs' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Note…' })).toBeNull();
  });

  it('10 History leaves three unread until All draws the posts', async () => {
    const queueTask = { ...page(event(4)), counts: { chat_unread: 3, open_questions: 0 } };
    const { markRead } = mount({ queueTask, unread: unread(3), householdRead: doc(post(1), post(2), post(3)) }, task);
    await screen.findByRole('link', { name: 'Chat · 3 unread ›' });
    fireEvent.click(screen.getByRole('link', { name: 'History ›' }));
    await screen.findByRole('feed');
    expect(markRead).not.toHaveBeenCalled();
    click('All');
    expect(articles()).toHaveLength(4);
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(3), path));
  });

  it('11 all 45 stay counted until Load older draws the last 15', async () => {
    const { markRead } = mount({ unread: unread(45), householdRead: doc(...Array.from({ length: 45 }, (_, i) => post(i + 1))) });
    await screen.findByRole('feed');
    expect(articles()).toHaveLength(30);
    expect(markRead).not.toHaveBeenCalled();
    click('Load older (15)');
    expect(articles()).toHaveLength(45);
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(45), path));
  });

  it('12 announces a late row with a jump and holds the visible article and draft', async () => {
    const { queries } = mount({ householdRead: doc(post(8), post(12)) });
    await screen.findByRole('feed');
    const composer = screen.getByLabelText('Your reply');
    fireEvent.change(composer, { target: { value: 'Keep me' } });
    const [newest, anchor] = articles();
    const region = anchor.closest('[role="region"]')!;
    vi.spyOn(region, 'getBoundingClientRect').mockReturnValue(new DOMRect(0, 100, 360, 200));
    vi.spyOn(anchor, 'getBoundingClientRect').mockImplementation(() => new DOMRect(0, anchor.previousElementSibling === newest ? 100 : 150, 360, 50));
    act(() => queries.setQueryData([...HOUSE, 'queue', 'task', 1], page(event(9))));
    const notice = await screen.findByText(/1 earlier entry arrived/);
    expect(notice.textContent).toContain('1 earlier entry arrived: 199.3 decided changes');
    expect(notice.textContent).not.toContain('Decision 9');
    expect(notice.closest('[aria-live="polite"]')).toBeTruthy();
    expect(articles().map((e) => e.id)).toEqual(['t:12', 'h:9:0', 't:8']);
    expect(region.scrollTop).toBe(50);
    expect(screen.getByDisplayValue('Keep me')).toBe(composer);
    click('Jump to it');
    expect(document.activeElement).toBe(articles()[1]);
  });

  it('the reply box under the stream offers the mention list (client#62) and keeps its draft through a filter change', async () => {
    const member = (kind: 'witness' | 'resident', id: string, name: string, handles: string[]) => ({ kind, id, name, handles, joined_at: '2026-12-01T00:00:00Z', signed_version: 1 });
    const householdContract = { household_id: 'h1', in_force: null, versions: [], ballots: [], members: [member('witness', 'a1', 'Andrew', ['Andrew', 'andrew']), member('resident', 'r1', 'Lily', ['lily', 'Lily'])] };
    mount({ householdContract, queueTask: page(event(1)), householdRead: doc(post(2)) });
    await screen.findByRole('feed');
    const composer = screen.getByLabelText('Your reply') as HTMLTextAreaElement;
    expect(composer.getAttribute('role')).toBe('combobox');
    act(() => composer.focus());
    fireEvent.input(composer, { target: { value: '@l' }, inputType: 'insertText' });
    await waitFor(() => expect(screen.queryAllByRole('option').map((o) => o.querySelector('span')?.textContent)).toEqual(['@lily']));
    fireEvent.keyDown(composer, { key: 'Tab' });
    await waitFor(() => expect(composer.value).toBe('@lily '));
    click('Events only');
    click('Posts only');
    click('All');
    expect(screen.getByLabelText('Your reply')).toBe(composer);
    expect(composer.value).toBe('@lily ');
  });

  it('12 names the task and omits a missing outcome for a late task note', async () => {
    const { queries } = mount({ householdRead: doc(post(12)) });
    await screen.findByRole('feed');
    act(() => queries.setQueryData([...HOUSE, 'queue', 'task', 1], page({ ...event(9), act_id: null, what: 'note', outcome: null })));
    const notice = await screen.findByText(/1 earlier entry arrived/);
    expect(notice.textContent).toContain('1 earlier entry arrived: task note ·');
    expect(notice.textContent).not.toContain('Decision 9');
  });

  it('15 a failed history hides no line, offers Retry and suppresses empty states', async () => {
    const queueTask = vi.fn().mockRejectedValueOnce(new Error('missing')).mockResolvedValue(page(event(9001, 1)));
    mount({ queueTask, householdRead: doc(line, post(2)) });
    await screen.findByText(/history couldn't be read/);
    expect(articles()).toHaveLength(2);
    click('Events only');
    expect(screen.getByText('Review line')).toBeTruthy();
    expect(screen.queryByText('No events on this task yet.')).toBeNull();
    click('Retry');
    await screen.findByText(/Decision 9001/);
    expect(screen.queryByText('Review line')).toBeNull();
    expect(button('Events only').getAttribute('aria-pressed')).toBe('true');
    expect(screen.queryByText(/now shown as its event/)).toBeNull();
  });

  it('15 Retry opens the newest 30 without announcing the first history read', async () => {
    const rows = Array.from({ length: 40 }, (_, i) => event(i + 2));
    const queueTask = vi.fn().mockRejectedValueOnce(new Error('missing')).mockResolvedValue(page(...rows));
    mount({ queueTask, householdRead: doc(post(1), post(42), post(43)) });
    await screen.findByText(/history couldn't be read/);
    click('Newest first');
    fireEvent.change(screen.getByLabelText('Your reply'), { target: { value: 'Keep me' } });
    click('Retry');
    await screen.findByText(/Decision 41/);
    expect(articles()).toHaveLength(30);
    expect(screen.queryByText(/earlier entry arrived/)).toBeNull();
    expect(articles()[0].id).toBe('h:14:0');
    expect(button('Load older (13)')).toBeTruthy();
    expect(screen.getByDisplayValue('Keep me')).toBeTruthy();
  });

  it('16 a failed thread keeps events and sends no mark even in Posts only', async () => {
    const { markRead } = mount({ queueTask: page(event(1)), householdRead: fail() });
    await screen.findByText(/thread couldn't be read/);
    expect(articles()).toHaveLength(1);
    click('Posts only');
    expect(screen.getByRole('alert').textContent).toContain('posts and the platform');
    expect(screen.queryByText('No posts on this task yet.')).toBeNull();
    expect(markRead).not.toHaveBeenCalled();
  });

  it('16 Retry opens the newest 30 without announcing or marking undrawn posts', async () => {
    const posts = Array.from({ length: 40 }, (_, i) => post(i + 2));
    const householdRead = vi.fn().mockRejectedValueOnce(new Error('missing')).mockResolvedValue(doc(...posts));
    const { markRead } = mount({ householdRead, queueTask: page(event(1), event(42), event(43)), unread: unread(40) });
    await screen.findByText(/thread couldn't be read/);
    click('Retry');
    await screen.findByText('Post 41');
    expect(articles()).toHaveLength(30);
    expect(screen.queryByText(/earlier entry arrived/)).toBeNull();
    expect(markRead).not.toHaveBeenCalled();
    click('Load older (13)');
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(41), path));
  });

  it('16 a failed refresh keeps the thread stale and cannot mark newly drawn posts until Retry succeeds', async () => {
    const householdRead = vi.fn().mockResolvedValueOnce(doc(post(5))).mockRejectedValueOnce(new Error('missing')).mockResolvedValue(doc(post(5)));
    const { queries, markRead } = mount({ householdRead, queueTask: page(event(10)), unread: unread(1) }, `${chat}?events=1`);
    await screen.findByRole('feed');
    await act(() => queries.invalidateQueries({ queryKey: thread(path) }));
    await screen.findByText('The thread is stale.');
    click('All');
    expect(screen.getByText('Post 5')).toBeTruthy();
    expect(markRead).not.toHaveBeenCalled();
    click('Retry');
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(5), path));
  });

  it('16 announces a new post when a stale thread recovers', async () => {
    const householdRead = vi.fn().mockResolvedValueOnce(doc(post(5))).mockRejectedValueOnce(new Error('missing')).mockResolvedValue(doc(post(5), post(6)));
    const { queries } = mount({ householdRead });
    await screen.findByText('Post 5');
    await act(() => queries.invalidateQueries({ queryKey: thread(path) }));
    await screen.findByText('The thread is stale.');
    click('Retry');
    await screen.findByText('Post 6');
    expect(screen.getByText('1 new entry')).toBeTruthy();
  });

  it('17 an event after the mark is new even with zero unread and Chat stays clear', async () => {
    const { markRead } = mount({ queueTask: page(event(5)), unread: unread(0, at(0)) });
    await screen.findByRole('feed');
    expect(within(articles()[0]).getByText('new')).toBeTruthy();
    expect(within(screen.getByRole('navigation', { name: 'Work' })).getByRole('button', { name: 'Chat' })).toBeTruthy();
    expect(markRead).not.toHaveBeenCalled();
    cleanup();
    mount({ queueTask: page(event(5)), unread: unread(0, null) });
    await screen.findByRole('feed');
    expect(screen.queryByText('new')).toBeNull();
  });

  it('a drawn arrival advances the mark past old posts outside the window with zero unread at opening', async () => {
    const old = Array.from({ length: 45 }, (_, i) => post(i + 1));
    const { queries, markRead } = mount({ householdRead: doc(...old), unread: unread(0, at(45)) });
    await screen.findByRole('feed');
    expect(articles()).toHaveLength(30);
    expect(markRead).not.toHaveBeenCalled();
    act(() => queries.setQueryData(thread(path), doc(...old, post(46))));
    await screen.findByText('Post 46');
    expect(screen.queryByText('Post 1')).toBeNull();
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(46), path));
  });

  it('18 a succession keeps the History card oldest first and has no History link', async () => {
    installApi({ ...queueApi, queueTask: page(event(1), event(2)) });
    startAt(task);
    render(
      <QueryClientProvider client={new QueryClient()}>
        <QueueSpaceContext.Provider value={{ space: { kind: 'succession', residentId: 'r1', workspaceId: 'w' }, key: ['succession'], api }}>
          <TaskPage overview={overview} names={{}} number={1} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>,
    );
    const details = (await screen.findByText('History · 2')).closest('details')!;
    fireEvent.click(details.querySelector('summary')!);
    expect(details.textContent).toMatch(/Decision 1.*Decision 2/);
    expect(screen.queryByRole('link', { name: 'History ›' })).toBeNull();
    // A succession's Note… stays in its controls row, and it has no note card.
    expect(within(screen.getByRole('region', { name: 'Controls' })).getByRole('button', { name: 'Note…' })).toBeTruthy();
    expect(screen.queryByRole('region', { name: 'Task note and live runs' })).toBeNull();
  });

  it('19 the feed keeps its chip focused and preserves the full step and seven pin characters at 360px', async () => {
    vi.spyOn(window, 'innerWidth', 'get').mockReturnValue(360);
    mount({ queueTask: page({ ...event(1), pin: 'abc123456789' }) });
    await screen.findByRole('feed');
    const chip = button('Events only');
    chip.focus();
    fireEvent.click(chip);
    expect(document.activeElement).toBe(chip);
    expect(within(articles()[0]).getByText('199.3')).toBeTruthy();
    expect(within(articles()[0]).getByText('@abc1234')).toBeTruthy();
  });

  it('21 marks only the newest thread instant and leaves an undrawn arrival unread', async () => {
    const { queries, markRead } = mount({ householdRead: doc(post(5)), queueTask: page(event(10)) });
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(5), path));
    click('Events only');
    act(() => queries.setQueryData(thread(path), doc(post(5), post(7))));
    await waitFor(() => expect(queries.getQueryData<HouseDoc>(thread(path))?.replies).toHaveLength(2));
    expect(markRead).toHaveBeenCalledTimes(1);
    click('All');
    await waitFor(() => expect(markRead).toHaveBeenCalledWith('work:h1', at(7), path));
  });

  it('both pending, then both failed, offer one retry and no read mark', async () => {
    mount({ queueTask: PENDING, householdRead: PENDING });
    await screen.findByText('Reading the task…');
    cleanup();
    const { markRead } = mount({ queueTask: fail(), householdRead: fail() });
    await screen.findByRole('alert');
    expect(button('Retry')).toBeTruthy();
    expect(screen.queryByRole('feed')).toBeNull();
    expect(markRead).not.toHaveBeenCalled();
  });
});

describe("Copy citation in the task's thread (client#70 to #72, client#85)", () => {
  const house = 'house/strut@home.example:';
  const named = { me: { ...me, server: 'home.example' }, householdShelf: { ...shelf, slug: 'strut' } };
  const copyOf = (text: string) => screen.findByRole('button', { name: `Copy citation ${text}` });
  const threadControls = () => screen.queryAllByRole('button', { name: /^Copy citation .*thread\/work-task-1/ });

  it('the header and each reply copy the pinned strings, an event row and the trunk have none, and a refreshed read moves the pin', async () => {
    const user = userEvent.setup();
    const draft = { ...post(2), meta: { ...post(2).meta, by_kind: 'platform', line: 'draft:plans/a.md@abc1234' }, body: 'Draft line' };
    const link = { ...post(3), meta: { ...post(3).meta, by_kind: 'link' }, body: 'Lily in the plan: first words' };
    const { queries } = mount({ ...named, queueTask: page(event(9)), householdRead: { ...doc(post(1), draft, link), trunk: { path: `${path}/trunk`, meta: { posted_at: at(0) }, body: 'The trunk' } } });
    const whole = `${house}thread/work-task-1@0123456`;
    await user.click(await copyOf(whole));
    expect(await navigator.clipboard.readText()).toBe(whole);
    for (const [n, words] of [[1, 'Post 1'], [2, 'Draft line'], [3, 'first words']] as const) {
      const text = `${house}thread/work-task-1/${n}@0123456`;
      const control = await copyOf(text);
      // On its own row, outside the row's words.
      const row = articles().find((a) => a.textContent?.includes(words))!;
      expect(row.contains(control)).toBe(true);
      expect(control.closest('[aria-live]')).toBeNull();
      await user.click(control);
      expect(await navigator.clipboard.readText()).toBe(text);
    }
    const eventRow = articles().find((a) => a.textContent?.includes('Decision 9'))!;
    expect(within(eventRow).queryByRole('button', { name: /^Copy citation/ })).toBeNull();
    const trunk = articles().find((a) => a.textContent?.includes('The trunk'))!;
    expect(within(trunk).queryByRole('button', { name: /^Copy citation/ })).toBeNull();
    expect(threadControls()).toHaveLength(4);
    // One header control under every filter.
    click('Events only');
    expect(await copyOf(whole)).toBeTruthy();
    // The unmatched draft line stays among the events, with its control; the event row has none.
    expect(threadControls().map((c) => c.getAttribute('aria-label'))).toEqual([`Copy citation ${whole}`, `Copy citation ${house}thread/work-task-1/2@0123456`]);
    click('Posts only');
    expect(await copyOf(whole)).toBeTruthy();
    click('All');
    act(() => queries.setQueryData(thread(path), { ...doc(post(1)), commit: 'fedcba9' }));
    await copyOf(`${house}thread/work-task-1@fedcba9`);
    expect(await copyOf(`${house}thread/work-task-1/1@fedcba9`)).toBeTruthy();
    expect(screen.queryByRole('button', { name: `Copy citation ${whole}` })).toBeNull();
  });

  it('shows no control with no thread read in hand: a thread not opened yet, or a failed first read', async () => {
    mount({ ...named, householdRead: fail(404), queueTask: page(event(1)) });
    await screen.findByRole('feed');
    expect(screen.queryAllByRole('button', { name: /^Copy citation/ })).toHaveLength(0);
    cleanup();
    mount({ ...named, householdRead: fail(500), queueTask: page(event(1)) });
    await screen.findByText(/The thread couldn't be read/);
    expect(screen.queryAllByRole('button', { name: /^Copy citation/ })).toHaveLength(0);
  });
});
