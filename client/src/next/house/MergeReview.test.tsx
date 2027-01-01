import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { DocumentContext, QueueAction, QueueActivity, QueueCard, QueueOverview, QueueQuestion, QueueTask, QueueTaskPage } from '../../api/types';
import { Backlog } from './Backlog';
import { DocumentScreen } from './DocumentScreen';
import { isPrCitation, mergeWait, prReviewsAfter, prStored, returnTargets, wantsPr } from './queueText';
import { can, cannot, closeWaits, question } from './storyData';
import { TaskThread } from './TaskThread';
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

const task: QueueTask = { number: 12, project: 'oneiroi', slug: 'db', title: 'db-access consent build', outcome: 'built', owner: 'witness:a', index_doc: '', template: null, template_version: null, resolve_conflicts: false, bounces: 0, escalated: false, forked: false, links: [], status: 'open', open_layer: 1, opened_by: '', opened_at: '', completed_at: null, archived_at: null, note: null, closed: null, source_task: null, source_act: null, schedule: null, timing: null };

const build = (more: Partial<QueueActivity> = {}) => act('12.6', 0, { name: 'Build it', type: 'implement', assignee: 'coder:l', status: 'done', view: 'done', ...more });
const prReview = (more: Partial<QueueActivity> = {}) => act('12.7', 1, { name: 'PR review', type: 'review', slot: 'pr', action: 'merge', destination: 'main', throwback: '12.6', status: 'active', view: 'active', ...more });

const stuck = prReview({ awaiting_merge: true, approved_pin: 'd0c0000' });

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
  tasks: [task],
};

const names = { 'witness:a': 'you', 'resident:l': 'Lily' };

function withQueries(ui: ReactNode) {
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>{ui}</QueryClientProvider>);
}

/** The task's page as Andrew reads it, with his list (sunna/queue#22): each step's actions, and the task's. */
function taskPage(layers: QueueActivity[][], waivers: string[] = [], questions: QueueQuestion[] = [], steps: Record<string, QueueAction[]> = {}, own: QueueAction[] = []) {
  vi.spyOn(api, 'queueTask').mockResolvedValue({ task, layers, waits_on: [], waiting_tasks: [], history: [], frozen: null, successors: null, waivers, resets: [], merge: null, counts: { chat_unread: 0, open_questions: 0 }, questions, thread: 'threads/work-task-1', actions: { task: own, steps, questions: {} }, gates: null } as QueueTaskPage);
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
    // All three spellings (sunna#212), read through the grammar (apsu#63).
    expect(isPrCitation('github/SwaggerAllen/Oneiroi:pr/179')).toBe(true);
    expect(isPrCitation('github/SwaggerAllen/Oneiroi:pr/x')).toBe(false);
    expect(isPrCitation('github/SwaggerAllen/Oneiroi:file/lib/a.ex@abcdef0')).toBe(false);
    expect(isPrCitation('github:pr/179@abcdef0')).toBe(false);
    expect(isPrCitation('https://github.com/SwaggerAllen/Oneiroi/pull/179/files')).toBe(false);
    expect(prStored('https://github.com/SwaggerAllen/Oneiroi/pull/179')).toBe('github/SwaggerAllen/Oneiroi:pr/179');
    expect(prStored('github/SwaggerAllen/Oneiroi:pr/179')).toBe('github/SwaggerAllen/Oneiroi:pr/179');
    expect(prStored('github:pr/179')).toBeNull();
    expect(prStored(DOC)).toBeNull();
    expect(wantsPr(prReview())).toBe(true);
    expect(wantsPr(prReview({ artifact: 'github:pr/179' }))).toBe(false);
    expect(mergeWait(stuck)).toBe("Approved, but waiting on a merge it can't see: attach the PR");
    expect(mergeWait({ ...stuck, artifact: 'github:pr/179' })).toBe('Approved · waiting for github:pr/179 to merge');
    expect(mergeWait(prReview())).toBeNull();
    expect(prReviewsAfter([[build({ status: 'active' })], [prReview({ artifact: 'slot:pr' })]], '12.6')).toEqual(['12.7']);
  });

  it("offers Attach the PR in the activity's moves, as the list gives it, and sends the attach", async () => {
    const move = taskPage([[build()], [prReview({ status: 'pending', view: 'ready' })]], [], [], { '12.7': [can('block'), can('attach_pr')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText(/It names no pull request, so it cannot be approved yet/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Attach PR' }));
    const attach = screen.getByRole('button', { name: 'Attach the PR' }) as HTMLButtonElement;
    fireEvent.change(screen.getByLabelText('The pull request (github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>)'), { target: { value: 'design/x.md' } });
    expect(attach.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('The pull request (github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>)'), { target: { value: 'github:pr/179' } });
    expect(attach.disabled).toBe(false);
    fireEvent.click(attach);
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'attach_pr', { artifact: 'github:pr/179' }));
  });

  it('takes the full form and the address, showing the full form it is stored as (sunna#212)', async () => {
    const move = taskPage([[build()], [prReview({ status: 'pending', view: 'ready' })]], [], [], { '12.7': [can('attach_pr')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Attach PR' }));
    const field = screen.getByLabelText('The pull request (github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>)');
    fireEvent.change(field, { target: { value: 'github:pr/179' } });
    expect(screen.getByText("Stored in its full form, github/<owner>/<repo>:pr/<n>, with the platform's repository.")).toBeTruthy();
    fireEvent.change(field, { target: { value: 'https://github.com/SwaggerAllen/Oneiroi/pull/179' } });
    expect(screen.getByText('Stored as github/SwaggerAllen/Oneiroi:pr/179.')).toBeTruthy();
    fireEvent.change(field, { target: { value: 'github/SwaggerAllen/Oneiroi:pr/179' } });
    const attach = screen.getByRole('button', { name: 'Attach the PR' }) as HTMLButtonElement;
    expect(attach.disabled).toBe(false);
    fireEvent.click(attach);
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'attach_pr', { artifact: 'github/SwaggerAllen/Oneiroi:pr/179' }));
  });

  it('shows the stuck review waiting on a merge it cannot see, with the attach in its moves, on the task page', async () => {
    taskPage([[build()], [stuck]], [], [], { '12.7': [can('attach_pr')] });
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    expect(await screen.findByText("Approved, but waiting on a merge it can't see: attach the PR")).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Attach PR' }));
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });

  it('shows an approved review waiting for its pull request to merge', async () => {
    taskPage([[build()], [{ ...stuck, artifact: 'github:pr/179' }]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText('Approved · waiting for github:pr/179 to merge')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Attach the PR' })).toBeNull();
  });

  it('says the wait in the queue list, with the attach on the row', async () => {
    vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: "", entries: [{ kind: 'task', number: 12, open: true, top: true }], finished: [] });
    const card = { ...stuck, act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], line: null } as unknown as QueueCard;
    withQueries(<Backlog overview={overview} names={names} cards={[card]} />);
    expect(await screen.findByText(/PR review · you · Approved, but waiting on a merge it can't see: attach the PR/)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });

  it("asks the build's finish for its pull request, and sends it as the result", async () => {
    const move = taskPage([[build({ status: 'active', view: 'active' })], [prReview({ artifact: 'slot:pr', status: 'pending', view: 'waiting' })]], [], [], { '12.6': [can('block'), can('finish')] });
    withQueries(<ActivityPage number={12} actId="12.6" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Finish…' }));
    fireEvent.change(screen.getByLabelText('Its pull request, for 12.7 (github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>)'), { target: { value: 'github:pr/179' } });
    expect(screen.getByText('Finishing attaches github:pr/179 to 12.7.')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Finish' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.6', 'finish', { note: undefined, result: 'github:pr/179' }));
  });
});

describe('a refusal and where it goes (sunna#142)', () => {
  const card = (more: Partial<QueueCard>) => ({ ...prReview({ status: 'pending', view: 'ready' }), act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], artifact: 'house/rook:doc/plans/week.md', action: null, ...more }) as unknown as QueueCard;

  const decisions = [can('approve'), can('waive'), can('changes'), can('declined')];
  function screenFor(review: QueueCard, layers: QueueActivity[][], reviewActions: QueueAction[] = decisions) {
    vi.spyOn(api, 'documentContext').mockResolvedValue({ citation: 'house/rook:doc/plans/week.md', resident_id: null, mine: null, house: null, tasks: [], threads: [], review, revision: 'abc1234', merge: null, review_actions: reviewActions, binding: null, returns: null } as DocumentContext);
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

  it('never sends a refusal the list holds, saying why in its words', async () => {
    const NOWHERE = '12.7 has nothing before it to send the work back to.';
    const move = screenFor(card({ throwback: null }), [[prReview({ layer: 0 })]], [can('approve'), can('waive'), cannot('changes', NOWHERE), cannot('declined', NOWHERE)]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'No.' } });
    expect(await screen.findByText(NOWHERE)).toBeTruthy();
    for (const name of ['Decline', 'Ask for changes']) {
      const b = screen.getByRole('button', { name });
      expect(b.getAttribute('aria-disabled')).toBe('true');
      fireEvent.click(b);
    }
    expect(move).not.toHaveBeenCalled();
  });

  it("holds the approval of a merge's review naming no pull request as the list says, and offers the attach", async () => {
    screenFor(card({ throwback: '12.6', action: 'merge', artifact: DOC }), [[build()], [prReview()]], [cannot('approve', '12.7 names no pull request: attach the PR first.'), can('changes'), can('declined'), can('attach_pr')]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Ship.' } });
    expect(screen.getByText(/It names no pull request, so it cannot be approved yet/)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Approve' }).getAttribute('aria-disabled')).toBe('true');
    expect(screen.getByText('12.7 names no pull request: attach the PR first.')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
  });
});

describe('a review waived, never approved (sunna#180–#182)', () => {
  const card = (more: Partial<QueueCard>) => ({ ...prReview({ status: 'pending', view: 'ready' }), act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], artifact: 'house/rook:doc/plans/week.md', action: null, throwback: '12.6', ...more }) as unknown as QueueCard;

  function screenFor(review: QueueCard, questions: QueueQuestion[] = [], reviewActions: QueueAction[] = [can('approve'), can('waive'), can('changes'), can('declined')]) {
    vi.spyOn(api, 'documentContext').mockResolvedValue({ citation: 'house/rook:doc/plans/week.md', resident_id: null, mine: null, house: null, tasks: [], threads: [], review, revision: 'abc1234', merge: null, review_actions: reviewActions, binding: null, returns: null } as DocumentContext);
    vi.spyOn(api, 'queue').mockRejectedValue(new Error('no queue'));
    vi.spyOn(api, 'householdRead').mockResolvedValue({ path: 'plans/week.md', title: 'Week', content: 'Plans.' } as never);
    const move = taskPage([[build()], [prReview()]], [], questions);
    withQueries(<DocumentScreen citation="house/rook:doc/plans/week.md" onBack={() => undefined} />);
    return move;
  }

  it('Waive sends outcome waived, with no note needed and no pin, always with the later reviews (sunna#184)', async () => {
    const move = screenFor(card({}));
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(screen.queryByLabelText('and waive my later reviews on this task')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Waive' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'waived', note: '', waive_rest: true }));
  });

  it('holds every decision while a question of its own is open, as the list names it (sunna#197)', async () => {
    const HELD = closeWaits('12.7', '12.7/q1', 'Lily');
    screenFor(card({}), [question({ citation: '12.7/q1', task: 12, asks: '12.7', answerer: 'resident:l' }), question({ citation: '12.6/q1', task: 12, asks: '12.6' })], ['approve', 'waive', 'changes', 'declined'].map((x) => cannot(x, HELD)));
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    const reason = await screen.findByText(HELD);
    expect(screen.queryByText(/12\.6\/q1/)).toBeNull();
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Good.' } });
    for (const name of ['Approve', 'Waive', 'Ask for changes', 'Decline']) {
      const b = screen.getByRole('button', { name });
      expect(b.getAttribute('aria-disabled')).toBe('true');
      expect(b.getAttribute('aria-describedby')).toBe(reason.id);
    }
  });

  it('Approve waives nothing else', async () => {
    const move = screenFor(card({}));
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Good.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'approved', note: 'Good.', pin: 'abc1234', return_to: undefined }));
  });

  it('a waived review reads Unwaive on the document screen, which takes it back', async () => {
    const move = screenFor(card({ awaiting_merge: true, waived_by: 'witness:a', action: 'merge', artifact: 'github:pr/179' }), [], [can('unwaive')]);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Unwaive' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'unwaive', {}));
  });

  it("shows the merge gate on the document screen's review line", async () => {
    screenFor(card({ action: 'merge', artifact: 'github:pr/179', merge_gate: 'Waiting on CI: 2 pending, 0 failed.' }));
    expect(await screen.findByText('Waiting on CI: 2 pending, 0 failed.')).toBeTruthy();
  });

  it("waives from the review's activity page, with the later reviews too and no checkbox", async () => {
    const move = taskPage([[build()], [prReview({ assignee: 'witness:a', artifact: 'github:pr/179' })]], [], [], { '12.7': [can('approve'), can('changes'), can('declined'), can('waive')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Waive' }));
    fireEvent.change(screen.getByLabelText('A note (optional)'), { target: { value: 'Fine by me.' } });
    expect(screen.queryByLabelText('and waive my later reviews on this task')).toBeNull();
    fireEvent.click(within(screen.getByLabelText('Waive')).getByRole('button', { name: 'Waive' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'waived', note: 'Fine by me.', waive_rest: true }));
  });

  it('waives a review still waiting, ahead (sunna#184)', async () => {
    const move = taskPage([[build({ status: 'active', view: 'active' })], [prReview({ assignee: 'witness:a', artifact: 'github:pr/179', status: 'pending', view: 'waiting' })]], [], [], { '12.7': [can('waive')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Waive' }));
    expect(await screen.findByText(/Waived when it becomes ready/)).toBeTruthy();
    fireEvent.click(within(screen.getByLabelText('Waive')).getByRole('button', { name: 'Waive' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'decide', { outcome: 'waived', note: undefined, waive_rest: true }));
  });

  it('a review waived, or waived ahead, has Unwaive in place of Waive', async () => {
    const move = taskPage([[build()], [prReview({ assignee: 'witness:a', status: 'done', view: 'done', waived_by: 'witness:a' })]], [], [], { '12.7': [can('unwaive')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Unwaive' }));
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
    await waitFor(() => expect(move).toHaveBeenCalledWith(12, '12.7', 'unwaive', {}));
    cleanup();

    taskPage([[build({ status: 'active', view: 'active' })], [prReview({ assignee: 'witness:a', status: 'pending', view: 'waiting' })]], ['witness:a'], [], { '12.7': [can('unwaive')] });
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText(/Waived ahead: it is waived when it becomes ready/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'More moves' }));
    expect(screen.getByRole('button', { name: 'Unwaive' })).toBeTruthy();
  });

  it('the task page waives all my reviews, and unwaives them all when held', async () => {
    taskPage([[build()], [prReview({ assignee: 'witness:a', artifact: 'github:pr/179' })]], [], [], {}, [can('waive_all')]);
    const stand = vi.spyOn(api, 'queueStandWaiver').mockResolvedValue({ ok: true });
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Waive all my reviews' }));
    await waitFor(() => expect(stand).toHaveBeenCalledWith(12));
    cleanup();

    taskPage([[build()], [prReview({ assignee: 'witness:a', artifact: 'github:pr/179' })]], ['witness:a'], [], {}, [can('unwaive_all')]);
    const withdraw = vi.spyOn(api, 'queueWithdrawWaiver').mockResolvedValue({ ok: true });
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Unwaive all my reviews' }));
    await waitFor(() => expect(withdraw).toHaveBeenCalledWith(12));
  });

  it('the task page offers no waive-all to someone with no review on it', async () => {
    taskPage([[build()], [prReview({ assignee: 'resident:l', artifact: 'github:pr/179' })]]);
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    await screen.findByRole('heading', { name: task.title });
    expect(screen.queryByRole('button', { name: 'Waive all my reviews' })).toBeNull();
  });

  it("offers no Waive on another's review", async () => {
    taskPage([[build()], [prReview({ assignee: 'resident:l', artifact: 'github:pr/179' })]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    await screen.findByRole('heading', { name: 'PR review' });
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
  });

  it('says a waived review was waived by whom, under which standing waiver, never approved', async () => {
    taskPage([[build()], [prReview({ assignee: 'resident:l', status: 'done', view: 'done', waived_by: 'resident:l', waived_from: '12.3' })]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText('Waived by Lily under the standing waiver from 12.3.')).toBeTruthy();
    expect(screen.queryByText(/^Approved/)).toBeNull();
  });

  it("shows a waived merge's review waiting on its merge, and the gate, on the activity page", async () => {
    taskPage([[build()], [prReview({ assignee: 'resident:l', artifact: 'github:pr/179', awaiting_merge: true, waived_by: 'resident:l', merge_gate: 'Waiting on a resident review by someone other than Lily.' })]]);
    withQueries(<ActivityPage number={12} actId="12.7" names={names} overview={overview} />);
    expect(await screen.findByText('Waived by Lily · waiting for github:pr/179 to merge')).toBeTruthy();
    expect(screen.getByText('Waiting on a resident review by someone other than Lily.')).toBeTruthy();
    expect(screen.queryByText(/Approved/)).toBeNull();
  });

  it('says the waiver and the gate on the queue list row', async () => {
    vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: "", entries: [{ kind: 'task', number: 12, open: true, top: true }], finished: [] });
    const row = { ...prReview({ assignee: 'resident:l', artifact: 'github:pr/179', awaiting_merge: true, waived_by: 'resident:l', merge_gate: 'Waiting on CI: 1 pending, 0 failed.' }), act: '12.7', task_title: task.title, project: 'oneiroi', owner: 'witness:a', task_waits: [], line: null } as unknown as QueueCard;
    withQueries(<Backlog overview={overview} names={names} cards={[row]} />);
    expect(await screen.findByText(/PR review · Lily · Waived by Lily · waiting for github:pr\/179 to merge/)).toBeTruthy();
    expect(screen.getByText('Waiting on CI: 1 pending, 0 failed.')).toBeTruthy();
  });

  it('writes the waiver rows in the history', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue({
      task,
      layers: [[build()], [prReview({ status: 'done', view: 'done', waived_by: 'resident:l' })]],
      waits_on: [],
      waiting_tasks: [],
      history: [
        { id: 1, event_number: 1, ordinal: 0, act_id: '12.7', what: 'waived', outcome: 'waived', pin: null, note: 'Waived without a note.', actor_kind: 'resident', actor_id: 'l', at: '2026-12-06T10:00:00Z' },
        { id: 2, event_number: 2, ordinal: 0, act_id: '12.3', what: 'standing waiver', outcome: 'resident:l', pin: null, note: 'She waives her later reviews on this task.', actor_kind: 'resident', actor_id: 'l', at: '2026-12-06T09:00:00Z' },
        { id: 3, event_number: 3, ordinal: 0, act_id: '12.8', what: 'auto-merge held', outcome: 'ci_pending', pin: null, note: 'Waiting on CI.', actor_kind: 'platform', actor_id: null, at: '2026-12-06T11:00:00Z' },
      ],
      counts: { chat_unread: 0, open_questions: 0 },
      questions: [],
      thread: 'threads/work-task-1',
      gates: null,
      frozen: null,
      successors: null,
      waivers: [],
      resets: [],
      merge: null,
    } as QueueTaskPage);
    withQueries(<TaskPage number={12} names={names} overview={overview} />);
    expect((await screen.findByRole('button', { name: /^layer 2 of 2, review, you, waived: 12\.7 PR review$/ })).textContent).toContain('waived');
    cleanup();
    vi.spyOn(api, 'householdRead').mockResolvedValue({ path: 'threads/work-task-12', title: '', content: '' });
    vi.spyOn(api, 'unread').mockResolvedValue({ residents: [], house: null });
    withQueries(<TaskThread task={12} path="threads/work-task-12" overview={overview} events onJump={() => undefined} />);
    const feed = await screen.findByRole('feed');
    expect(feed.textContent).toContain('12.7 waived · Lily: Waived without a note.');
    expect(feed.textContent).toContain('12.3 standing waiver for Lily · Lily: She waives');
    expect(feed.textContent).toContain('12.8 auto-merge held (ci pending) · platform: Waiting on CI.');
  });
});
