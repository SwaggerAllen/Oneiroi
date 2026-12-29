import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueCard, QueueOverview, QueueTask, ReviewEntry, ReviewHold } from '../../api/types';
import { Backlog } from './Backlog';
import { queueApi, queueKey, QueueSpaceContext } from './queueSpace';
import { reviewWords } from './queueText';
import { workHref, workPath } from './workRoutes';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// Task #197 (client#40, sunna/queue#4): each backlog card carries the
// viewer's reviews on it, one tap from the card to the review bound to
// its activity at its revision.

const A = 'aaaaaaa0000000000000000000000000000000a1';
const B = 'bbbbbbb0000000000000000000000000000000b2';
const DOC = 'house/rook:doc/plans/week.md';

const task = (number: number, title: string): QueueTask => ({ number, project: 'p', slug: `t${number}`, title, outcome: '', owner: 'resident:l', index_doc: '', template: null, template_version: null, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 0, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null });

const overview: QueueOverview = {
  household_id: 'h',
  me: 'witness:a',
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
  tasks: [task(1, 'Spec'), task(2, 'Build')],
};

const cards = [{ act: '1.1', task: 1, layer: 0, name: 'Draft', type: 'draft', assignee: 'resident:l', status: 'pending', view: 'ready', gated: false, artifact: null, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null }] as unknown as QueueCard[];

const entry = (act: string, more: Partial<ReviewEntry> = {}): ReviewEntry => ({
  task: Number(act.split('.')[0]),
  act,
  name: 'Review',
  layer: 1,
  position: 0,
  artifact: DOC,
  slot: 'design',
  revision: A,
  readable: true,
  unreadable: null,
  authorizes: null,
  state: null,
  controls: null,
  hold: null,
  opens: { kind: 'document', url: null },
  ...more,
});

function show(entries: ReviewEntry[], whose = 'all') {
  vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: '', entries: [{ kind: 'batch', number: 1, name: null, open: true, top: true, tasks: [1, 2], rule: null, batch_kind: 'hand' }], finished: [] });
  const read = vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries });
  const names = { 'witness:a': 'you', 'resident:l': 'Lily' };
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <Backlog overview={overview} names={names} cards={cards} whose={whose} />
    </QueryClientProvider>,
  );
  return read;
}

const docHref = (act: string, revision: string) => workHref(workPath.doc(`${DOC}@${revision}`, act));

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("client#40: a backlog card opens the viewer's review in one tap", () => {
  it('no entry: no Review control on the card', async () => {
    const read = show([]);
    await screen.findByText('Spec');
    await waitFor(() => expect(read).toHaveBeenCalled());
    expect(screen.queryByRole('link', { name: /^Review / })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Review \(/ })).toBeNull();
  });

  it('one entry: Review → opens the document at its revision bound to that activity, its line naming activity and target', async () => {
    show([entry('1.2')]);
    const link = await screen.findByRole('link', { name: 'Review 1.2: the document at aaaaaaa' });
    expect(link.textContent).toBe('Review →');
    expect(link.getAttribute('href')).toBe(docHref('1.2', A));
    expect(link.getAttribute('href')).toContain('?review=1.2');
    expect(screen.getAllByText((_, el) => el?.tagName === 'SPAN' && el.textContent === '1.2 · the document @ aaaaaaa').length).toBeGreaterThan(0);
  });

  it('two entries: Review (2) ▾, a disclosure whose rows name each activity and target; Esc closes it and returns focus', async () => {
    show([entry('1.2'), entry('1.3')]);
    const toggle = await screen.findByRole('button', { name: 'Review (2) ▾' });
    expect(toggle.getAttribute('aria-expanded')).toBe('false');
    expect(screen.queryByRole('link', { name: /Review 1.2/ })).toBeNull();
    fireEvent.click(toggle);
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    const menu = screen.getByRole('list', { name: 'Your reviews on this task' });
    const rows = within(menu).getAllByRole('link');
    expect(rows.map((r) => r.getAttribute('aria-label'))).toEqual(['Review 1.2: the document at aaaaaaa', 'Review 1.3: the document at aaaaaaa']);
    // Two on one document at one head: each its own activity, never one picked for her.
    expect(rows.map((r) => r.getAttribute('href'))).toEqual([docHref('1.2', A), docHref('1.3', A)]);
    rows[1].focus();
    fireEvent.keyDown(rows[1], { key: 'Escape' });
    expect(screen.queryByRole('list', { name: 'Your reviews on this task' })).toBeNull();
    expect(document.activeElement).toBe(toggle);
  });

  it('two at different revisions: each opens its own', async () => {
    show([entry('1.2'), entry('1.4', { revision: B })]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review (2) ▾' }));
    expect(screen.getByRole('link', { name: 'Review 1.2: the document at aaaaaaa' }).getAttribute('href')).toBe(docHref('1.2', A));
    expect(screen.getByRole('link', { name: 'Review 1.4: the document at bbbbbbb' }).getAttribute('href')).toBe(docHref('1.4', B));
  });

  it("a held entry shows its hold in the server's words and still opens its document", async () => {
    const h: ReviewHold = { kind: 'layer_to_open', words: 'waits for layer 2 to open', layer: 2 };
    show([entry('1.2', { hold: h })]);
    const link = await screen.findByRole('link', { name: 'Review 1.2: the document at aaaaaaa (waits for layer 2 to open)' });
    expect(link.getAttribute('href')).toBe(docHref('1.2', A));
    expect(screen.getByText('waits for layer 2 to open')).toBeTruthy();
  });

  it('a pull request entry opens the pull request, never a document screen', async () => {
    show([entry('2.4', { artifact: 'github:pr/321', slot: 'pr', revision: B, readable: false, opens: { kind: 'pull_request', url: 'https://github.com/o/r/pull/321' } })]);
    const link = await screen.findByRole('link', { name: 'Review 2.4: PR #321 at bbbbbbb' });
    expect(link.getAttribute('href')).toBe('https://github.com/o/r/pull/321');
    expect(screen.getAllByText((_, el) => el?.tagName === 'SPAN' && el.textContent === '2.4 · PR #321 @ bbbbbbb').length).toBeGreaterThan(0);
  });

  it("a slot entry with nothing attached links the activity's page", async () => {
    show([entry('2.3', { artifact: null, slot: 'pr', revision: null, readable: false, opens: { kind: 'activity', url: null } })]);
    const link = await screen.findByRole('link', { name: 'Review 2.3: nothing attached to pr' });
    expect(link.getAttribute('href')).toBe(workHref(workPath.activity(2, '2.3')));
  });

  it('entries show in a narrowed view too', async () => {
    show([entry('1.2')], 'resident:l');
    expect(await screen.findByRole('link', { name: 'Review 1.2: the document at aaaaaaa' })).toBeTruthy();
  });

  it('a commit is never cut below seven characters', () => {
    expect(reviewWords({ act: '197.4', artifact: DOC, slot: null, revision: 'abc1234def' })).toEqual({ label: '197.4 · the document @ abc1234', name: 'Review 197.4: the document at abc1234' });
    expect(reviewWords({ act: '197.11', artifact: 'github/o/r:pr/321', slot: 'pr', revision: 'abc1234def' }).label).toBe('197.11 · PR #321 @ abc1234');
  });

  it("a succession's queue reads no entries: the route is the house's alone", async () => {
    const reviews = vi.fn();
    const space = { kind: 'succession' as const, residentId: 'r1', workspaceId: null };
    const qa = { ...queueApi(space), queueBacklog: () => Promise.resolve({ revision: '', entries: [{ kind: 'task' as const, number: 1, open: true, top: true }], finished: [] }), queueReviewEntries: reviews };
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <QueueSpaceContext.Provider value={{ space, api: qa, key: queueKey(space) }}>
          <Backlog overview={overview} names={{}} cards={cards} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>,
    );
    await screen.findByText('Spec');
    expect(reviews).not.toHaveBeenCalled();
  });
});
