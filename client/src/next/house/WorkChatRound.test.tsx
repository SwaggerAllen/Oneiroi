import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { RequestFailed } from '../../api/client';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { overview, queueApi, taskThreadRound } from './storyData';

// The round in a task's thread (seshat/turns#2): a line over the composer
// while one runs, and the witness's stop.

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const residents = [{ id: 'r1', name: 'Lily', slug: 'lily', state: 'awake' }] as never;

function mount(mocks: ApiMocks = {}) {
  installApi({ ...queueApi, residents, ...mocks });
  startAt('#/work/chat/threads/work-task-1');
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={WORK}>
        <WorkHome />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("the round in a task's thread (seshat/turns#2)", () => {
  it('shows the witness the round running there, and Stop the round sends the stop for this thread', async () => {
    const householdTaskRounds = vi.fn(() => taskThreadRound);
    const householdTaskRoundStop = vi.fn(() => ({ ok: true as const }));
    mount({ householdTaskRounds, householdTaskRoundStop });
    const line = await screen.findByRole('group', { name: 'The round' });
    expect(within(line).getByText('A round is running (pass 2).')).toBeTruthy();
    expect(householdTaskRounds).toHaveBeenCalledWith(1);
    fireEvent.click(within(line).getByRole('button', { name: 'Stop the round' }));
    await waitFor(() => expect(householdTaskRoundStop).toHaveBeenCalledWith(1, 'threads/work-task-1'));
    // Stopped, the rounds are read again.
    await waitFor(() => expect(householdTaskRounds.mock.calls.length).toBeGreaterThan(1));
  });

  it('shows nothing when no round runs in this thread', async () => {
    const householdTaskRounds = vi.fn(() => ({ rounds: [{ ...taskThreadRound.rounds[0], thread: 'threads/work-doc-1-week' }] }));
    mount({ householdTaskRounds });
    await waitFor(() => expect(householdTaskRounds).toHaveBeenCalled());
    await screen.findByLabelText('Your reply');
    expect(screen.queryByRole('group', { name: 'The round' })).toBeNull();
  });

  it('a stop refused as no round running reads the rounds again and says nothing', async () => {
    const householdTaskRounds = vi.fn(() => taskThreadRound);
    const householdTaskRoundStop = vi.fn(() => Promise.reject(new RequestFailed(422, { kind: 'sunna_task_round_none', meaning: 'no round runs in threads/work-task-1 on task #1', request_id: 't' })));
    mount({ householdTaskRounds, householdTaskRoundStop });
    const line = await screen.findByRole('group', { name: 'The round' });
    fireEvent.click(within(line).getByRole('button', { name: 'Stop the round' }));
    await waitFor(() => expect(householdTaskRounds.mock.calls.length).toBeGreaterThan(1));
    expect(householdTaskRoundStop).toHaveBeenCalledWith(1, 'threads/work-task-1');
    expect(screen.queryByText(/no round runs/)).toBeNull();
  });

  it('shows a resident no round line and never asks for the rounds', async () => {
    const householdTaskRounds = vi.fn(() => taskThreadRound);
    mount({ queue: { ...overview, me: 'resident:r1' }, householdTaskRounds });
    await screen.findByLabelText('Your reply');
    expect(screen.queryByRole('group', { name: 'The round' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Stop the round' })).toBeNull();
    expect(householdTaskRounds).not.toHaveBeenCalled();
  });
});
