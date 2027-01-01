import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueActivity, QueueCard, QueueOverview, QueueTask, ReviewEntry, ReviewHold } from '../../api/types';
import { Backlog } from './Backlog';
import { can, overview as storyOverview, resolveTaskPage, witnessTaskActions } from './storyData';
import { ActivityPage } from './TaskPage';
import { queueApi, queueKey, QueueSpaceContext } from './queueSpace';
import { reviewWords } from './queueText';
import { workHref, workPath } from './workRoutes';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// client#184 (sunna/queue#52): a backlog card carries at most one Review
// button, shown only when a review of the viewer's on it is hers to
// submit now by the server's flag, and it opens the document screen at
// that review's revision, bound to that activity: never a menu.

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
  own_page: false,
  authorizes: null,
  state: null,
  controls: null,
  hold: null,
  opens: { kind: 'document', url: null },
  submittable: true,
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

const noButton = () => {
  expect(screen.queryByRole('link', { name: /^Review / })).toBeNull();
  expect(screen.queryByRole('button', { name: /^Review/ })).toBeNull();
};

describe("client#184: a backlog card's one Review button, only for a review hers to submit now", () => {
  it('no entry: no Review button on the card', async () => {
    const read = show([]);
    await screen.findByText('Spec');
    await waitFor(() => expect(read).toHaveBeenCalled());
    noButton();
  });

  it('one submittable: one Review → opening the document at its revision bound to that activity', async () => {
    show([entry('1.2')]);
    const link = await screen.findByRole('link', { name: 'Review 1.2: the document at aaaaaaa' });
    expect(link.textContent).toBe('Review →');
    expect(link.getAttribute('href')).toBe(docHref('1.2', A));
    expect(link.getAttribute('href')).toContain('?review=1.2');
    expect(screen.getAllByText((_, el) => el?.tagName === 'SPAN' && el.textContent === '1.2 · the document @ aaaaaaa').length).toBeGreaterThan(0);
  });

  it('a click navigates to that review page', async () => {
    show([entry('1.2')]);
    const link = await screen.findByRole('link', { name: 'Review 1.2: the document at aaaaaaa' });
    fireEvent.click(link);
    await waitFor(() => expect(window.location.hash).toBe(docHref('1.2', A)));
  });

  it('one held: no button, its hold not offered as a review', async () => {
    const h: ReviewHold = { kind: 'question_open', words: 'waits on 1.2/q1', questions: ['1.2/q1'] };
    const read = show([entry('1.2', { hold: h, submittable: false })]);
    await screen.findByText('Spec');
    await waitFor(() => expect(read).toHaveBeenCalled());
    noButton();
    expect(screen.queryByText('waits on 1.2/q1')).toBeNull();
  });

  it('a future review, waiting on its layer, or waived: no button', async () => {
    const later: ReviewHold = { kind: 'layer_to_open', words: 'waits on 1.1', layer: 1 };
    const waived: ReviewHold = { kind: 'waived', words: 'waived by you' };
    const read = show([entry('1.2', { hold: later, state: later, submittable: false }), entry('1.3', { hold: waived, state: waived, submittable: false })]);
    await screen.findByText('Spec');
    await waitFor(() => expect(read).toHaveBeenCalled());
    noButton();
  });

  it('two submittable: one button, to the first in layer order, and no menu', async () => {
    show([entry('1.2'), entry('1.4', { revision: B, layer: 2 })]);
    const links = await screen.findAllByRole('link', { name: /^Review / });
    expect(links).toHaveLength(1);
    expect(links[0].getAttribute('href')).toBe(docHref('1.2', A));
    expect(screen.queryByRole('button', { name: /^Review/ })).toBeNull();
    expect(screen.queryByRole('list', { name: 'Your reviews on this task' })).toBeNull();
  });

  it('a held one first and a submittable one after: the button is the submittable one', async () => {
    const h: ReviewHold = { kind: 'blocked', words: 'blocked: moving' };
    show([entry('1.2', { hold: h, submittable: false }), entry('1.4', { revision: B })]);
    const links = await screen.findAllByRole('link', { name: /^Review / });
    expect(links.map((l) => l.getAttribute('href'))).toEqual([docHref('1.4', B)]);
  });

  it('a pull request review hers to submit: one button, to the very page its activity page\'s Review › opens, bound to that activity (client#184)', async () => {
    const pr = 'github/o/r:pr/321';
    show([entry('2.4', { artifact: pr, slot: 'pr', revision: B, readable: false, own_page: true, opens: { kind: 'pull_request', url: 'https://github.com/o/r/pull/321' } })]);
    const links = await screen.findAllByRole('link', { name: /^Review / });
    expect(links).toHaveLength(1);
    expect(links[0].getAttribute('href')).toBe(workHref(workPath.reviewIt(pr, '2.4')));
    // The activity page's target: the document screen at its artifact, bound to that activity.
    expect(links[0].getAttribute('href')).toBe(workHref(workPath.doc(pr, '2.4')));
    expect(links[0].getAttribute('href')).toContain('review=2.4');
    expect(links[0].getAttribute('href')).not.toContain('github.com');
    fireEvent.click(links[0]);
    await waitFor(() => expect(window.location.hash).toBe(workHref(workPath.doc(pr, '2.4'))));
  });

  it('an external page review hers to submit: one button, to its activity page\'s target at its own pin', async () => {
    const page = 'https://example.com/essay@abc1234';
    show([entry('2.4', { artifact: page, slot: null, revision: 'abc1234', readable: false, own_page: true, opens: { kind: 'activity', url: null } })]);
    const links = await screen.findAllByRole('link', { name: /^Review / });
    expect(links.map((l) => l.getAttribute('href'))).toEqual([workHref(workPath.reviewIt(page, '2.4'))]);
    // The activity page's target as it reads: the artifact as cited, its pin kept, bound to that activity.
    expect(links[0].getAttribute('href')).toBe(workHref(workPath.doc(page, '2.4')));
  });

  it("the card's button and the activity page's Review › land on the same page for a pull request review", async () => {
    const pr = 'github/o/r:pr/321';
    const me = storyOverview.me;
    const review = { ...resolveTaskPage.layers[0][0], act_id: '1.4', type: 'review', name: 'Review the PR', assignee: me, view: 'ready', status: 'pending', artifact: pr, action: null, awaiting_merge: false, approved_pin: null, waived_by: null } as QueueActivity;
    const decisions = [can('approve'), can('changes', { needs: ['note', 'return_to'] }), can('declined', { needs: ['note', 'return_to'] }), can('waive')];
    vi.spyOn(api, 'queueTask').mockResolvedValue({
      ...resolveTaskPage,
      layers: [[review]],
      questions: [],
      actions: { task: witnessTaskActions(), steps: { [review.act_id]: decisions }, questions: {} },
    });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <ActivityPage number={1} actId="1.4" names={{ [me]: 'you' }} overview={storyOverview} />
      </QueryClientProvider>,
    );
    fireEvent.click(await screen.findByRole('link', { name: 'Review ›' }));
    const activityTarget = window.location.hash;
    cleanup();
    window.location.hash = '';
    show([entry('1.4', { artifact: pr, slot: 'pr', revision: B, readable: false, opens: { kind: 'pull_request', url: 'https://github.com/o/r/pull/321' } })]);
    const link = await screen.findByRole('link', { name: /^Review / });
    expect(link.getAttribute('href')).toBe(activityTarget);
  });

  it('a pull request review held (no revision the platform can read): no button', async () => {
    const h: ReviewHold = { kind: 'no_revision', words: 'no revision the platform can read' };
    const read = show([entry('2.4', { artifact: 'github/o/r:pr/321', slot: 'pr', revision: null, readable: false, hold: h, opens: { kind: 'pull_request', url: 'https://github.com/o/r/pull/321' }, submittable: false })]);
    await screen.findByText('Build');
    await waitFor(() => expect(read).toHaveBeenCalled());
    noButton();
  });

  it('the button shows in a narrowed view too', async () => {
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
