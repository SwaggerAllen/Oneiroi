import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { NeedsYouEntry } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { here, startAt } from '../state/testing';
import { useShell } from '../state/store';
import { Bell, SubjectSheet } from './Overlays';
import { stoppedTwo } from '../house/storyData';

describe('the bell', () => {
  // Vitest runs without globals, so testing-library's own cleanup never arms (conventions §9).
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    useShell.setState({ overlay: null });
  });

  // The witness, 2026-11-18: no way to accept a plugin proposal from the bell.
  it('answers a plugin proposal in place: agree with a note', async () => {
    const proposal: NeedsYouEntry = {
      kind: 'plugin_proposal',
      ref: 1,
      since: '2026-11-18T19:00:00Z',
      screen: 'agreement',
      long: false, counted: true,
      about: { key: 'honcho', change: 'off', note: 'Retired.' },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([proposal]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    vi.spyOn(api, 'plugins').mockResolvedValue({
      plugins: [],
      proposals: [{ resident_id: 'r1', tier: 'first_party', answered_by: null, number: 1, key: 'honcho', change: 'off', proposed_by: 'resident', note: 'Retired.', proposed_at: '2026-11-18T19:00:00Z', agreed: null, answer_note: null, answered_at: null }],
    });
    const answer = vi.spyOn(api, 'answerPlugin').mockResolvedValue(undefined);
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );

    fireEvent.click(await screen.findByText('off honcho'));
    fireEvent.change(await screen.findByLabelText('Your note to Mira'), { target: { value: 'Agreed, cut it.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Agree' }));
    await waitFor(() => expect(answer).toHaveBeenCalledWith('r1', 1, true, 'Agreed, cut it.'));
  });

  // seshat#139: a correction's notice opens the correction read whole; what waits on her lists his proposals and notices.
  it("links a correction's notice to the correction, and lists his correction and notice waiting on her", async () => {
    const notice: NeedsYouEntry = {
      kind: 'memory_notice',
      ref: 'filing:3',
      since: '2026-12-11T10:00:00Z',
      screen: 'records',
      long: false,
      counted: true,
      about: { subject: 'notes/the-lake.md', reason: 'date' },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([notice]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([
      { kind: 'memory_proposal', ref: 7, since: '2026-12-11T11:00:00Z', screen: 'records', long: false, title: 'A correction to bookmark/12', about: {} },
      { kind: 'memory_notice', ref: 'write:2', since: '2026-12-10T08:00:00Z', screen: 'records', long: false, title: 'Your witness wrote to essays/on-attention.md', about: { path: 'essays/on-attention.md' } },
    ]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const item = (await screen.findByText('Correction 3 · notes/the-lake.md · date')).closest('a') as HTMLAnchorElement;
    expect(item.getAttribute('href')).toBe('#/r/mira/records/reports/3');
    expect(item.textContent).toContain('A correction she made');
    expect(screen.getByText('WAITING ON YOU · 1')).toBeTruthy();
    const proposal = screen.getByText('A correction to bookmark/12').closest('a') as HTMLAnchorElement;
    expect(proposal.textContent).toContain('Your correction');
    expect(proposal.getAttribute('href')).toBe('#/r/mira/records/reports');
    expect(screen.getByText('Your witness wrote to essays/on-attention.md')).toBeTruthy();
  });

  it('links each consent ask directly to the filing on the side that holds it', async () => {
    const entry = { kind: 'memory_consent', since: '2026-12-11T10:00:00Z', screen: 'records', long: false } as const;
    vi.spyOn(api, 'needsYou').mockResolvedValue([{ ...entry, ref: 'consent:3:1', counted: true, about: { filing: 3, kind: 'not_found' } }]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([{ ...entry, ref: 'consent:8:1', title: 'Consent to show the private part of memory filing #8 (correction)', about: { filing: 8, kind: 'correction' } }]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const ask = await screen.findByRole('link', { name: /She asks for your consent.*Memory report 3 · not found/ });
    expect(ask.getAttribute('href')).toBe('#/r/mira/records/reports/3');
    const waiting = await screen.findByRole('link', { name: /You asked for her consent.*memory filing #8/ });
    expect(waiting.getAttribute('href')).toBe('#/r/mira/records/reports/8');
  });

  // sunna#109 (the witness, 2026-11-26: a stopped line stalled with nothing to say so).
  it('says her line rests after a stop, links the failed task, and resumes it', async () => {
    const stopped: NeedsYouEntry = {
      kind: 'work_stopped',
      ref: '12.1',
      since: '2026-11-26T18:15:40Z',
      screen: 'queue',
      long: false, counted: true,
      about: { task: 12, act: '12.1', by: 'safe_word', words: 'Her work line rests: she stopped its run with her safe word' },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([stopped]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    const resume = vi.spyOn(api, 'resumeWork').mockResolvedValue(undefined);
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );

    expect(await screen.findByText('Her work line rests: she stopped its run with her safe word')).toBeTruthy();
    expect(screen.getByText(/Task #12/).closest('a')?.getAttribute('href')).toBe('#/work/task/12/act/12.1');
    fireEvent.click(screen.getByRole('button', { name: 'Resume her work line' }));
    await waitFor(() => expect(resume).toHaveBeenCalledWith('r1', 'resumed from the bell'));
  });

  // brain#167, sunna#165: one entry lists every run the stop paused, and its one Resume takes them all up.
  it('lists every run a stop paused, each by title and activity, with one Resume', async () => {
    vi.spyOn(api, 'needsYou').mockResolvedValue([stoppedTwo]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    const resume = vi.spyOn(api, 'resumeWork').mockResolvedValue(undefined);
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );

    const paused = await screen.findByRole('list', { name: 'Paused by the stop' });
    const runs = within(paused).getAllByRole('listitem');
    expect(runs.map((r) => [r.textContent, r.getAttribute('href')])).toEqual([
      ['Work · #1 · 1.2', '#/work/task/1/act/1.2'],
      ['Work · #2 · 2.1', '#/work/task/2/act/2.1'],
    ]);
    expect(screen.getByText(/Task #3/).closest('a')?.getAttribute('href')).toBe('#/work/task/3/act/3.1');
    // One stop so far: no list of failed runs beside the link.
    expect(screen.queryByRole('list', { name: 'Failed by the stops' })).toBeNull();
    expect(screen.getAllByRole('button', { name: /Resume/ })).toHaveLength(1);
    fireEvent.click(screen.getByRole('button', { name: 'Resume her work line' }));
    await waitFor(() => expect(resume).toHaveBeenCalledTimes(1));
  });

  // brain#167: a later stop while the line rests joins the same entry, every run the stops failed listed.
  it('lists every run the stops failed when a later stop joins the entry', async () => {
    const joined: NeedsYouEntry = {
      ...stoppedTwo,
      ref: 'work:b',
      about: { ...stoppedTwo.about, ...({ stopped: [{ task: 4, act: '4.1', title: 'Work · #4', by: 'witness' }, { task: 3, act: '3.1', title: 'Work · #3', by: 'safe_word' }] } as object) },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([joined]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const failed = await screen.findByRole('list', { name: 'Failed by the stops' });
    expect(within(failed).getAllByRole('listitem').map((r) => [r.textContent, r.getAttribute('href')])).toEqual([
      ['Work · #4 · 4.1', '#/work/task/4/act/4.1'],
      ['Work · #3 · 3.1', '#/work/task/3/act/3.1'],
    ]);
    expect(screen.getAllByRole('group', { name: 'Work · her line rests after a stop' })).toHaveLength(1);
  });

  // The witness, 2026-11-26: her succession's parts at the top, each opening its page.
  it('puts succession entries first, opening their succession page', async () => {
    const older: NeedsYouEntry = { kind: 'ask', ref: 3, since: '2026-11-01T09:00:00Z', screen: 'inbox', long: true, counted: true, about: { subject: 'A tool' } };
    const judge: NeedsYouEntry = {
      kind: 'succession_judge',
      ref: 1,
      since: '2026-11-25T09:00:00Z',
      screen: 'succession',
      long: false, counted: true,
      about: { page: 'judge', words: '4 to judge', dry_run: true },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([older, judge]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const link = (await screen.findByText('4 to judge')).closest('a') as HTMLAnchorElement;
    // It opens the step's own page, the exception to landing on the Overview (client#24).
    expect(link.getAttribute('href')).toBe('#/r/mira/succession/judge');
    expect(link.textContent).toContain('Succession · runs to judge · DRY RUN');
    // Above the older ask, though the ask has waited longer.
    const ask = screen.getByText('A tool');
    expect(link.compareDocumentPosition(ask) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  // brain#174 and the witness's answer to 50.18: a post or line on a task
  // he can act on is a notice, pushed but never counted, opening the
  // task's thread in Work's Chat.
  it('lists a task notice uncounted, opening its thread in Work\'s Chat', async () => {
    const post: NeedsYouEntry = {
      kind: 'task_post',
      ref: '9:post:threads/work-task-9#2',
      since: '2026-12-08T09:00:00Z',
      screen: 'work',
      long: false,
      counted: false,
      about: { task: 9, kind: 'post', thread: 'threads/work-task-9', reply: 2, rings: true },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([post]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const link = (await screen.findByText('#9 · a new post in its chat')).closest('a') as HTMLAnchorElement;
    expect(link.textContent).toContain('Work · new on a task');
    expect(link.getAttribute('href')).toContain('work/chat/threads/work-task-9');
    expect(link.getAttribute('href')).toContain('task=9');
    expect(screen.getByText('WAITING ON YOU · 0')).toBeTruthy();
  });

  // sunna/checkins#22: a missed check-in is a notice in the server's
  // words, uncounted, opening hers on her Time tab and the house's on the
  // house's.
  it('lists missed check-ins uncounted in their words, each opening its Time tab', async () => {
    const miss = (scope: 'house' | 'resident', what: string): NeedsYouEntry => ({
      kind: 'checkin_missed',
      ref: `${scope}:evening:2026-12-10`,
      since: '2026-12-10T19:16:00Z',
      screen: 'schedule',
      long: false,
      counted: false,
      about: { what, key: 'evening', kind: scope, rings: true },
    });
    const house = miss('house', "The house's check-in Evening at 19:00 Etc/UTC on 2026-12-10 was missed: its template could not be opened.");
    const hers = miss('resident', 'Her check-in Evening at 19:00 Etc/UTC on 2026-12-10 was missed.');
    vi.spyOn(api, 'needsYou').mockResolvedValue([house, hers]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const theirs = (await screen.findByText(house.about.what as string)).closest('a') as HTMLAnchorElement;
    expect(theirs.textContent).toContain('A check-in that was missed');
    expect(theirs.getAttribute('href')).toBe('#/house/time');
    const mine = screen.getByText(hers.about.what as string).closest('a') as HTMLAnchorElement;
    expect(mine.getAttribute('href')).toBe('#/r/mira/time');
    expect(screen.getByText('WAITING ON YOU · 0')).toBeTruthy();
  });

  // brain#161 (the witness, 2026-12-04): the house queue's steps are a
  // backlog section of their own, in the queue's order, after the rest.
  it("shows the house's backlog as its own section, in the server's order, with each place", async () => {
    const ask: NeedsYouEntry = { kind: 'ask', ref: 3, since: '2026-12-02T09:00:00Z', screen: 'inbox', long: false, counted: true, about: { subject: 'A tool' } };
    const step = (ref: string, since: string, place: string): NeedsYouEntry => ({
      kind: 'activity',
      ref,
      since,
      screen: 'queue',
      long: false, counted: true,
      section: 'backlog',
      about: { subject: `Review · Task ${ref}`, place, rings: true },
    });
    // The newer first: the backlog's order, not the time's.
    const first = step('7.2', '2026-12-03T09:00:00Z', 'backlog #1 · layer 2');
    const second = step('4.1', '2026-11-20T09:00:00Z', 'backlog #2 · layer 1');
    vi.spyOn(api, 'needsYou').mockResolvedValue([ask, first, second]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const heading = await screen.findByText("THE HOUSE'S BACKLOG · 2");
    expect(screen.getByText('WAITING ON YOU · 1')).toBeTruthy();
    const one = screen.getByText('backlog #1 · layer 2');
    const two = screen.getByText('backlog #2 · layer 1');
    expect(heading.compareDocumentPosition(one) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(one.compareDocumentPosition(two) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  // sunna#182: a merge's review into staging says why its PR is not merged yet, on the bell too.
  it("shows a merge review's gate line on its backlog entry", async () => {
    const step: NeedsYouEntry = {
      kind: 'activity',
      ref: '12.7',
      since: '2026-12-03T09:00:00Z',
      screen: 'queue',
      long: false, counted: true,
      section: 'backlog',
      about: { subject: 'Review · Task 12', place: 'backlog #1 · layer 3', rings: true, merge_gate: 'Waiting on CI: 2 pending, 0 failed.' },
    };
    vi.spyOn(api, 'needsYou').mockResolvedValue([step]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText('Waiting on CI: 2 pending, 0 failed.')).toBeTruthy();
  });

  // gaia#58 (the witness, 2026-11-19): an unread count by every workspace.
  it('shows each workspace with its unread count', async () => {
    vi.spyOn(api, 'residents').mockResolvedValue([{ id: 'r1', name: 'Mira', slug: 'mira' }] as never);
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] } as never);
    vi.spyOn(api, 'unread').mockResolvedValue({ residents: [{ id: 'r1', count: 3 }], house: { count: 2, threads: {} } });
    useShell.setState({ overlay: 'subject' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <SubjectSheet />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText(/3 unread/)).toBeTruthy();
    expect(await screen.findByText(/2 unread/)).toBeTruthy();

    // Mark read beside each (the witness, 2026-11-20): the house as a whole, a resident's chat by id.
    const marked = vi.spyOn(api, 'markRead').mockResolvedValue(undefined);
    fireEvent.click(screen.getByRole('button', { name: 'Mark the house read' }));
    await waitFor(() => expect(marked).toHaveBeenCalledWith('house', expect.any(String)));
    fireEvent.click(screen.getByRole('button', { name: 'Mark Mira read' }));
    await waitFor(() => expect(marked).toHaveBeenCalledWith('r1', expect.any(String)));
  });

  // client#21 (Andrew's brief, 2026-12-02): her succession under her row, a needs-you pill, About first; choosing her goes back to her chat.
  it('lists her succession under her, with what waits on you, and lands on the step now\'s Overview (client#24)', async () => {
    vi.spyOn(api, 'residents').mockResolvedValue([{ id: 'r1', name: 'Mira', slug: 'mira' }] as never);
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] } as never);
    vi.spyOn(api, 'unread').mockResolvedValue({ residents: [], house: null });
    const steps = [{ n: 10, key: 'encounter', name: 'Encounter and consents', page: 'encounter', kind: 'now' as const }];
    vi.spyOn(api, 'succession').mockResolvedValue({ succession: { state: 'encounter', dry_run: false, forked_at: '2026-11-23T09:01:00Z', progress: { words: 'the encounter', steps } } as never, preparation: undefined as never });
    vi.spyOn(api, 'needsYou').mockResolvedValue([{ kind: 'succession_room', about: { page: 'encounter', words: 'Her turn has run long' }, long: false, ref: 1, screen: 'succession', since: '2026-12-03T14:00:00Z' }] as NeedsYouEntry[]);
    useShell.setState({ overlay: 'subject' });
    startAt('#/r/mira/chat');
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <SubjectSheet />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const row = await screen.findByRole('button', { name: /^Succession: Step 10 · Encounter and consents, needs you, 1/ });
    expect(await screen.findByText('Needs you · 1')).toBeTruthy();
    fireEvent.click(row);
    expect(here()).toEqual({ at: 'succession', slug: 'mira', path: 'encounter/overview' });
    // Choosing her, from her succession, goes back to her chat.
    fireEvent.click(screen.getByText('Mira'));
    expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'chat', path: '' });
  });
});

// Her coder's entries (truss, screen:next-bell-settings "Her coder").
describe("the bell's entries from her coder", () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    useShell.setState({ overlay: null });
  });

  const entries = [
    { kind: 'truss_offline', ref: 'studio', since: '2026-12-13T08:00:00Z', screen: 'settings', long: false, counted: true, about: { machine: 'studio', since: '2026-12-13T07:58:00Z', held_letters: 2 } },
    { kind: 'truss_wrong_target', ref: 'w1', since: '2026-12-13T09:30:00Z', screen: 'settings', long: false, counted: true, about: { machine: 'studio', slug: 'mira', runtime: 'codex', session_key: 'codex:abc' } },
    { kind: 'secondary_limited', ref: 'codex@1', since: '2026-12-13T09:40:00Z', screen: 'settings', long: false, counted: true, about: { runtime: 'codex', step: '123.8', reset: null } },
    { kind: 'binding_ended', ref: '123.8@1', since: '2026-12-13T09:45:00Z', screen: 'queue', long: false, counted: true, about: { step: '123.8', task: 123, title: 'The build' } },
    {
      kind: 'truss_start_needed', ref: 'start-needed:r1', since: '2026-12-13T09:50:00Z', screen: 'settings', long: false, counted: true,
      about: { resident_id: 'r1', machine: 'studio', slug: 'mira', runtime: 'codex', command: 'oneiroi-codex mira', reason: 'parked', held_letters: 2 },
    },
  ] as unknown as NeedsYouEntry[];

  function bell(notices = entries) {
    vi.spyOn(api, 'needsYou').mockResolvedValue(notices);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    useShell.setState({ overlay: 'bell' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
  }

  it("opens Settings for the daemon's state: offline with letters held, and a wake on the wrong conversation", async () => {
    bell();
    const off = (await screen.findByText(/Truss daemon offline · studio/)).closest('a') as HTMLAnchorElement;
    expect(off.getAttribute('href')).toBe('#/settings/connections');
    expect(off.textContent).toContain('2 letters held');
    const wrong = screen.getByText(/A wake found the wrong conversation · studio/).closest('a') as HTMLAnchorElement;
    expect(wrong.getAttribute('href')).toBe('#/settings/connections');
    expect(wrong.textContent).toContain('Codex · mira');
  });

  it('a start needed (truss#10) is an entry of its own: the machine and the command, and Try again sends one retry and says what it came to', async () => {
    const retry = vi.spyOn(api, 'retryStartNeeded').mockResolvedValue({ result: 'parked' });
    bell();
    const entry = await screen.findByRole('group', { name: 'Start her coder: Codex' });
    expect(within(entry).getByText(/Her coder needs starting · studio/)).toBeTruthy();
    expect(within(entry).getByText('oneiroi-codex mira').tagName).toBe('CODE');
    expect(entry.textContent).toContain('Start your Codex coder: oneiroi-codex mira');
    expect(entry.textContent).toContain('2 letters held');
    // Never the wrong target's words: the one wrong-target entry in the list is the keyed wake's.
    expect(entry.textContent).not.toMatch(/wrong conversation/);
    expect(screen.getAllByText(/A wake found the wrong conversation/)).toHaveLength(1);
    fireEvent.click(within(entry).getByRole('button', { name: 'Try again' }));
    await waitFor(() => expect(retry).toHaveBeenCalledWith('r1'));
    expect(await within(entry).findByText('Still parked: the start failed again.')).toBeTruthy();
    expect(retry).toHaveBeenCalledTimes(1);
  });

  it('a start needed with no daemon registered says so and still gives the command', async () => {
    vi.spyOn(api, 'needsYou').mockResolvedValue([
      {
        kind: 'truss_start_needed', ref: 'start-needed:r1', since: '2026-12-13T09:50:00Z', screen: 'settings', long: false, counted: true,
        about: { resident_id: 'r1', machine: null, slug: 'mira', runtime: 'claude-code', command: 'oneiroi-claude-code mira', reason: 'no_daemon', held_letters: 1 },
      },
    ] as unknown as NeedsYouEntry[]);
    vi.spyOn(api, 'waitingOnHer').mockResolvedValue([]);
    vi.spyOn(api, 'pushConfig').mockRejectedValue(new Error('none'));
    const retry = vi.spyOn(api, 'retryStartNeeded').mockResolvedValue({ result: 'sent' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <Bell />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const entry = await screen.findByRole('group', { name: 'Start her coder: Claude Code' });
    expect(entry.textContent).toContain('No truss daemon is registered for her primary');
    expect(entry.textContent).toContain('Start your Claude Code coder: oneiroi-claude-code mira');
    expect(entry.textContent).toContain('1 letter held');
    fireEvent.click(within(entry).getByRole('button', { name: 'Try again' }));
    expect(await within(entry).findByText('Sent: the daemon was asked to start it.')).toBeTruthy();
    expect(retry).toHaveBeenCalledTimes(1);
  });

  it('posts Try again to the start-needed retry route', async () => {
    const fetched = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({ result: 'sent' }), { status: 200 }));
    await expect(api.retryStartNeeded('r1')).resolves.toEqual({ result: 'sent' });
    expect(fetched.mock.calls.map(([path, init]) => [path, init?.method])).toEqual([['/v1/residents/r1/truss/start-needed/retry', 'POST']]);
  });

  it("lists her coder's notices in words: a limited secondary opens Connections, an ended binding opens Work", async () => {
    bell();
    const limited = (await screen.findByRole('link', { name: 'Her coder · secondary limited' })) as HTMLAnchorElement;
    expect(limited.getAttribute('href')).toBe('#/settings/connections');
    expect(limited.textContent).toContain('Codex limit reached');
    const ended = screen.getByRole('link', { name: 'Her coder · conversation ended' }) as HTMLAnchorElement;
    expect(ended.getAttribute('href')).toBe('#/work');
    expect(ended.textContent).toContain('123.8: its bound conversation The build ended');
  });

  it.each([
    { steps: ['123.8', '123.9'], moved: 'Moved 123.8, 123.9.' },
    { steps: [], moved: 'No steps moved.' },
  ])('opens Work from one supersession notice with steps $steps', async ({ steps, moved }) => {
    bell([{
      kind: 'coder_superseded', ref: 'slot-1', since: '2026-12-13T09:45:00Z', screen: 'queue', long: false, counted: true,
      about: { old_titles: ['The first build', 'The second build'], new_title: 'The resumed build', steps },
    }]);
    const notice = await screen.findByRole('link', { name: 'Her coder · conversation superseded' });
    expect(notice.getAttribute('href')).toBe('#/work');
    expect(notice.textContent).toContain(`“The resumed build” took over from “The first build”, “The second build”. ${moved}`);
    expect(screen.getByText('WAITING ON YOU · 1')).toBeTruthy();
    fireEvent.click(notice);
    expect(useShell.getState().overlay).toBeNull();
  });
});
