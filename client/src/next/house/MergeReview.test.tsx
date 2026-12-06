import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { DocumentContext, QueueActivity, QueueCard, QueueOverview, QueueTask, QueueTaskPage } from '../../api/types';
import { Backlog } from './Backlog';
import { DocumentScreen } from './DocumentScreen';
import { isPrCitation, mergeWait, prReviewsAfter, returnTargets, wantsPr } from './queueText';
import { ActivityPage, TaskPage } from './TaskPage';

// Task #12, 2026-12-04: 12.7, the PR review, named the design document,
// was approved four times, and waited on a merge that could never come;
// the screen showed no change, and the dropdown no longer offered to
// attach the PR (sunna#139–#142).

const DOC = 'lily:design/db-access-consent.md';

const act = (act_id: string, layer: number, more: Partial<QueueActivity>): QueueActivity =>
  ({
    act_id,
    task: 12,
    layer,
    position: 0,
    name: null,
    slot: null,
    type: 'draft',
    assignee: 'witness:a',
    status: 'pending',
    view: 'waiting',
    artifact: DOC,
    destination: null,
    action: null,
    optional: false,
    throwback: null,
    imported: false,

    reason: null,
    pin: null,
    approved_pin: null,
    handed_off: false,
    awaiting_merge: false,
    result: null,
    note: null,
    ready_at: null,
    updated_at: '2026-12-04T10:00:00Z',
    gated: false,
    ...more,
  }) as QueueActivity;

const task: QueueTask = { number: 12, project: 'oneiroi', slug: 'db', title: 'db-access consent build', outcome: 'built', owner: 'witness:a', index_doc: '', template: null, template_version: null, forked: false, links: [], status: 'open', open_layer: 1, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null };

const build = (more: Partial<QueueActivity> = {}) => act('12.6', 0, { name: 'Build it', type: 'implement', assignee: 'claude-code:l', status: 'done', view: 'done', ...more });
const prReview = (more: Partial<QueueActivity> = {}) => act('12.7', 1, { name: 'PR review', type: 'review', slot: 'pr', action: 'merge', destination: 'main', throwback: '12.6', status: 'active', view: 'active', ...more });

const stuck = prReview({ awaiting_merge: true, approved_pin: 'd0c0000' });

const overview: QueueOverview = {
  household_id: 'h',
  me: 'witness:a',
  paused: false,
  paused_at: null,
  members: [
    { assignee: 'witness:a', kind: 'witness', name: 'Andrew' },
    { assignee: 'resident:l', kind: 'resident', name: 'Lily' },
  ] as QueueOverview['members'],
  projects: [],
  templates: [],
  starters: [],
  tasks: [task],
};

const names = { 'witness:a': 'you', 'resident:l': 'Lily' };

function withQueries(ui: ReactNode) {
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>{ui}</QueryClientProvider>);
}

function taskPage(layers: QueueActivity[][]) {
  vi.spyOn(api, 'queueTask').mockResolvedValue({ task, layers, waits_on: [], waiting_tasks: [], history: [], frozen: null, successors: null } as QueueTaskPage);
  return vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("a merge's review and its pull request", () => {
  it('reads a citation as the merge watch does', () => {
    expect(isPrCitation('github:pr/179')).toBe(true);
    expect(isPrCitation('https://github.com/SwaggerAllen/Oneiroi/pull/179')).toBe(true);
    expect(isPrCitation(DOC)).toBe(false);
    expect(isPrCitation('slot:pr')).toBe(false);
    expect(wantsPr(prReview())).toBe(true);
    expect(wantsPr(prReview({ artifact: 'github:pr/179' }))).toBe(false);
    expect(mergeWait(stuck)).toBe("Approved, but waiting on a merge it can't see: attach the PR");
    expect(mergeWait({ ...stuck, artifact: 'github:pr/179' })).toBe('Approved · waiting for github:pr/179 to merge');
    expect(mergeWait(prReview())).toBeNull();
    expect(prReviewsAfter([[build({ status: 'active' })], [prReview({ artifact: 'slot:pr' })]], '12.6')).toEqual(['12.7']);
  });

  it("offers Attach the PR in the activity's moves, and sends the attach", async () => {
    const move = taskPage([[build()], [prReview({ status: 'pending', view: 'ready' })]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText(/It names no pull request, so it cannot be approved yet/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'More moves' }));
    const attach = screen.getByRole('button', { name: 'Attach the PR' }) as HTMLButtonElement;
    fireEvent.change(screen.getByLabelText('The pull request (github:pr/<n> or its address)'), { target: { value: 'design/x.md' } });
    expect(attach.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('The pull request (github:pr/<n> or its address)'), { target: { value: 'github:pr/179' } });
    expect(attach.disabled).toBe(false);
    fireEvent.click(attach);
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'attach_pr', { artifact: 'github:pr/179' }));
  });

  it('shows the stuck review waiting on a merge it cannot see, with the attach right there, on the task page', async () => {
    taskPage([[build()], [stuck]]);
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    expect(await screen.findByText("Approved, but waiting on a merge it can't see: attach the PR")).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });

  it('shows an approved review waiting for its pull request to merge', async () => {
    taskPage([[build()], [{ ...stuck, artifact: 'github:pr/179' }]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText('Approved · waiting for github:pr/179 to merge')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Attach the PR' })).toBeNull();
  });

  it('says the wait in the queue list, with the attach on the row', async () => {
    vi.spyOn(api, 'queueBacklog').mockResolvedValue({ entries: [{ kind: 'task', number: 12, open: true, top: true }], finished: [] });
    const card = { ...stuck, act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], line: null } as unknown as QueueCard;
    withQueries(<Backlog overview={overview} names={names} cards={[card]} />);
    expect(await screen.findByText(/PR review · you · Approved, but waiting on a merge it can't see: attach the PR/)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });

  it("asks the build's finish for its pull request, and sends it as the result", async () => {
    const move = taskPage([[build({ status: 'active', view: 'active' })], [prReview({ artifact: 'slot:pr', status: 'pending', view: 'waiting' })]]);
    withQueries(<ActivityPage number={12} actId="12.6" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.change(screen.getByLabelText('Its pull request, for 12.7 (github:pr/<n> or its address)'), { target: { value: 'github:pr/179' } });
    expect(screen.getByText('Finishing attaches github:pr/179 to 12.7.')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Finish' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.6', 'finish', { note: undefined, result: 'github:pr/179' }));
  });
});

describe('a refusal and where it goes (sunna#142)', () => {
  const card = (more: Partial<QueueCard>) => ({ ...prReview({ status: 'pending', view: 'ready' }), act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], artifact: 'house/rook:doc/plans/week.md', action: null, ...more }) as unknown as QueueCard;

  function screenFor(review: QueueCard, layers: QueueActivity[][]) {
    vi.spyOn(api, 'documentContext').mockResolvedValue({ citation: 'house/rook:doc/plans/week.md', resident_id: null, mine: null, house: null, tasks: [], review, revision: 'abc1234' } as DocumentContext);
    vi.spyOn(api, 'queue').mockRejectedValue(new Error('no queue'));
    vi.spyOn(api, 'householdRead').mockResolvedValue({ path: 'plans/week.md', title: 'Week', content: 'Plans.' } as never);
    const move = taskPage(layers);
    withQueries(<DocumentScreen citation="house/rook:doc/plans/week.md" onBack={() => undefined} />);
    return move;
  }

  it('goes back to the throwback, naming none', async () => {
    const move = screenFor(card({ throwback: '12.6' }), [[build()], [prReview()]]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Not this.' } });
    expect(screen.queryByLabelText('A refusal goes back to')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Decline' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'declined', note: 'Not this.', pin: 'abc1234', return_to: undefined }));
  });

  it('without one, picks the nearest earlier activity that is not a review, and sends it', async () => {
    const layers = [[act('12.5', 0, { type: 'draft', name: 'Draft' })], [build({ layer: 1 })], [act('12.8', 2, { type: 'review', name: 'Peer review' })], [prReview({ layer: 3 })]];
    expect(returnTargets(layers, '12.7', null).initial).toBe('12.6');
    const move = screenFor(card({ throwback: null }), layers);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    const picker = (await screen.findByLabelText('A refusal goes back to')) as HTMLSelectElement;
    await waitFor(() => expect(picker.value).toBe('12.6'));
    fireEvent.change(picker, { target: { value: '12.5' } });
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Start over.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Ask for changes' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'changes', note: 'Start over.', pin: 'abc1234', return_to: '12.5' }));
  });

  it('never sends a refusal with nowhere to go', async () => {
    const move = screenFor(card({ throwback: null }), [[prReview({ layer: 0 })]]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'No.' } });
    expect(await screen.findByText(/Nothing comes before it in the task, so it cannot be sent back/)).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Decline' }) as HTMLButtonElement).disabled).toBe(true);
    expect((screen.getByRole('button', { name: 'Ask for changes' }) as HTMLButtonElement).disabled).toBe(true);
    expect(move).not.toHaveBeenCalled();
  });

  it("refuses to approve a merge's review naming no pull request, and offers the attach", async () => {
    screenFor(card({ throwback: '12.6', action: 'merge', artifact: DOC }), [[build()], [prReview()]]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Ship.' } });
    expect(screen.getByText(/It names no pull request, so it cannot be approved yet: attach the PR first/)).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Approve' }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });
});
