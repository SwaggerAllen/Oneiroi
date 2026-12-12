import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { QueueCard, QueueLaterCard, QueueWaiting } from '../../api/types';
import { installApi } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { card, question, queueApi } from './storyData';

// Work's waiting view (sunna#191, brain#174; the frozen proposal's §3.3
// and acceptance 3 and 4, in its own example states): task #50 at layer 1
// with 50.1 Lily's and active; Andrew's 50.4, 50.7, 50.10 and 50.11 later.

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const TITLE = 'Task threads under Work';

// His review at `act`, in task #50's layer `layer` (0-based).
const his = (act: string, layer: number, view: QueueCard['view']): QueueCard => ({ ...card(50, TITLE, 'witness:a1', view, layer), act, name: 'Review' });
const later = (act: string, layer: number): QueueLaterCard => ({ ...his(act, layer, 'waiting'), until: `task #50's layer ${layer} opens` });

// Acceptance 3: layer 1 open (50.1, Lily's, active); his four later.
const atLayerOne: QueueWaiting = {
  who: 'witness:a1',
  now: [],
  later: [later('50.4', 4), later('50.7', 6), later('50.10', 8), later('50.11', 9)],
  questions: [],
  ready: [],
  not_scheduled: [],
  owned: [],
};

// Acceptance 4: 50.3 approved and 50.12 finished; 50.4 ready, the rest later.
const fourReady: QueueWaiting = {
  ...atLayerOne,
  now: [his('50.4', 4, 'ready')],
  later: atLayerOne.later.filter((c) => c.act !== '50.4'),
};

function mount(waiting: () => QueueWaiting) {
  const queueWaiting = vi.fn((_who: string) => waiting());
  // His open questions come with the waiting read (sunna#197), never from a second read.
  const queueQuestions = vi.fn();
  installApi({ ...queueApi, residents: [] as never, queueWaiting, queueQuestions });
  startAt('#/work');
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={WORK}>
        <WorkHome />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  return { queueWaiting, queueQuestions, queries };
}

const mine = async () => fireEvent.click(within(await screen.findByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Mine' }));
const acts = (region: HTMLElement) => within(region).queryAllByRole('link').map((a) => a.textContent?.split(' ')[0]);

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("Work's waiting view (sunna#191)", () => {
  it('acceptance 3: at layer 1, his 50.4, 50.7, 50.10 and 50.11 are later, nothing now, none counted', async () => {
    const { queueWaiting } = mount(() => atLayerOne);
    // Everyone shows the backlog alone.
    expect(await screen.findByRole('heading', { name: 'Work' })).toBeTruthy();
    expect(screen.queryByRole('region', { name: 'Will come to me later' })).toBeNull();
    await mine();
    const later = await screen.findByRole('region', { name: 'Will come to me later' });
    expect(queueWaiting).toHaveBeenCalledWith('witness:a1');
    expect(acts(later)).toEqual(['50.4', '50.7', '50.10', '50.11']);
    // Each later row says what it waits behind, and the group carries no count.
    expect(later.textContent).toContain("after task #50's layer 4 opens");
    expect(within(later).getByRole('heading').textContent).toBe('Will come to me later');
    const now = screen.getByRole('region', { name: 'Needs my decision or action now' });
    expect(within(now).getByRole('heading').textContent).toBe('Needs my decision or action now · 0');
    expect(acts(now)).toEqual([]);
    // Under Work's four tabs, as every Work page is (client#33).
    expect(screen.getByRole('navigation', { name: 'Work' })).toBeTruthy();
  });

  it('acceptance 4: once 50.4 is ready it moves up to now, counted once, and leaves later', async () => {
    let state = atLayerOne;
    const { queries } = mount(() => state);
    await mine();
    await screen.findByRole('region', { name: 'Will come to me later' });
    state = fourReady;
    await queries.invalidateQueries();
    const now = await screen.findByRole('region', { name: 'Needs my decision or action now' });
    await vi.waitFor(() => expect(acts(now)).toEqual(['50.4']));
    expect(within(now).getByRole('heading').textContent).toBe('Needs my decision or action now · 1');
    expect(acts(screen.getByRole('region', { name: 'Will come to me later' }))).toEqual(['50.7', '50.10', '50.11']);
  });

  it("counts his open questions once, from the waiting read's questions, never from activity rows (sunna#197)", async () => {
    // An older server's question row in now is left out; the question itself comes from its own read.
    const row: QueueCard = { ...his('50.15', 4, 'ready'), type: 'question', name: 'Question', asks: '50.8' };
    const asked = question({ citation: '50.8/q1', task: 50, asks: '50.8', title: TITLE, decision: 'One room or two?' });
    const { queueQuestions } = mount(() => ({ ...fourReady, now: [...fourReady.now, row], questions: [asked] }));
    await mine();
    const now = await screen.findByRole('region', { name: 'Needs my decision or action now' });
    await vi.waitFor(() => expect(acts(now)).toEqual(['50.8/q1', '50.4']));
    expect(queueQuestions).not.toHaveBeenCalled();
    expect(within(now).getByRole('heading').textContent).toBe('Needs my decision or action now · 2');
    expect(within(now).getByRole('link', { name: '50.8/q1 One room or two?' }).getAttribute('href')).toBe('#/work/task/50/act/50.8/q1');
    expect(now.textContent).toContain('a question to answer');
  });

  it('lists a listening step under later, uncounted, saying what it listens for and its deadline (sunna#216)', async () => {
    const listening: QueueLaterCard = {
      ...his('50.5', 1, 'listening'),
      listen: { id: 'l1', started_at: '2026-12-01T09:00:00Z', deadline_at: '2026-12-02T09:00:00Z', events: [{ kind: 'research', number: 12 }] },
      until: 'research #12 arrives, or its deadline passes at 2026-12-02 09:00 UTC',
    };
    mount(() => ({ ...atLayerOne, later: [listening, ...atLayerOne.later] }));
    await mine();
    const later = await screen.findByRole('region', { name: 'Will come to me later' });
    expect(acts(later)[0]).toBe('50.5');
    expect(later.textContent).toContain('after research #12 arrives, or its deadline passes at 2026-12-02 09:00 UTC');
    expect(within(screen.getByRole('region', { name: 'Needs my decision or action now' })).getByRole('heading').textContent).toBe('Needs my decision or action now · 0');
  });

  it("names a member's groups by her name", async () => {
    mount(() => ({ ...atLayerOne, who: 'resident:r1', later: [] }));
    fireEvent.click(within(await screen.findByRole('group', { name: 'Whose work' })).getByRole('button', { name: 'Lily' }));
    expect(await screen.findByRole('region', { name: "Needs Lily's decision or action now" })).toBeTruthy();
    expect(screen.getByRole('region', { name: 'Will come to Lily later' }).textContent).toContain('Nothing later.');
  });
});
