import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, render, screen, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueCard, QueueOverview, QueueTask, QueueWaitBanner } from '../../api/types';
import { Backlog } from './Backlog';
import { mayStopWaiting, WaitBanner } from './WaitBanner';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// client#90: a task's waits show on its card and pages, in the server's
// words, in every state of its open step, apart from a stuck step, and
// never offering cancel.

const banner = (over: Partial<QueueWaitBanner> = {}): QueueWaitBanner => ({
  state: 'unstarted',
  words: 'Blocked by #5. Unstarted steps wait.',
  waits: [{ number: 5, title: 'Five', spin_off: false }],
  steps: [],
  stuck: [],
  ...over,
});

const task = (number: number, blocked: QueueWaitBanner | null): QueueTask =>
  ({ number, project: 'p', slug: `t${number}`, title: `Task ${number}`, outcome: '', owner: 'resident:l', index_doc: '', template: null, template_version: null, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 0, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null, blocked }) as QueueTask;

const card = (taskN: number, assignee: string, view: string) =>
  ({ act: `${taskN}.1`, task: taskN, layer: 0, name: `Step of ${taskN}`, type: 'draft', assignee, status: view === 'ready' ? 'pending' : view, view, gated: false, artifact: null, destination: null, action: null, optional: false, throwback: null, task_waits: view === 'ready' ? [{ number: 5, title: 'Five' }] : [], explanation: null, taken_at: null, reason: view === 'blocked' ? 'no key' : null, pin: null, approved_pin: null }) as unknown as QueueCard;

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('WaitBanner (client#90)', () => {
  it('draws nothing for a task that waits on none', () => {
    const { container } = render(<WaitBanner task={task(1, null)} />);
    expect(container.textContent).toBe('');
  });

  it("shows the server's words as they are, each wait linked, a spin-off named as one", () => {
    const words = 'Blocked by #5, its spin-off #6. Draft keeps going; what follows it waits until #5, its spin-off #6 clears. Nothing was cancelled.';
    render(<WaitBanner task={task(1, banner({ state: 'started', words, steps: ['1.1'], waits: [{ number: 5, title: 'Five', spin_off: false }, { number: 6, title: 'Six', spin_off: true }] }))} />);
    const b = screen.getByRole('status', { name: 'Task #1 is blocked' });
    expect(b.textContent).toContain(words);
    expect(within(b).getByRole('link', { name: '#5 Five' }).getAttribute('href')).toContain('task/5');
    expect(within(b).getByRole('link', { name: 'its spin-off #6 Six' }).getAttribute('href')).toContain('task/6');
  });

  it('shows a stuck step beside the banner, apart, never merged into it', () => {
    render(<WaitBanner task={task(1, banner({ stuck: [{ act: '1.1', words: 'Stuck: no key (1.1)' }] }))} />);
    const b = screen.getByRole('status', { name: 'Task #1 is blocked' });
    expect(b.textContent).not.toContain('Stuck');
    expect(screen.getByLabelText('1.1 is stuck').textContent).toBe('Stuck: no key (1.1)');
  });

  it('links Stop waiting… to the task page for whoever may remove the wait, and for no one else', () => {
    const t = task(1, banner());
    expect(mayStopWaiting(t, 'resident:l')).toBe(true);
    expect(mayStopWaiting(t, 'witness:w')).toBe(true);
    expect(mayStopWaiting(t, 'resident:other')).toBe(false);
    expect(mayStopWaiting({ ...t, status: 'complete' } as QueueTask, 'witness:w')).toBe(false);
    render(<WaitBanner task={t} stopWaiting />);
    expect(screen.getByRole('link', { name: 'Stop waiting…' }).getAttribute('href')).toContain('task/1');
    cleanup();
    render(<WaitBanner task={t} />);
    expect(screen.queryByRole('link', { name: 'Stop waiting…' })).toBeNull();
  });

  it('never offers cancel', () => {
    render(<WaitBanner task={task(1, banner({ state: 'close_held', words: 'Blocked by #5. Review is finished; it takes effect when #5 clears.' }))} />);
    expect(screen.queryByRole('button')).toBeNull();
    expect(screen.queryByText(/cancel/i)).toBeNull();
  });
});

describe("the Backlog card's banner (client#90)", () => {
  const overview = (me: string, tasks: QueueTask[]): QueueOverview =>
    ({ household_id: 'h', me, paused: false, paused_at: null, parallel: null, members: [{ assignee: 'witness:a', kind: 'witness', name: 'Andrew' }, { assignee: 'resident:l', kind: 'resident', name: 'Lily' }], projects: [], templates: [], starters: [], tasks }) as unknown as QueueOverview;

  function show(views: string[], whose: string) {
    const tasks = views.map((_, i) => task(i + 1, banner({ words: `Blocked by #5. (${views[i]})` })));
    vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: '', entries: [{ kind: 'batch', number: 1, name: 'B', open: true, top: true, tasks: tasks.map((t) => t.number), rule: null, batch_kind: 'hand' }], finished: [] } as never);
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <Backlog overview={overview('witness:a', tasks)} names={{ 'witness:a': 'you', 'resident:l': 'Lily' }} cards={views.map((v, i) => card(i + 1, 'witness:a', v))} whose={whose} project="" />
      </QueryClientProvider>,
    );
  }

  it('shows on the card in every state of its open step, under the title, in every narrowed view', async () => {
    const views = ['ready', 'active', 'listening', 'blocked', 'failed', 'waiting'];
    for (const whose of ['all', 'witness:a']) {
      show(views, whose);
      for (const [i, v] of views.entries()) expect((await screen.findByRole('status', { name: `Task #${i + 1} is blocked` })).textContent).toContain(`(${v})`);
      cleanup();
    }
  });

  it("reads a step the wait offers to no one as waiting on the task, on its card line (client#91)", async () => {
    show(['ready'], 'all');
    expect(await screen.findByText(/waits on task #5/)).toBeTruthy();
  });
});
