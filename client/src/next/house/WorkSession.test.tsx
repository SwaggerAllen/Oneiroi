import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { Sessions } from '../chat/Sessions';
import { schedule, session } from '../chat/storyData';
import { LiveContext } from '../live/context';
import type { Live, SessionEvents } from '../live/live';
import { useDrafts } from '../state/drafts';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { here, startAt } from '../state/testing';
import { closedTaskSessions, firstOpenedSessions, noSessionYetSessions, otherWitnessSessions, queueApi, taskPageQuestions, taskSessions, taskThreadWithWorker, workTranscript } from './storyData';

// Task #257's client (client#43): a task's sessions in Work's Chat, the
// session view drawn as Work's other chats are, and Chat's Sessions
// opening a work session into it.

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const residents = [{ id: 'r1', name: 'Lily', slug: 'lily', state: 'awake' }] as never;

function frame(subject: Subject, children: ReactNode) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, residents, ...mocks });
  startAt(at);
  return render(frame(WORK, <WorkHome />));
}

const box = () => screen.queryByLabelText('Your message');

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("a task's sessions in Work's Chat (client#43)", () => {
  it('lists, after the task\'s thread, one entry for each resident on the task, then its worker', async () => {
    const householdTaskSessions = vi.fn((task: number) => (task === 1 ? taskSessions : { residents: [], worker: null }));
    mount('#/work/chat', { householdTaskSessions });
    const one = await screen.findByRole('region', { name: 'Task #1 threads' });
    await within(one).findByRole('button', { name: 'Lily' });
    const names = within(one).getAllByRole('button').map((b) => b.textContent);
    expect(names).toEqual(["The task's thread", 'Lily', 'Scarlett', "Lily's coder", 'lily:doc/essays/rivers.md']);
    expect(householdTaskSessions).toHaveBeenCalledWith(1);
    // Scarlett's is listed, its words private.
    expect(within(one).getByText('words private')).toBeTruthy();
    fireEvent.click(within(one).getByRole('button', { name: 'Lily' }));
    await waitFor(() => expect(here()).toEqual({ at: 'work', path: 'chat/session/1/r1' }));
  });

  it('(19) opening a resident\'s session shows her conversation and a message box saying what it is not, sending on the conversation\'s own route', async () => {
    const transcriptPage = vi.fn(async () => workTranscript);
    const submit = vi.fn(async () => ({ turn_ref: 'w-3', state: 'running' as const }));
    const householdReply = vi.fn();
    mount('#/work/chat/session/1/r1', { transcriptPage, submit, householdReply, queueTask: taskPageQuestions });
    expect(await screen.findByText(/the lake is where the river stops being one thing/)).toBeTruthy();
    expect(screen.getByText('Why does the middle section lean on the lake rather than the river?')).toBeTruthy();
    expect(transcriptPage).toHaveBeenCalledWith('r1', 'work-1-r1', 60);
    expect(screen.getByText('Talk here. Decide on the step.')).toBeTruthy();
    // The steps and questions waiting on the viewer are linked beside the line.
    const where = screen.getByLabelText('Where decisions go');
    const waiting = taskPageQuestions.questions.filter((q) => q.status === 'open' && q.answerer === 'witness:a1');
    expect(waiting.length).toBeGreaterThan(0);
    for (const q of waiting) expect(within(where).getByRole('link', { name: q.citation }).getAttribute('href')).toBe(`#/work/task/1/act/${q.citation}`);
    fireEvent.change(box() as HTMLElement, { target: { value: 'Is the lake the right turn?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(submit).toHaveBeenCalledWith('r1', 'work-1-r1', 'Is the lake the right turn?', expect.any(String)));
    // Her answer is the session's: the task's thread gets nothing from it.
    expect(householdReply).not.toHaveBeenCalled();
  });

  it('(34) a resident who has not agreed: her entry shows with no words and no box, and her transcript is never asked for', async () => {
    const transcriptPage = vi.fn(async () => workTranscript);
    mount('#/work/chat/session/1/r2', { transcriptPage });
    expect(await screen.findByText(/She has not agreed to her witness reading her work sessions/)).toBeTruthy();
    expect(screen.getByRole('heading', { name: 'Scarlett' })).toBeTruthy();
    expect(box()).toBeNull();
    expect(screen.queryByText('Talk here. Decide on the step.')).toBeNull();
    expect(transcriptPage).not.toHaveBeenCalled();
  });

  it('(34) a session the server refuses to read shows none of its words', async () => {
    mount('#/work/chat/session/1/r1', { transcriptPage: { fail: { status: 403, meaning: 'refused' } } });
    expect(await screen.findByText('Its words could not be read here.')).toBeTruthy();
    expect(screen.queryByText(/the lake is where the river stops/)).toBeNull();
  });

  it('(23) a closed task\'s session reads, with no box', async () => {
    mount('#/work/chat/session/1/r1', { householdTaskSessions: closedTaskSessions });
    expect(await screen.findByText(/the lake is where the river stops being one thing/)).toBeTruthy();
    expect(screen.getByText('The task is closed: its sessions read, and take no message.')).toBeTruthy();
    expect(box()).toBeNull();
  });

  it("(23) another witness's resident's session shows that it exists, without words or box", async () => {
    const transcriptPage = vi.fn(async () => workTranscript);
    mount('#/work/chat/session/1/r1', { householdTaskSessions: otherWitnessSessions, transcriptPage });
    expect(await screen.findByText(/Another witness looks after her/)).toBeTruthy();
    expect(box()).toBeNull();
    expect(transcriptPage).not.toHaveBeenCalled();
  });

  it("the worker's entry shows its state and its posts in the task's threads, with no box, and how to reach it", async () => {
    mount('#/work/chat/session/1/worker', {
      householdRead: (path: string) => (path === 'threads/work-task-1' ? taskThreadWithWorker : { ...taskThreadWithWorker, path, replies: [] }),
    });
    expect(await screen.findByText('The middle section moved to the lake at 1.2; the build follows the pin.')).toBeTruthy();
    expect(screen.getByText(/Lily's coder · working/)).toBeTruthy();
    expect(screen.getByText('@T1-Lily-coder')).toBeTruthy();
    // Lily's own post in the thread is hers, not the worker's.
    expect(screen.queryByText('The draft is up; the middle section is the one I am least sure of.')).toBeNull();
    expect(box()).toBeNull();
  });
});

describe('his first message opens her session (client#43, sunna/work#5)', () => {
  afterEach(() => useDrafts.setState({ drafts: {} }));

  /** The sessions read: none for Lily until the open goes through, then hers. */
  const opening = () => {
    let opened = false;
    const householdTaskSessions = vi.fn(() => (opened ? firstOpenedSessions : noSessionYetSessions));
    const householdTaskSessionOpen = vi.fn(async (_task: number, _resident: string) => {
      opened = true;
      return { key: 'work-1-r1' };
    });
    return { householdTaskSessions, householdTaskSessionOpen };
  };

  it("lists a resident with no session as having none, not as words private", async () => {
    mount('#/work/chat', { householdTaskSessions: (_task: number) => noSessionYetSessions });
    const one = await screen.findByRole('region', { name: 'Task #1 threads' });
    await within(one).findByRole('button', { name: 'Lily' });
    expect(within(one).getAllByText('no session yet')).toHaveLength(2);
    expect(within(one).queryByText('words private')).toBeNull();
  });

  it('(3.5) she has agreed and has none: "no session yet" with the box; the first send opens her session, then sends', async () => {
    const order: string[] = [];
    const { householdTaskSessions, householdTaskSessionOpen } = opening();
    const open = vi.fn(async (task: number, resident: string) => {
      order.push('open');
      return householdTaskSessionOpen(task, resident);
    });
    const submit = vi.fn(async () => {
      order.push('submit');
      return { turn_ref: 'w-1', state: 'running' as const };
    });
    const transcriptPage = vi.fn(async () => workTranscript);
    mount('#/work/chat/session/1/r1', { householdTaskSessions, householdTaskSessionOpen: open, submit, transcriptPage, queueTask: taskPageQuestions });
    expect(await screen.findByText(/No session yet/)).toBeTruthy();
    // There is no session: nothing says one exists, and no words are asked for.
    expect(screen.queryByText(/exists/)).toBeNull();
    expect(transcriptPage).not.toHaveBeenCalled();
    expect(screen.getByText('Talk here. Decide on the step.')).toBeTruthy();
    fireEvent.change(box() as HTMLElement, { target: { value: 'Shall we start on the middle section?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(submit).toHaveBeenCalledWith('r1', 'work-1-r1', 'Shall we start on the middle section?', expect.any(String)));
    expect(open).toHaveBeenCalledWith(1, 'r1');
    expect(order).toEqual(['open', 'submit']);
    // Her session is open now: its words are read, and the box is still there.
    await waitFor(() => expect(transcriptPage).toHaveBeenCalledWith('r1', 'work-1-r1', 60));
    expect((box() as HTMLTextAreaElement).value).toBe('');
  });

  it('the open goes through and the send fails: his words stay in the box, and sending again does not open again', async () => {
    // The sessions read again still answers none (it has not caught up), so only the key the open gave can carry the next send.
    const householdTaskSessions = vi.fn(() => noSessionYetSessions);
    const householdTaskSessionOpen = vi.fn(async (_task: number, _resident: string) => ({ key: 'work-1-r1' }));
    const submit = vi.fn(async (): Promise<{ turn_ref: string; state: 'running' }> => {
      throw new RequestFailed(500, null);
    });
    mount('#/work/chat/session/1/r1', { householdTaskSessions, householdTaskSessionOpen, submit, transcriptPage: workTranscript, queueTask: taskPageQuestions });
    await screen.findByText(/No session yet/);
    fireEvent.change(box() as HTMLElement, { target: { value: 'Shall we start on the middle section?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(submit).toHaveBeenCalledTimes(1));
    await screen.findByRole('status');
    expect(householdTaskSessionOpen).toHaveBeenCalledTimes(1);
    await waitFor(() => expect((box() as HTMLTextAreaElement).value).toBe('Shall we start on the middle section?'));
    // The session the open made is the one the next send goes to.
    await waitFor(() => expect((screen.getByRole('button', { name: 'Send' }) as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(submit).toHaveBeenCalledTimes(2));
    expect(submit).toHaveBeenLastCalledWith('r1', 'work-1-r1', 'Shall we start on the middle section?', expect.any(String));
    expect(householdTaskSessionOpen).toHaveBeenCalledTimes(1);
    expect((box() as HTMLTextAreaElement).value).toBe('Shall we start on the middle section?');
  });

  it('she has not agreed and has none: no box, no open, and nothing says a session exists', async () => {
    const householdTaskSessionOpen = vi.fn(async () => ({ key: 'never' }));
    mount('#/work/chat/session/1/r2', { householdTaskSessions: noSessionYetSessions, householdTaskSessionOpen });
    expect(await screen.findByText(/She has not agreed to her witness reading her work sessions/)).toBeTruthy();
    expect(screen.getByText(/No session yet/)).toBeTruthy();
    expect(screen.queryByText(/exists/)).toBeNull();
    expect(box()).toBeNull();
    expect(householdTaskSessionOpen).not.toHaveBeenCalled();
  });
});

describe('a session made private while it is open (sunna/work#3)', () => {
  /** A Live whose session channel the test drives; the rest joins nothing. */
  function fakeLive() {
    const joined: { residentId: string; key: string; on: SessionEvents }[] = [];
    const live = {
      session: (residentId: string, key: string, on: SessionEvents) => {
        joined.push({ residentId, key, on });
        return () => undefined;
      },
      house: () => () => undefined,
      workspace: () => () => undefined,
      run: () => () => undefined,
    } as unknown as Live;
    return { live, joined };
  }

  function mountLive(at: string, mocks: ApiMocks, live: Live) {
    installApi({ ...queueApi, residents, ...mocks });
    startAt(at);
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    return render(
      <QueryClientProvider client={queries}>
        <LiveContext.Provider value={live}>
          <SubjectContext.Provider value={WORK}>
            <WorkHome />
          </SubjectContext.Provider>
        </LiveContext.Provider>
      </QueryClientProvider>,
    );
  }

  const lockedSessions = {
    residents: [{ ...taskSessions.residents[0], readable: false, writable: false, locked_reason: 'opened_before_consent' as const }, taskSessions.residents[1]],
    worker: taskSessions.worker,
  };

  it('on locked: her words go at once and the entry reads again, turning locked, with no box', async () => {
    let locked = false;
    const householdTaskSessions = vi.fn(() => (locked ? lockedSessions : taskSessions));
    const transcriptPage = vi.fn(async () => workTranscript);
    const { live, joined } = fakeLive();
    mountLive('#/work/chat/session/1/r1', { householdTaskSessions, transcriptPage, queueTask: taskPageQuestions }, live);
    expect(await screen.findByText(/the lake is where the river stops being one thing/)).toBeTruthy();
    await waitFor(() => expect(joined.some((j) => j.key === 'work-1-r1')).toBe(true));
    const reads = householdTaskSessions.mock.calls.length;
    locked = true;
    joined.find((j) => j.key === 'work-1-r1')?.on.locked?.('private');
    await waitFor(() => expect(householdTaskSessions.mock.calls.length).toBeGreaterThan(reads));
    expect(await screen.findByText(/This session opened before she agreed/)).toBeTruthy();
    expect(screen.queryByText(/the lake is where the river stops being one thing/)).toBeNull();
    expect(box()).toBeNull();
  });

  it('on locked, before the entry has read again: the cached words are dropped, not kept on screen', async () => {
    let locked = false;
    const transcriptPage = vi.fn(async () => {
      if (locked) throw new RequestFailed(404, null);
      return workTranscript;
    });
    // The sessions read lags: it still answers readable.
    const { live, joined } = fakeLive();
    mountLive('#/work/chat/session/1/r1', { householdTaskSessions: (_task: number) => taskSessions, transcriptPage, queueTask: taskPageQuestions }, live);
    expect(await screen.findByText(/the lake is where the river stops being one thing/)).toBeTruthy();
    await waitFor(() => expect(joined.some((j) => j.key === 'work-1-r1')).toBe(true));
    locked = true;
    joined.find((j) => j.key === 'work-1-r1')?.on.locked?.('private');
    await waitFor(() => expect(screen.queryByText(/the lake is where the river stops being one thing/)).toBeNull());
    expect(await screen.findByText('Its words could not be read here.')).toBeTruthy();
  });
});

describe("Chat's Sessions (screen:next-chat, client#43)", () => {
  it("(23) opens a work session into its task's entry in Work's Chat", async () => {
    const now = new Date().toISOString();
    vi.spyOn(api, 'sessions').mockResolvedValue([{ ...session, key: 'work-1-r1', kind: 'work', title: 'Work · #1', turns: 2, last_turn_at: now }]);
    vi.spyOn(api, 'schedule').mockResolvedValue(schedule(false));
    render(frame(WORK, <Sessions residentId="r1" onConversation={() => {}} />));
    const row = await screen.findByRole('link', { name: /Work · #1/ });
    expect(row.getAttribute('href')).toBe('#/work/chat/session/1/r1');
  });
});
