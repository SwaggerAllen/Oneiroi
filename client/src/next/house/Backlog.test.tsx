import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueCard, QueueOverview, QueueTask } from '../../api/types';
import { Backlog } from './Backlog';
import { BatchControls } from './Classification';

// The witness, 2026-11-29: "everyone should get their view batched and
// ordered with the backlog ui" — the backlog narrowed by person, never
// Your move and later sections of their own.

const task = (number: number, title: string): QueueTask => ({ number, project: 'p', slug: `t${number}`, title, outcome: '', owner: 'resident:l', index_doc: '', template: null, template_version: null, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 0, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null });

const card = (taskN: number, assignee: string, view: string, layer = 0) => ({ act: `${taskN}.${layer + 1}`, task: taskN, layer, name: `Step of ${taskN}`, type: 'draft', assignee, status: 'pending', view, gated: false, artifact: null, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null }) as unknown as QueueCard;

const overview = (me: string): QueueOverview => ({
  household_id: 'h',
  me,
  paused: false,
  paused_at: null,
  parallel: null,
  members: [
    { assignee: 'witness:a', kind: 'witness', name: 'Andrew' },
    { assignee: 'resident:l', kind: 'resident', name: 'Lily' },
  ] as QueueOverview['members'],
  projects: [],
  templates: [],
  starters: [],
  tasks: [task(1, 'Spec'), task(2, 'Build'), task(3, 'Essay')],
});

const cards = [card(1, 'witness:a', 'ready'), card(2, 'coder:l', 'waiting', 1), card(2, 'witness:a', 'ready'), card(3, 'witness:a', 'ready')];

function show(me: string, whose: string) {
  vi.spyOn(api, 'queueBacklog').mockResolvedValue({
    revision: '',
    entries: [
      { kind: 'batch', number: 1, name: 'Evaluation', open: true, top: true, tasks: [1, 2] },
      { kind: 'task', number: 3, open: false, top: false },
    ],
    finished: [],
  });
  const names = { 'witness:a': 'Andrew', 'resident:l': 'Lily', [me]: 'you' };
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <Backlog overview={overview(me)} names={names} cards={cards} whose={whose} />
    </QueryClientProvider>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('the backlog for everyone', () => {
  it("narrows to a person's tasks, keeps the house's ranks, and says their move or later on each row", async () => {
    show('witness:a', 'resident:l');
    const batch = await screen.findByRole('region', { name: 'Batch 1' });
    expect(within(batch).queryByText('Spec')).toBeNull();
    expect(within(batch).getByText('Build')).toBeTruthy();
    expect(within(batch).getByText('1.2')).toBeTruthy();
    expect(within(batch).getByText("Lily's later")).toBeTruthy();
    expect(screen.queryByText('Essay')).toBeNull();
    // Narrowed, it is read: no handles, no menus, no new batch.
    expect(screen.queryByRole('button', { name: /Drag task/ })).toBeNull();
    expect(screen.queryByRole('button', { name: 'New batch' })).toBeNull();
    expect(screen.getByText(/narrowed to Lily's tasks/)).toBeTruthy();
  });

  it('shows everything to everyone, with the witness arranging, and your move on your own view', async () => {
    show('witness:a', 'all');
    expect(await screen.findByText('Essay')).toBeTruthy();
    expect(screen.getByText('Spec')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'New batch' })).toBeTruthy();
    cleanup();
    show('witness:a', 'witness:a');
    expect(await screen.findByText('Essay')).toBeTruthy();
    expect(screen.getAllByText('Your move')).toHaveLength(3);
  });
});

it('47: a stale save waits for an explicit fresh preview', async () => {
  const request = vi.spyOn(api, 'queueAction')
    .mockResolvedValueOnce({ preview: 'first', add: [], remove: [], held: [] })
    .mockRejectedValueOnce(new Error('Stale preview. Request a fresh preview.'))
    .mockResolvedValueOnce({ preview: 'second', add: [], remove: [], held: [] });
  render(
    <QueryClientProvider client={new QueryClient()}>
      <BatchControls rule="label = bug" />
    </QueryClientProvider>,
  );
  fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
  fireEvent.click(await screen.findByRole('button', { name: 'Save rule' }));
  await waitFor(() => expect(screen.queryByRole('button', { name: 'Save rule' })).toBeNull());
  expect(request).toHaveBeenCalledTimes(2);
  fireEvent.click(screen.getByRole('button', { name: 'Preview' }));
  expect(await screen.findByRole('button', { name: 'Save rule' })).toBeTruthy();
  expect(request).toHaveBeenCalledTimes(3);
});
