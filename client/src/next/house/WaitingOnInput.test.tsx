import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { inputWords } from './queueText';
import { backlog, overview, triageApi, waitingOverview } from './storyData';

// Waiting on input (client#61, sunna/queue#48): Work's header counts it
// beside triage and opens the Backlog filtered to it; each card says on
// whom it waits, in the server's entries, linking where it is answered.

globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;
window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
const residents = [{ id: 'r1', name: 'Lily', slug: 'lily', state: 'awake' }] as never;

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...triageApi, residents, queue: { ...waitingOverview, labels: { bug: { meaning: 'something broken' } } }, queueBacklog: backlog, ...mocks });
  startAt(at);
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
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

describe('Waiting on input (client#61)', () => {
  it("Work's header counts what waits on input and opens the Backlog filtered to it", async () => {
    mount('#/work');
    const count = await screen.findByRole('link', { name: '3 waiting on input' });
    expect(count.getAttribute('href')).toBe('#/work?status=input');
    fireEvent.click(count);
    await waitFor(() => expect(window.location.hash).toBe('#/work?status=input'));
    expect((screen.getByRole('combobox', { name: 'Status' }) as HTMLSelectElement).value).toBe('input');
  });

  it('the filter the count sets is removable by Status any and by Clear filters', async () => {
    mount('#/work');
    fireEvent.click(await screen.findByRole('link', { name: '3 waiting on input' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work?status=input'));
    const status = screen.getByRole('combobox', { name: 'Status' }) as HTMLSelectElement;
    expect(status.value).toBe('input');
    fireEvent.change(status, { target: { value: '' } });
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
    expect((screen.getByRole('combobox', { name: 'Status' }) as HTMLSelectElement).value).toBe('');
    fireEvent.click(screen.getByRole('link', { name: '3 waiting on input' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work?status=input'));
    fireEvent.click(screen.getByRole('button', { name: 'Clear filters' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work'));
    expect(screen.queryByRole('button', { name: 'Clear filters' })).toBeNull();
  });

  it('each card says what it waits on and on whom, linking where it is answered', async () => {
    mount('#/work');
    const one = await screen.findByRole('status', { name: 'Task #1 is waiting on input' });
    expect(one.textContent).toMatch(/^Waiting on input · .+: 1\.2\/q1$/);
    expect(one.querySelector('a')?.getAttribute('href')).toBe('#/work/questions?task=1&state=open');
    const two = screen.getByRole('status', { name: 'Task #2 is waiting on input' });
    expect(two.textContent).toBe("Waiting on input · triage: #212 holds 2.1's finish");
    expect(two.querySelector('a')?.getAttribute('href')).toBe('#/work/triage');
  });

  it('every task the count holds is listed: those outside the backlog apart, in words', async () => {
    const outside = [
      { ...waitingOverview.tasks[0], number: 4, title: 'Filed spin-off', triage: 'open' },
      { ...waitingOverview.tasks[0], number: 5, title: 'Morning check-in', schedule: { key: 'am', occurrence: '2026-12-30' } },
    ] as typeof waitingOverview.tasks;
    mount('#/work?status=input', {
      queue: { ...waitingOverview, tasks: [...waitingOverview.tasks, ...outside], waiting_on_input: { count: 5, tasks: [1, 2, 3, 4, 5] } },
    });
    await screen.findByRole('link', { name: '5 waiting on input' });
    const section = await screen.findByRole('region', { name: 'Outside the backlog' });
    expect(section.textContent).toMatch(/Filed spin-off/);
    expect(section.textContent).toMatch(/in triage, not yet in the backlog/);
    expect(section.textContent).toMatch(/Morning check-in/);
    expect(section.textContent).toMatch(/opened by a schedule/);
    expect(screen.getByText('3 of 3 open tasks shown; 2 outside the backlog listed below')).toBeTruthy();
  });

  it('an empty filtered Backlog says it in words, and where the counted task is', async () => {
    const only = { ...waitingOverview.tasks[0], number: 5, title: 'Morning check-in', schedule: { key: 'am', occurrence: '2026-12-30' } } as (typeof waitingOverview.tasks)[number];
    mount('#/work?status=input', { queue: { ...waitingOverview, tasks: [only], waiting_on_input: { count: 1, tasks: [5] } } });
    expect(await screen.findByText('No open task in the backlog is waiting on input; 1 outside the backlog listed below.')).toBeTruthy();
    cleanup();
    mount('#/work?status=input', { queue: { ...overview, tasks: [], waiting_on_input: { count: 0, tasks: [] } } });
    expect(await screen.findByText('No open task is waiting on input.')).toBeTruthy();
  });

  it('a task waiting on no one says nothing, and an older server with no count shows none', async () => {
    mount('#/work', { queue: { ...overview, labels: {} } });
    await screen.findByRole('link', { name: /in triage/ });
    expect(screen.queryByRole('link', { name: /waiting on input/ })).toBeNull();
    expect(screen.queryByRole('status', { name: /is waiting on input/ })).toBeNull();
  });

  it("names the answerer by the house's names, and triage's deciders as triage", () => {
    const names = { 'witness:a1': 'Andrew' };
    expect(inputWords({ kind: 'question', act: '198.8', question: '198.8/q3', task: null, who: 'witness:a1' }, names)).toBe('Andrew: 198.8/q3');
    expect(inputWords({ kind: 'spin_off', act: null, question: null, task: 212, who: null }, names)).toBe('triage: its spin-off #212');
    expect(inputWords({ kind: 'mark', act: null, question: null, task: null, who: 'witness:a1' }, names)).toBe('Andrew: its questionable mark');
  });
});

it.each([
  [35, '?project=ui', '?project=ui&status=input'],
  [36, '/history?project=ui', '?status=input'],
  [37, '/triage?all=true', '?status=input'],
  [38, '/templates', '?status=input'],
] as const)('%i waiting on input from %s', async (n, origin, query) => {
  mount('#/work' + origin, { queue: { ...waitingOverview, projects: [{ ...overview.projects[0], slug: 'ui' }] } });
  const count = await screen.findByRole('link', { name: '3 waiting on input' });
  const before = window.history.state.idx;
  fireEvent.click(count);
  await waitFor(() => expect(window.location.hash).toBe('#/work' + query));
  expect(window.history.state.idx).toBe(before + (n === 35 ? 0 : 1));
  expect(screen.getByRole('button', { name: 'Queue' }).getAttribute('aria-current')).toBe('page');
  expect(screen.getByLabelText<HTMLSelectElement>('Status').value).toBe('input');
  expect(screen.getByLabelText<HTMLSelectElement>('Project').value).toBe(n === 35 ? 'ui' : '');
  expect(screen.queryByText(/Finished tasks have/)).toBeNull();
  if (n !== 35) {
    window.history.back();
    await waitFor(() => expect(window.location.hash).toBe('#/work' + origin));
  }
});
