import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { Sessions } from '../chat/Sessions';
import { schedule, session } from '../chat/storyData';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { here, startAt } from '../state/testing';
import { closedTaskSessions, otherWitnessSessions, queueApi, taskPageQuestions, taskSessions, taskThreadWithWorker, workTranscript } from './storyData';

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
    const householdTaskSessions = vi.fn((_household: string, task: number) => (task === 1 ? taskSessions : { residents: [], worker: null }));
    mount('#/work/chat', { householdTaskSessions });
    const one = await screen.findByRole('region', { name: 'Task #1 threads' });
    await within(one).findByRole('button', { name: 'Lily' });
    const names = within(one).getAllByRole('button').map((b) => b.textContent);
    expect(names).toEqual(["The task's thread", 'Lily', 'Scarlett', "Lily's coder", 'lily:doc/essays/rivers.md']);
    expect(householdTaskSessions).toHaveBeenCalledWith('h1', 1);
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
