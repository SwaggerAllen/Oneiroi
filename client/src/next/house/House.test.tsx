import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, READ_TIMEOUT_MS, RequestFailed, RequestTimedOut, type HouseContract, type HouseTurns, type HouseShelf } from '../../api/client';
import type { LibraryIndex } from '../../api/types';
import { HOUSE_SUBJECT, SubjectContext } from '../state/resident';
import { Charter } from './Charter';
import { TabBar } from '../shell/TabBar';
import { HouseRecords } from './HouseRecords';
import { HouseTime } from './HouseTime';
import { Threads } from './Threads';
import { unreadKey } from '../state/keys';

const shelf: HouseShelf = {
  household_id: 'h1',
  slug: null,
  contract: 'CONTRACT.md',
  total: 1,
  from: 0,
  next: null,
  threads: [
    {
      kind: 'thread',
      path: 'threads/checkin-2026-11-16-morning',
      title: 'Morning, 2026-11-16',
      by: 'the platform',
      posted_at: '2026-11-16T15:30:00Z',
      replies: 1,
      last_reply_at: '2026-11-16T15:40:00Z',
      ballot: null,
    },
  ],
  documents: [],
};

const contract: HouseContract = {
  household_id: 'h1',
  in_force: { version: 1, prose: 'We share this house.', rules: [], settings: {}, bundle: null, ballot: null, decided_by: null, decided_at: '2026-11-11T10:00:00Z', note: 'founding' },
  versions: [],
  members: [
    { kind: 'witness', id: 'a1', name: "Lily's witness", joined_at: '2026-11-11T10:00:00Z', signed_version: 1 },
    { kind: 'resident', id: 'r1', name: 'Lily', joined_at: '2026-11-11T10:00:00Z', signed_version: 1 },
  ],
  catalog: [
    { key: 'witnesses_post', label: 'Witnesses post', about: 'Whether witnesses may post at all.', default: true, type: 'boolean' },
    { key: 'conversation', label: 'How the house talks', about: 'sheet or round_robin.', default: 'sheet', type: 'choice', options: ['sheet', 'round_robin'] },
  ],
  ballots: [
    {
      number: 2,
      thread: 'threads/quiet-mornings',
      bundle: [{ rule: 'No posts before 07:00.' }],
      term_days: 7,
      opened_by: 'Lily',
      opened_at: '2026-11-15T10:00:00Z',
      closes_at: '2026-11-22T10:00:00Z',
      note: 'mornings are for the work',
      closed_at: null,
      passed: null,
      yes: 1,
      no: 0,
      members: 3,
    },
  ],
};

const sheetTurn = { resident_id: 'r1', name: 'Lily', delivered_at: null, delivery: null, ending: null, ended_at: null, reason: null, ended: null, writes: [], kept: 0 };

const turns: HouseTurns = {
  conversation: 'sheet',
  settings: { turn_minutes: 5, digest_hours: 24, post_quota: 6, post_quota_window_hours: 24 },
  sheet: {
    fenced: false,
    queue: [],
    live: { ...sheetTurn, turn_id: '4', issued_at: '2026-11-16T16:06:00Z', expires_at: '2026-11-16T16:16:00Z', delivered_at: '2026-11-16T16:06:01Z', delivery: 'delivered' },
    lately: [],
  },
  rounds: null,
  round_threads: [],
  profiles: [{ kind: 'resident', id: 'r1', name: 'Lily', profile: 'on_turn' }],
  you: { id: 'a1', kind: 'witness', profile: null, queued: false, turn: null, quota: 6, quota_left: 5, quota_window_hours: 24, kept: [], kept_answers: [] },
};

function mount(node: React.ReactNode, queries = new QueryClient({ defaultOptions: { queries: { retry: false } } })) {
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: HOUSE_SUBJECT, slug: HOUSE_SUBJECT, name: 'The house', kind: 'house' }}>{node}</SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

describe('the house as a subject (2026-11-16)', () => {
  beforeEach(() => {
    vi.spyOn(api, 'householdShelf').mockResolvedValue(shelf);
    vi.spyOn(api, 'householdContract').mockResolvedValue(contract);
    vi.spyOn(api, 'householdTurns').mockResolvedValue(turns);
    vi.spyOn(api, 'householdWorking').mockResolvedValue({ working: [] });
    vi.spyOn(api, 'householdActivity').mockResolvedValue({ activity: [] });
    vi.spyOn(api, 'householdPushes').mockResolvedValue({ pushes: { round_end: true, rounds_stopped: true } });
    vi.spyOn(api, 'houseCheckins').mockResolvedValue({ zone: 'America/Los_Angeles', checkins: [] });
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it("has a resident's tabs, its soul its charter", () => {
    mount(<TabBar active="chat" onSelect={() => undefined} house />);
    const tabs = screen.getByRole('navigation', { name: 'Sections' });
    expect(within(tabs).getByRole('button', { name: /Charter/ })).toBeTruthy();
    expect(within(tabs).queryByRole('button', { name: /Soul/ })).toBeNull();
    expect(within(tabs).getByRole('button', { name: /Chat/ })).toBeTruthy();
  });

  it('shows the closed shelf notice without a thread list or composer', async () => {
    const notice = 'Threads and documents are closed by witnesses_read.';
    vi.mocked(api.householdShelf).mockResolvedValue({ contract, notice });
    mount(<Threads />);
    expect(await screen.findByText(notice)).toBeTruthy();
    expect(screen.queryByPlaceholderText("A new thread's title")).toBeNull();
    expect(screen.queryByLabelText('Threads')).toBeNull();
  });

  it('lists threads as the chat does, opens one in place, and the composer replies in it', async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue({
      path: 'threads/checkin-2026-11-16-morning',
      kind: 'thread',
      title: 'Morning, 2026-11-16',
      content: '',
      trunk: { path: 't', meta: { by: 'Lily', by_kind: 'resident', posted_at: '2026-11-16T15:30:00Z' }, body: 'The house checks in: Morning.', use_citations: ['lily:bookmark/7'] },
      replies: [{ path: 'r', meta: { reply: '1', by: 'Lily', by_kind: 'resident', by_id: 'r1', at: '2026-11-16T15:40:00Z' }, body: 'The writing moved.', use_citations: ['lily:bookmark/8'] }],
      ballot: null,
    });
    const reply = vi.spyOn(api, 'householdReply').mockResolvedValue({ number: 2 });
    mount(<Threads />);
    // No thread open: a title and words start one.
    expect(await screen.findByPlaceholderText("A new thread's title")).toBeTruthy();
    fireEvent.click(await screen.findByRole('button', { name: /Morning, 2026-11-16/ }));
    expect(await screen.findByText('The writing moved.')).toBeTruthy();
    expect(screen.getByRole('link', { name: 'lily:bookmark/7' }).getAttribute('href')).toBe('#/r/lily/records/cite/bookmark/7');
    expect(screen.getByRole('link', { name: 'lily:bookmark/8' }).getAttribute('href')).toBe('#/r/lily/records/cite/bookmark/8');
    // One open: the title field is gone, and the words reply in it.
    expect(screen.queryByPlaceholderText("A new thread's title")).toBeNull();
    fireEvent.change(screen.getByPlaceholderText('Reply in “Morning, 2026-11-16”'), { target: { value: 'Good work.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    await waitFor(() => expect(reply).toHaveBeenCalledWith('threads/checkin-2026-11-16-morning', 'Good work.'));
  });

  // The witness, 2026-11-19: the header stays put with its close, the
  // mentions line is in view above the list, and a thread opens at its
  // first unread (seshat#97).
  it('opens a thread at its first unread, under a header that closes it, the mentions line above the list', async () => {
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    const marked = vi.spyOn(api, 'markRead').mockResolvedValue(undefined as never);
    vi.spyOn(api, 'householdRead').mockResolvedValue({
      path: 'threads/checkin-2026-11-16-morning',
      kind: 'thread',
      title: 'Morning, 2026-11-16',
      content: '',
      trunk: { path: 't', meta: { by: 'the platform', posted_at: '2026-11-16T15:30:00Z' }, body: 'The house checks in: Morning.' },
      replies: [
        { path: 'r1', meta: { reply: '1', by: 'Lily', by_kind: 'resident', by_id: 'r1', at: '2026-11-16T15:40:00Z' }, body: 'Read before.' },
        { path: 'r2', meta: { reply: '2', by: 'Scarlett', by_kind: 'resident', by_id: 'r2', at: '2026-11-16T15:50:00.5Z' }, body: 'Not read yet.' },
      ],
      ballot: null,
    });
    const scrolled: Element[] = [];
    const original = Element.prototype.scrollIntoView;
    Element.prototype.scrollIntoView = function (this: Element) {
      scrolled.push(this);
    };
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    // Read up to between the two replies; the mark carries more precision than the posts.
    queries.setQueryData(unreadKey(), { residents: [], house: { count: 1, threads: { 'threads/checkin-2026-11-16-morning': 1 }, seen: { 'threads/checkin-2026-11-16-morning': '2026-11-16T15:45:00.123456Z' } } });
    const { container } = mount(<Threads />, queries);
    // The mentions line sits outside the scrolled list.
    const line = await screen.findByText(/Mentions of you/);
    expect(screen.getByLabelText('Threads').contains(line)).toBe(false);
    fireEvent.click(await screen.findByRole('button', { name: /Morning, 2026-11-16/ }));
    expect(await screen.findByText('Not read yet.')).toBeTruthy();
    const fresh = screen.getByRole('separator', { name: 'Unread from here' });
    // The divider sits after what was read and before what was not.
    expect(fresh.compareDocumentPosition(screen.getByText('Read before.')) & Node.DOCUMENT_POSITION_PRECEDING).toBeTruthy();
    expect(fresh.compareDocumentPosition(screen.getByText('Not read yet.')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    await waitFor(() => expect(scrolled[0]).toBe(fresh));
    // Marked read up to the newest by the clock (the witness, 2026-11-20):
    // "15:50:00.5Z" is later than "15:40:00Z" though it sorts first as text.
    await waitFor(() => expect(marked).toHaveBeenCalledWith('house', '2026-11-16T15:50:00.5Z', 'threads/checkin-2026-11-16-morning'));
    // The unread reply wears a pill; the one read before does not.
    const pills = screen.getAllByText('new');
    expect(pills).toHaveLength(1);
    expect(pills[0].closest('div')?.textContent).toContain('Not read yet.');
    // The header's close is there while it is open, and closes it.
    fireEvent.click(screen.getByRole('button', { name: 'Close “Morning, 2026-11-16”' }));
    await waitFor(() => expect(screen.queryByText('Not read yet.')).toBeNull());
    expect(container.querySelector('[role="separator"]')).toBeNull();
    Element.prototype.scrollIntoView = original;
  });

  // The witness, 2026-11-20: "a per thread indicator that says which
  // threads have unread messages".
  it('counts unread on each thread card, and says when unread sit in threads not loaded', async () => {
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'unread').mockResolvedValue({
      residents: [],
      house: { count: 3, threads: { 'threads/checkin-2026-11-16-morning': 2, 'threads/older': 1 }, seen: {} },
    });
    vi.spyOn(api, 'householdShelf').mockResolvedValue({ ...shelf, next: 50 });
    mount(<Threads />);
    expect(await screen.findByText('2 new')).toBeTruthy();
    expect(await screen.findByText('1 unread post is in earlier threads, not loaded yet.')).toBeTruthy();
  });

  // The witness, 2026-11-20: "an indicator of who's still opted in to a thread".
  it("says on each card who is in its rounds and who opted out", async () => {
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [],
      round_threads: [
        { thread: 'threads/checkin-2026-11-16-morning', round: 3, stopped: false, live: null, opted_in: ['Lily'], opted_out: ['Scarlett'], changed_at: '2026-11-16T16:00:00Z' },
      ],
    });
    mount(<Threads />);
    expect(await screen.findByText('in: Lily')).toBeTruthy();
    expect(screen.getByText('out: Scarlett')).toBeTruthy();
  });

  it('shows a resident answering a thread under it, and one in no thread at the end (seshat#90)', async () => {
    vi.spyOn(api, 'householdWorking').mockResolvedValue({
      working: [
        { resident_id: 'r1', name: 'Lily', thread: 'threads/checkin-2026-11-16-morning', since: '2026-11-16T16:00:00Z' },
        { resident_id: 'r2', name: 'Scarlett', thread: null, since: '2026-11-16T16:00:00Z' },
      ],
    });
    mount(<Threads />);
    expect(await screen.findByText('Lily is thinking…')).toBeTruthy();
    expect(screen.getByText('Scarlett is thinking…')).toBeTruthy();
  });

  it('grows the box as you write', async () => {
    mount(<Threads />);
    const box = (await screen.findByPlaceholderText('Its first words, for the whole house')) as HTMLTextAreaElement;
    fireEvent.change(box, { target: { value: 'one\ntwo\nthree' } });
    expect(box.style.height).not.toBe('');
  });

  it('posts a new thread from the composer', async () => {
    const post = vi.spyOn(api, 'householdPost').mockResolvedValue({ path: 'threads/plans' });
    vi.spyOn(api, 'householdRead').mockResolvedValue({ path: 'threads/plans', title: 'Plans', content: 'x' });
    mount(<Threads />);
    fireEvent.change(await screen.findByPlaceholderText("A new thread's title"), { target: { value: 'Plans' } });
    fireEvent.change(screen.getByPlaceholderText('Its first words, for the whole house'), { target: { value: 'For the week.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Post the thread' }));
    await waitFor(() => expect(post).toHaveBeenCalledWith({ title: 'Plans', content: 'For the week.' }));
  });

  it('shows the charter in force, its members, and votes on an open ballot', async () => {
    const vote = vi.spyOn(api, 'householdVote').mockResolvedValue({ number: 3 });
    mount(<Charter />);
    expect(await screen.findByText('We share this house.')).toBeTruthy();
    expect(screen.getByText('Rule: No posts before 07:00.')).toBeTruthy();
    const ballot = screen.getByRole('article', { name: 'Ballot #2' });
    fireEvent.click(within(ballot).getByRole('button', { name: 'Yes' }));
    await waitFor(() => expect(vote).toHaveBeenCalledWith('threads/quiet-mornings', 'yes', ''));
  });

  it('names the house once for citations, and then shows how its threads are cited', async () => {
    const name = vi.spyOn(api, 'nameHousehold').mockResolvedValue({ ...shelf, slug: 'rookery' });
    mount(<Charter />);
    const card = await screen.findByRole('region', { name: "The house's name" });
    const field = within(card).getByLabelText('Name (lowercase letters, digits and hyphens)');
    fireEvent.change(field, { target: { value: 'Rook House' } });
    expect((within(card).getByRole('button', { name: 'Name the house' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(field, { target: { value: 'rookery' } });
    fireEvent.click(within(card).getByRole('button', { name: 'Name the house' }));
    await waitFor(() => expect(name).toHaveBeenCalledWith('rookery'));
  });

  it('a named house says how its threads are cited, with nothing to change', async () => {
    vi.spyOn(api, 'householdShelf').mockResolvedValue({ ...shelf, slug: 'rookery' });
    mount(<Charter />);
    const card = await screen.findByRole('region', { name: "The house's name" });
    expect(within(card).getByText('house/rookery:thread/…')).toBeTruthy();
    expect(within(card).queryByRole('button', { name: 'Name the house' })).toBeNull();
  });

  it('proposes rules and settings together as one ballot', async () => {
    const post = vi.spyOn(api, 'householdPost').mockResolvedValue({ path: 'threads/witnesses' });
    mount(<Charter />);
    const form = await screen.findByRole('form', { name: 'Propose a change' });
    fireEvent.change(within(form).getByLabelText('Title'), { target: { value: 'Witnesses' } });
    fireEvent.click(within(form).getByRole('button', { name: '+ A rule' }));
    fireEvent.click(within(form).getByRole('button', { name: '+ A setting' }));
    fireEvent.change(within(form).getByLabelText('Rule 1'), { target: { value: 'Be kind.' } });
    fireEvent.change(within(form).getByLabelText('Setting 2'), { target: { value: 'witnesses_post' } });
    fireEvent.change(within(form).getByLabelText('Value'), { target: { value: 'false' } });
    fireEvent.change(within(form).getByLabelText('A note for the record'), { target: { value: 'the house asked' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Open the ballot (2 changes)' }));
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith({
        title: 'Witnesses',
        content: '',
        ballot: { bundle: [{ rule: 'Be kind.' }, { setting: 'witnesses_post', value: false }], term_days: 7, note: 'the house asked' },
      }),
    );
  });

  it('founds the charter with its own settings, not only its prose (gaia#50)', async () => {
    vi.spyOn(api, 'householdContract').mockResolvedValue({ ...contract, in_force: null, versions: [], ballots: [] });
    const found = vi.spyOn(api, 'householdProposeCharter').mockResolvedValue(contract);
    mount(<Charter />);
    expect(await screen.findByText('Found the charter')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('The charter'), { target: { value: 'We share this house.' } });
    fireEvent.click(screen.getByRole('button', { name: '+ A setting' }));
    fireEvent.change(screen.getByLabelText('Setting 1'), { target: { value: 'conversation' } });
    fireEvent.change(screen.getByLabelText('Value'), { target: { value: 'round_robin' } });
    fireEvent.change(screen.getByLabelText('A note for the record'), { target: { value: 'founding' } });
    fireEvent.click(screen.getByRole('button', { name: 'Propose version 1' }));
    await waitFor(() => expect(found).toHaveBeenCalledWith('We share this house.', 'founding', [{ setting: 'conversation', value: 'round_robin' }]));
  });

  it('adds each setting picked from the list to one ballot, never replacing the last (gaia#49)', async () => {
    const post = vi.spyOn(api, 'householdPost').mockResolvedValue({ path: 'threads/how-the-house-talks' });
    mount(<Charter />);
    const settings = await screen.findByRole('list', { name: 'Settings' });
    expect(within(settings).getAllByText(/round_robin/).length).toBeGreaterThan(0);
    const row = (label: string) => within(settings).getByText(label).closest('li') as HTMLElement;
    fireEvent.click(within(row('How the house talks')).getByRole('button', { name: 'Add to the ballot' }));
    fireEvent.click(within(row('Witnesses post')).getByRole('button', { name: 'Add to the ballot' }));
    expect(within(row('How the house talks')).getByRole('button', { name: 'In the ballot' })).toBeTruthy();
    const form = screen.getByRole('form', { name: 'Propose a change' });
    const values = within(form).getAllByLabelText('Value');
    fireEvent.change(values[0], { target: { value: 'round_robin' } });
    fireEvent.change(values[1], { target: { value: 'true' } });
    fireEvent.change(within(form).getByLabelText('A note for the record'), { target: { value: 'we are three' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Open the ballot (2 changes)' }));
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith({
        title: 'Change: How the house talks, Witnesses post',
        content: '',
        ballot: {
          bundle: [
            { setting: 'conversation', value: 'round_robin' },
            { setting: 'witnesses_post', value: true },
          ],
          term_days: 7,
          note: 'we are three',
        },
      }),
    );
  });

  it('keeps time as Rhythm does: the turn open, check-ins, and the zone from a list', async () => {
    const set = vi.spyOn(api, 'setHouseCheckin').mockResolvedValue({ zone: 'America/Los_Angeles', checkins: [] });
    const clock = vi.spyOn(api, 'setHouseClock').mockResolvedValue({ zone: 'Europe/London', checkins: [] });
    mount(<HouseTime />);
    expect(await screen.findByText(/Lily holds the turn/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Label'), { target: { value: 'Evening wrap' } });
    fireEvent.change(screen.getByLabelText('Time', { selector: 'input' }), { target: { value: '21:00' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add a check-in' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('evening-wrap', 'Evening wrap', '21:00'));
    const zone = screen.getByRole('combobox', { name: 'Zone' }) as HTMLSelectElement;
    expect(zone.value).toBe('America/Los_Angeles');
    fireEvent.change(zone, { target: { value: 'Europe/London' } });
    fireEvent.click(screen.getByRole('button', { name: 'Set the zone' }));
    await waitFor(() => expect(clock).toHaveBeenCalledWith('Europe/London'));
  });

  it('under round-robin threads, shows the turns open and how the last went, not the sheet', async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [
        { turn_id: '2', thread: 'threads/herons', round: 1, resident_id: 'r1', name: 'Lily', issued_at: '2026-11-16T16:00:00Z', expires_at: '2026-11-16T16:10:00Z', outcome: null, spent_at: null },
        { turn_id: '1', thread: 'threads/herons', round: 1, resident_id: 'r2', name: 'Scarlett', issued_at: '2026-11-16T15:50:00Z', expires_at: '2026-11-16T16:00:00Z', outcome: 'skipped', spent_at: '2026-11-16T15:52:00Z' },
      ],
    });
    mount(<HouseTime />);
    expect(await screen.findByText(/Lily · threads\/herons, round 1/)).toBeTruthy();
    expect(screen.getByText('skipped')).toBeTruthy();
    expect(screen.queryByText(/holds the turn/)).toBeNull();
  });

  it('says an expiry as the window closing, never as a pass, and how her wake ended after it (brain#149)', async () => {
    const turn = { thread: 'threads/herons', round: 1, resident_id: 'r1', name: 'Lily', issued_at: '2026-11-16T15:50:00Z', expires_at: '2026-11-16T16:00:00Z', spent_at: '2026-11-16T16:00:00Z' };
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [
        { ...turn, turn_id: '4', outcome: 'expired', closed_under: 'answer', kept_posted: null },
        { ...turn, turn_id: '3', outcome: 'expired', closed_under: 'none', kept_posted: null },
        { ...turn, turn_id: '2', outcome: 'expired', closed_under: null },
        { ...turn, turn_id: '1', outcome: 'skipped' },
      ],
    });
    mount(<HouseTime />);
    expect(await screen.findByText('window closed before her answer was posted; kept for her')).toBeTruthy();
    expect(screen.getByText('window closed; her wake then ended with nothing to post')).toBeTruthy();
    expect(screen.getByText('window closed, nothing posted')).toBeTruthy();
    expect(screen.getByText('skipped')).toBeTruthy();
    expect(screen.queryByText('let it pass')).toBeNull();
  });

  it('names how the house talks, shows each thread\'s state and the activity, envelopes only (seshat#92)', async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [],
      round_threads: [
        { thread: 'threads/herons', round: 2, stopped: false, live: { resident_id: 'r1', name: 'Lily', until: '2026-11-16T16:10:00Z' }, opted_out: ['Scarlett'], changed_at: '2026-11-16T16:00:00Z' },
        { thread: 'threads/tea', round: 1, stopped: true, live: null, opted_out: [], changed_at: '2026-11-16T15:00:00Z' },
      ],
    });
    const read = vi.spyOn(api, 'householdActivity').mockResolvedValue({
      activity: [
        { kind: 'wake', at: '2026-11-16T16:00:00Z', resident_id: 'r1', name: 'Lily', channel: 'turn', causes: [{ kind: 'turn', turn_id: '3', thread: 'threads/herons' }], delivered: true, read_at: null, wake_id: 'w1' },
        { kind: 'mention', at: '2026-11-16T15:59:00Z', resident_id: 'r2', name: 'Scarlett', channel: 'mention', causes: [{ kind: 'mention', by: 'Andrew', thread: 'threads/tea' }], delivered: false, read_at: null, wake_id: 'w2' },
        { kind: 'letter', at: '2026-11-16T15:58:00Z', resident_id: 'r1', name: 'Lily', number: 12, from: 'claude-code', to: 'Oneiroi chat', in_reply_to: null, read_by: [] },
      ],
    });
    mount(<HouseTime />);
    expect(await screen.findByText(/In round-robin threads/)).toBeTruthy();
    expect(screen.getByText(/threads\/herons, round 2 · opted out: Scarlett/)).toBeTruthy();
    expect(screen.getByText(/stopped: a post there starts it again/)).toBeTruthy();
    expect(await screen.findByText(/Lily woken: turn, turn 3 in threads\/herons/)).toBeTruthy();
    expect(screen.getByText('not read')).toBeTruthy();
    expect(screen.getByText(/mention banked, not woken/)).toBeTruthy();
    expect(screen.getByText(/letter #12, claude-code to Oneiroi chat/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Whose activity'), { target: { value: 'r1' } });
    await waitFor(() => expect(read).toHaveBeenCalledWith('r1'));
  });

  it("lets a witness switch the house's two pushes, under round-robin (seshat#95)", async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({ ...turns, conversation: 'round_robin', rounds: [], round_threads: [] });
    const set = vi.spyOn(api, 'setHouseholdPush').mockResolvedValue({ pushes: { round_end: false, rounds_stopped: true } });
    mount(<HouseTime />);
    const box = (await screen.findByLabelText('Push me when a round ends')) as HTMLInputElement;
    expect(box.checked).toBe(true);
    fireEvent.click(box);
    await waitFor(() => expect(set).toHaveBeenCalledWith('round_end', false));
  });

  // gaia#78, seshat#167: a turn whose wake failed says its stage and kind;
  // one its window ended before its wake failed says it failed late.
  it('says a failed wake on a turn, and a late failure after an expiry, in the turns and the activity', async () => {
    const turn = { thread: 'threads/herons', round: 1, resident_id: 'r1', name: 'Lily', issued_at: '2026-11-16T15:50:00Z', expires_at: '2026-11-16T16:00:00Z', spent_at: '2026-11-16T16:00:00Z' };
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [
        { ...turn, turn_id: '3', outcome: 'wake_failed', failure: { stage: 'undelivered', kind: 'provider_error', reason: 'the provider answered 503' } },
        { ...turn, turn_id: '2', outcome: 'wake_failed', failure: { stage: 'declined', kind: 'refused', reason: 'no' } },
        { ...turn, turn_id: '1', outcome: 'expired', closed_under: 'failed', failure: { stage: 'after_start', kind: 'timeout', reason: 'ran long' } },
      ],
    });
    vi.spyOn(api, 'householdActivity').mockResolvedValue({
      activity: [
        { kind: 'token', at: '2026-11-16T16:00:00Z', resident_id: 'r1', name: 'Lily', thread: 'threads/tea', round: 4, turn_id: '9', until: '2026-11-16T16:10:00Z', outcome: 'wake_failed', spent_at: null, failure: { stage: 'after_start', kind: 'crash', reason: 'it fell over' } },
        { kind: 'token', at: '2026-11-16T15:00:00Z', resident_id: 'r1', name: 'Lily', thread: 'threads/tea', round: 3, turn_id: '8', until: '2026-11-16T15:10:00Z', outcome: 'expired', spent_at: null, closed_under: 'failed', failure: { stage: 'undelivered', kind: 'provider_error', reason: '503' } },
      ],
    });
    mount(<HouseTime />);
    const rounds = await screen.findByRole('region', { name: 'Round-robin turns' });
    expect(await within(rounds).findByText('wake failed (undelivered: provider_error)')).toBeTruthy();
    expect(within(rounds).getByText('wake failed (declined: refused)')).toBeTruthy();
    expect(within(rounds).getByText('expired (wake failed late: after start)')).toBeTruthy();
    const activity = screen.getByRole('region', { name: 'Activity' });
    expect(await within(activity).findByText('wake failed (after start: crash)')).toBeTruthy();
    expect(within(activity).getByText('expired (wake failed late: undelivered)')).toBeTruthy();
  });

  it('says a thread stopped by failed wakes apart from silence, who is suspended, and clears a suspension (gaia#78)', async () => {
    const suspended = [{ resident_id: 'r2', name: 'Scarlett', since: '2026-11-16T15:00:00Z', clearable: true }];
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [],
      round_threads: [
        { thread: 'threads/herons', round: 2, stopped: true, live: null, opted_out: [], changed_at: '2026-11-16T16:00:00Z', stop_reason: 'wakes_failed', suspended: ['Scarlett'] },
        { thread: 'threads/tea', round: 1, stopped: true, live: null, opted_out: [], changed_at: '2026-11-16T15:00:00Z', stop_reason: 'silence', suspended: [] },
      ],
      round_suspended: [...suspended, { resident_id: 'r3', name: 'Mira', since: '2026-11-16T14:00:00Z', clearable: false }],
    });
    const fetched = vi.fn(() => Promise.resolve(new Response(JSON.stringify({ round_suspended: [] }), { status: 200 })));
    vi.stubGlobal('fetch', fetched);
    mount(<HouseTime />);
    const threads = await screen.findByRole('region', { name: 'Threads' });
    expect(within(threads).getByText('stopped: wakes failing')).toBeTruthy();
    expect(within(threads).getByText('stopped: a post there starts it again')).toBeTruthy();
    expect(within(threads).getByText(/threads\/herons, round 2 · suspended: Scarlett/)).toBeTruthy();
    expect(within(threads).getByText(/Scarlett: suspended, wakes failing since/)).toBeTruthy();
    expect(within(threads).getByText(/Mira: suspended, wakes failing since/)).toBeTruthy();
    // Only her witness clears it: one Clear, beside Scarlett.
    const clears = within(threads).getAllByRole('button', { name: /Clear/ });
    expect(clears).toHaveLength(1);
    fireEvent.click(clears[0]);
    await waitFor(() => expect(fetched).toHaveBeenCalledWith('/v1/household/rounds/suspensions/r2', expect.objectContaining({ method: 'DELETE' })));
    vi.unstubAllGlobals();
  });

  it("says on a thread's card who is suspended and that its rounds stopped for failed wakes (gaia#78)", async () => {
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [],
      round_threads: [
        { thread: 'threads/checkin-2026-11-16-morning', round: 3, stopped: true, live: null, opted_in: ['Lily', 'Scarlett'], opted_out: [], changed_at: '2026-11-16T16:00:00Z', stop_reason: 'wakes_failed', suspended: ['Lily'] },
      ],
    });
    mount(<Threads />);
    expect(await screen.findByText('stopped: wakes failing')).toBeTruthy();
    expect(screen.getByText('suspended: Lily (wakes failing)')).toBeTruthy();
    expect(screen.queryByText('rounds stopped')).toBeNull();
  });

  it("keeps 'rounds stopped' on a thread's card for a stop for silence", async () => {
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      conversation: 'round_robin',
      rounds: [],
      round_threads: [
        { thread: 'threads/checkin-2026-11-16-morning', round: 3, stopped: true, live: null, opted_in: ['Lily'], opted_out: [], changed_at: '2026-11-16T16:00:00Z', stop_reason: 'silence' },
      ],
    });
    mount(<Threads />);
    expect(await screen.findByText('rounds stopped')).toBeTruthy();
    expect(screen.queryByText(/suspended/)).toBeNull();
  });

  it("lets a witness switch the push for a resident's wakes failing, on unless set off (gaia#78)", async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({ ...turns, conversation: 'round_robin', rounds: [], round_threads: [] });
    const set = vi.spyOn(api, 'setHouseholdPush').mockResolvedValue({ pushes: { round_end: true, rounds_stopped: true, wakes_failing: false } });
    mount(<HouseTime />);
    // An older server leaves it out: it reads as on.
    const box = (await screen.findByLabelText("Push me when a resident's wakes are failing")) as HTMLInputElement;
    expect(box.checked).toBe(true);
    fireEvent.click(box);
    await waitFor(() => expect(set).toHaveBeenCalledWith('wakes_failing', false));
    await waitFor(() => expect(box.checked).toBe(false));
  });

  it('names the sheet when the house talks on it', async () => {
    mount(<HouseTime />);
    expect(await screen.findByText(/On the sign-up sheet: residents sign up when they have something to say/)).toBeTruthy();
    expect(screen.queryByText(/beat/i)).toBeNull();
  });

  it('shows the sheet: the queue in order with when each signed up, the live turn, and how each recent turn ended and what it wrote (gaia#70 to #76)', async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({
      ...turns,
      profiles: [
        { kind: 'resident', id: 'r1', name: 'Lily', profile: 'on_turn' },
        { kind: 'resident', id: 'r2', name: 'Scarlett', profile: 'self' },
        { kind: 'witness', id: 'a1', name: 'Andrew', profile: null },
      ],
      sheet: {
        fenced: false,
        queue: [{ position: 1, resident_id: 'r2', name: 'Scarlett', signed_up_at: '2026-11-16T16:01:00Z', via: 'signup' }],
        live: turns.sheet.live,
        lately: [
          { ...sheetTurn, turn_id: '3', issued_at: '2026-11-16T15:50:00Z', expires_at: '2026-11-16T15:55:00Z', ending: 'expired', ended_at: '2026-11-16T15:55:00Z', ended: 'closed by its window', writes: [{ kind: 'reply', target: 'threads/herons' }], kept: 1 },
          { ...sheetTurn, turn_id: '2', name: 'Scarlett', resident_id: 'r2', issued_at: '2026-11-16T15:40:00Z', expires_at: '2026-11-16T15:45:00Z', ending: 'skipped', ended_at: '2026-11-16T15:41:00Z', ended: 'skipped (her close, nothing written)' },
          { ...sheetTurn, turn_id: '1', issued_at: '2026-11-16T15:30:00Z', expires_at: '2026-11-16T15:35:00Z', ending: 'expired', reason: 'held', ended_at: '2026-11-16T15:31:00Z', ended: 'ended by a hold (recorded expired)' },
        ],
      },
    });
    mount(<HouseTime />);
    const sheet = await screen.findByRole('region', { name: 'The sheet' });
    expect(within(sheet).getByText(/Lily holds the turn/)).toBeTruthy();
    expect(within(sheet).getByText(/1\. Scarlett/)).toBeTruthy();
    expect(within(sheet).getAllByText(/signed up/).length).toBe(1);
    expect(within(sheet).getByText('the window closed; wrote a reply in threads/herons; one write kept for her')).toBeTruthy();
    expect(within(sheet).getByText('skipped; wrote nothing')).toBeTruthy();
    expect(within(sheet).getByText('held; wrote nothing')).toBeTruthy();
    expect(within(sheet).queryByText(/pass/)).toBeNull();
    expect(screen.queryByRole('button', { name: /a turn now/ })).toBeNull();
    const members = screen.getByRole('region', { name: 'Who is in the house' });
    expect(within(members).getByText('woken on her turn')).toBeTruthy();
    expect(within(members).getByText('wakes herself')).toBeTruthy();
  });

  it('says nobody is waiting and no turn is live on an idle sheet', async () => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue({ ...turns, sheet: { fenced: false, queue: [], live: null, lately: [] } });
    mount(<HouseTime />);
    expect(await screen.findByText('No turn is live')).toBeTruthy();
    expect(screen.getByText('Nobody is waiting.')).toBeTruthy();
  });

  it("records: the house's repository in the residents' tree", async () => {
    vi.spyOn(api, 'householdFiles').mockResolvedValue({
      kinds: [
        { kind: 'house', label: 'The house', position: 0 },
        { kind: 'thread', label: 'Threads', position: 1 },
      ],
      documents: [
        { kind: 'house', path: 'CONTRACT.md', title: 'The household contract', status: null, bytes: null, versions: 1, written_at: null, created_at: null, written_by: null, missing_at: null, note: null },
        { kind: 'thread', path: 'threads/plans', title: 'Plans', status: null, bytes: null, versions: 2, written_at: '2026-11-16T10:00:00Z', created_at: '2026-11-16T09:00:00Z', written_by: 'Lily', missing_at: null, note: null },
      ],
      unadopted: [],
    });
    vi.stubGlobal('matchMedia', (q: string) => ({ matches: false, media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
    mount(<HouseRecords path="" />);
    expect((await screen.findAllByRole('button', { name: /The house/ })).length).toBeGreaterThan(0);
    expect(screen.getAllByRole('button', { name: /Threads/ }).length).toBeGreaterThan(0);
    expect(screen.queryByRole('button', { name: /folder settings/ })).toBeNull();
    vi.unstubAllGlobals();
  });
});

// The witness, 2026-12-13: the house page's reads hung or failed and the
// page stayed empty or loading, saying nothing. A failed read is said in
// place, with Reload, and what was read before stays.
describe("the house's reads, when they fail", () => {
  const down = () => new RequestFailed(502, null);
  beforeEach(() => {
    vi.spyOn(api, 'householdTurns').mockResolvedValue(turns);
    vi.spyOn(api, 'householdWorking').mockResolvedValue({ working: [] });
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'unread').mockResolvedValue({ residents: [], house: { count: 0, threads: {}, seen: {} } });
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('says the threads could not be read, and Reload reads them again', async () => {
    const read = vi.spyOn(api, 'householdShelf').mockRejectedValueOnce(down()).mockResolvedValue(shelf);
    mount(<Threads />);
    const failed = await screen.findByRole('alert');
    expect(failed.textContent).toContain('The house could not be read: the server answered with an error (502).');
    // Never an empty house: no "No threads yet".
    expect(screen.queryByText(/No threads yet/)).toBeNull();
    fireEvent.click(within(failed).getByRole('button', { name: 'Reload' }));
    expect(await screen.findByRole('button', { name: /Morning, 2026-11-16/ })).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(2);
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull());
  });

  it('turns a read that timed out into the same failure', async () => {
    vi.spyOn(api, 'householdShelf').mockRejectedValue(new RequestTimedOut(READ_TIMEOUT_MS));
    mount(<Threads />);
    expect((await screen.findByRole('alert')).textContent).toContain('The house could not be read: the server did not answer within 20 seconds.');
    expect(screen.queryByText('Reading the house…')).toBeNull();
  });

  it('keeps the threads already shown when a later read fails, and says so', async () => {
    vi.spyOn(api, 'householdShelf').mockResolvedValueOnce(shelf).mockRejectedValue(down());
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    mount(<Threads />, queries);
    expect(await screen.findByRole('button', { name: /Morning, 2026-11-16/ })).toBeTruthy();
    await queries.refetchQueries();
    const failed = await screen.findByRole('alert');
    expect(failed.textContent).toContain('What is shown is from before.');
    expect(screen.getByRole('button', { name: /Morning, 2026-11-16/ })).toBeTruthy();
  });

  it('says unread counts are unknown rather than showing none', async () => {
    vi.spyOn(api, 'householdShelf').mockResolvedValue(shelf);
    const unread = vi.spyOn(api, 'unread').mockRejectedValueOnce(new RequestTimedOut(READ_TIMEOUT_MS)).mockResolvedValue({ residents: [], house: { count: 2, threads: { 'threads/checkin-2026-11-16-morning': 2 }, seen: {} } });
    mount(<Threads />);
    const failed = await screen.findByRole('alert');
    expect(failed.textContent).toContain('Unread counts could not be read: the server did not answer within 20 seconds.');
    fireEvent.click(within(failed).getByRole('button', { name: 'Reload' }));
    expect(await screen.findByText('2 new')).toBeTruthy();
    expect(unread).toHaveBeenCalledTimes(2);
  });

  it("says the records could not be read, and Reload reads the house's files again", async () => {
    const files = vi
      .spyOn(api, 'householdFiles')
      .mockRejectedValueOnce(new TypeError('Failed to fetch'))
      .mockResolvedValue({ kinds: [{ kind: 'thread', label: 'Threads', position: 1 }], documents: [], unadopted: [] } as unknown as LibraryIndex);
    vi.spyOn(api, 'householdShelf').mockResolvedValue(shelf);
    vi.stubGlobal('matchMedia', (q: string) => ({ matches: false, media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
    mount(<HouseRecords path="" />);
    // On a phone the tree is both the column and the page: each says it.
    const [failed] = await screen.findAllByRole('alert');
    expect(failed.textContent).toContain('The records could not be read: the server could not be reached.');
    fireEvent.click(within(failed).getByRole('button', { name: 'Reload' }));
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull());
    expect(files).toHaveBeenCalledTimes(2);
    vi.unstubAllGlobals();
  });
});
