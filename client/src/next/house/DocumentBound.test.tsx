import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, type HouseDoc } from '../../api/client';
import type { DocumentContext, QueueCard, ReviewBinding, ReviewControls, ReviewHold } from '../../api/types';
import { DocumentScreen } from './DocumentScreen';

// Task #197 (client#41, #42): the document screen opened for one review
// activity, `?review=<task>.<act>`: that activity alone, its document
// read at its revision, each control's hold from the context, and a
// decision never shown before the server answers.

const A = 'aaaaaaa0000000000000000000000000000000a1';
const B = 'bbbbbbb0000000000000000000000000000000b2';
const H = 'ccccccc0000000000000000000000000000000c3';
const DOC = 'house/rook:doc/plans/week.md';

const card = (more: Partial<QueueCard> = {}) =>
  ({
    act: '11.7',
    task: 11,
    layer: 3,
    name: 'Review the plan',
    type: 'review',
    assignee: 'witness:a1',
    status: 'pending',
    view: 'ready',
    gated: true,
    artifact: DOC,
    destination: null,
    action: null,
    optional: false,
    throwback: '11.6',
    task_waits: [],
    order: { entry: 0, batch_place: null, open: true, layer: 1, position: 0 },
    explanation: null,
    taken_at: null,
    reason: null,
    pin: null,
    approved_pin: null,
    note: null,
    ready_at: null,
    updated_at: '2026-12-28T10:00:00Z',
    task_title: 'Week',
    project: 'oneiroi',
    owner: 'resident:r1',
    ...more,
  }) as unknown as QueueCard;

const hold = (kind: ReviewHold['kind'], words: string, more: Partial<ReviewHold> = {}): ReviewHold => ({ kind, words, ...more });
// As the server answers a review not waived: Unwaive held with not_waived.
const free = (more: Partial<ReviewControls> = {}): ReviewControls => ({ approve: null, changes: null, declined: null, waive: null, unwaive: hold('not_waived', '11.7 is not waived'), ...more });
const NONE = { kind: 'none' as const, gated: [], words: 'Approving 11.7 authorizes no gated activity' };

const binding = (more: Partial<ReviewBinding> = {}): ReviewBinding => ({ activity: '11.7', hold: null, revision: A, readable: true, unreadable: null, own_page: false, authorizes: NONE, state: null, controls: free(), ...more });

const context = (b: ReviewBinding | null, review: QueueCard | null = b && !b.hold ? card() : null, more: Partial<DocumentContext> = {}): DocumentContext =>
  ({ citation: DOC, resident_id: null, mine: null, house: null, tasks: [], threads: [], review, revision: b?.hold ? null : (b?.revision ?? null), merge: null, binding: b, ...more }) as DocumentContext;

/** The house document at each commit: the words there, and the head. */
const houseAt = (words: Record<string, string>, head: string) => (path: string, at?: string | null) => {
  const commit = at ?? head;
  if (!(commit in words)) return Promise.reject(new RequestFailed(404, { kind: 'seshat_commit_unknown', meaning: `no commit ${commit}`, request_id: 'r' }));
  return Promise.resolve({ path, title: 'Week', content: words[commit], commit, head } as HouseDoc);
};

/** The screen opened for review 11.7, the context answering `contexts()` on each read (so a test can change what a reread answers). */
function open({ contexts, read = houseAt({ [A]: 'Old words.' }, A), citation = `${DOC}@${A}`, review = '11.7' }: { contexts: () => DocumentContext; read?: ReturnType<typeof houseAt>; citation?: string; review?: string }) {
  const ctx = vi.spyOn(api, 'documentContext').mockImplementation(() => Promise.resolve(contexts()));
  vi.spyOn(api, 'queue').mockRejectedValue(new Error('no queue'));
  vi.spyOn(api, 'queueTask').mockRejectedValue(new Error('no task page'));
  vi.spyOn(api, 'me').mockRejectedValue(new Error('no me'));
  const houseRead = vi.spyOn(api, 'householdRead').mockImplementation(read);
  const move = vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <DocumentScreen citation={citation} review={review} onBack={() => undefined} />
    </QueryClientProvider>,
  );
  return { ctx, houseRead, move };
}

const button = (name: string) => screen.getByRole('button', { name }) as HTMLButtonElement;
const note = (words = 'Looks right.') => fireEvent.change(screen.getByLabelText('Your note'), { target: { value: words } });

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  localStorage.clear();
});

describe('client#41: the screen bound to one review activity', () => {
  it('asks the context for that activity alone, and posts the decision to it with the revision displayed', async () => {
    const { ctx, move } = open({ contexts: () => context(binding()) });
    await screen.findByText('Old words.');
    expect(ctx).toHaveBeenCalledWith(`${DOC}@${A}`, '11.7');
    note();
    fireEvent.click(button('Approve'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: A }));
    expect(move).toHaveBeenCalledTimes(1);
  });

  it("deciding one of two reviews on one document at one head posts to the one opened alone", async () => {
    // 11.7 and 11.8 both review the plan at A; the screen was opened for 11.8.
    const { ctx, move } = open({ review: '11.8', contexts: () => context(binding({ activity: '11.8' }), card({ act: '11.8', name: 'Second review' })) });
    await screen.findByText('Old words.');
    expect(ctx).toHaveBeenCalledWith(`${DOC}@${A}`, '11.8');
    note();
    fireEvent.click(button('Ask for changes'));
    await waitFor(() => expect(move).toHaveBeenCalledTimes(1));
    expect(move.mock.calls[0].slice(0, 3)).toEqual([11, '11.8', 'decide']);
  });

  it('a pinned artifact: reads a house document at the revision opened after a later commit: the old words, said as shown, the read asked at the old commit', async () => {
    const { houseRead } = open({ contexts: () => context(binding()), read: houseAt({ [A]: 'Old words.', [H]: 'New words.' }, H) });
    expect(await screen.findByText('Old words.')).toBeTruthy();
    expect(screen.queryByText('New words.')).toBeNull();
    expect(houseRead).toHaveBeenCalledWith('plans/week.md', A);
    expect(screen.getByText(/Reviewing the revision at aaaaaaa/)).toBeTruthy();
    // The head-moved line, and approval still at the revision opened (the same-words settlement, sunna#98).
    expect(screen.getByText('Head is now ccccccc. You opened aaaaaaa.')).toBeTruthy();
    expect(button('See what changed')).toBeTruthy();
    expect(button('Reread at head')).toBeTruthy();
    note();
    expect(button('Approve').disabled).toBe(false);
  });

  it('a pinned artifact: See what changed shows the lines the head changed against the revision opened', async () => {
    open({ contexts: () => context(binding()), read: houseAt({ [A]: 'Monday.\nOld words.', [H]: 'Monday.\nNew words.' }, H) });
    fireEvent.click(await screen.findByRole('button', { name: 'See what changed' }));
    const diff = await screen.findByLabelText('What changed');
    expect(within(diff).getByText('− Old words.')).toBeTruthy();
    expect(within(diff).getByText('+ New words.')).toBeTruthy();
  });

  it("a pinned artifact: reads a resident's document at its pin after she wrote again, its words those of the pin", async () => {
    vi.spyOn(api, 'documentRead').mockImplementation((_id, path, at) =>
      Promise.resolve({ content: at === A ? 'What she wrote first.' : 'What she wrote after.', commit: at ?? H, head: H, document: { path, title: 'The lake' }, references: [], discussions: [] } as never),
    );
    const { houseRead } = open({ citation: `lily:notes/lake.md@${A}`, contexts: () => context(binding(), card({ artifact: 'lily:notes/lake.md' }), { citation: 'lily:notes/lake.md', resident_id: 'r1' }) });
    expect(await screen.findByText('What she wrote first.')).toBeTruthy();
    expect(screen.queryByText('What she wrote after.')).toBeNull();
    expect(api.documentRead).toHaveBeenCalledWith('r1', 'notes/lake.md', A);
    expect(houseRead).not.toHaveBeenCalled();
    expect(screen.getByText(/Reviewing the revision at aaaaaaa/)).toBeTruthy();
  });

  it('says the revision could not be shown when the pinned read is refused, and keeps approval off', async () => {
    open({ contexts: () => context(binding()), read: houseAt({ [H]: 'New words.' }, H) });
    expect(await screen.findByText(/The revision at aaaaaaa could not be shown: no commit/)).toBeTruthy();
    expect(screen.queryByText('New words.')).toBeNull();
    expect(screen.queryByText(/Reviewing the revision at/)).toBeNull();
    note();
    expect(button('Approve').disabled).toBe(true);
  });

  it('never says a revision shown when the read answered another commit', async () => {
    open({ contexts: () => context(binding()), read: (path) => Promise.resolve({ path, title: 'Week', content: 'Other words.', commit: H, head: H } as HouseDoc) });
    expect(await screen.findByText(/could not be shown: the read answered ccccccc instead/)).toBeTruthy();
    expect(screen.queryByText('Other words.')).toBeNull();
    note();
    expect(button('Approve').disabled).toBe(true);
  });

  it("a read naming another's activity shows the hold and no controls, and no fallback to another review", async () => {
    open({ contexts: () => context(binding({ hold: hold('not_yours', "11.7 is Lily's review, not yours"), revision: null, controls: null, authorizes: null }), null), read: houseAt({ [H]: 'The words now.' }, H), citation: DOC });
    expect(await screen.findByText("11.7 · 11.7 is Lily's review, not yours")).toBeTruthy();
    expect(await screen.findByText('The words now.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Approve' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Review' })).toBeNull();
  });

  it('an artifact mismatch holds the whole review: no controls (197.6 requirement 1)', async () => {
    open({ contexts: () => context(binding({ hold: hold('artifact_mismatch', '11.7 reviews house/rook:doc/plans/other.md, not this document', { artifact: 'house/rook:doc/plans/other.md' }), revision: null, controls: null }), null), read: houseAt({ [H]: 'The words now.' }, H), citation: DOC });
    expect(await screen.findByText(/11.7 reviews house\/rook:doc\/plans\/other.md, not this document/)).toBeTruthy();
    for (const name of ['Approve', 'Waive', 'Ask for changes', 'Decline', 'Unwaive']) expect(screen.queryByRole('button', { name })).toBeNull();
  });

  it.each([
    ['gated', 'Approving 197.10 authorizes 197.12 merge into staging'],
    ['none', 'Approving 197.4 authorizes no gated activity'],
    ['merge', 'Approving 197.11 waits for github:pr/321 to merge; a later push lapses it or blocks it at the merge'],
  ] as const)('says what approving authorizes as the context names it (%s)', async (kind, words) => {
    open({ contexts: () => context(binding({ authorizes: { kind, gated: kind === 'gated' ? [{ act: '197.12', type: 'merge', artifact: null, destination: 'staging' }] : [], words } })) });
    expect(await screen.findByText(words)).toBeTruthy();
  });

  it('an open question holds the controls by name, its words on each (197.6 requirement 1)', async () => {
    const q = hold('question_open', 'held by 11.7/q1, open to Andrew: which week?', { questions: ['11.7/q1'] });
    open({ contexts: () => context(binding({ controls: free({ approve: q, changes: q, declined: q, waive: q }) })) });
    await screen.findByText('Old words.');
    note();
    for (const name of ['Approve', 'Ask for changes', 'Decline', 'Waive']) {
      const b = button(name);
      expect(b.disabled).toBe(true);
      expect(document.getElementById(b.getAttribute('aria-describedby') ?? '')?.textContent).toBe(q.words);
    }
  });

  it('an unwaivable gated review: Waive held with its words (197.6 requirement 1)', async () => {
    const gated = hold('gated', '11.7 gates 11.8 merge, so it is not waived', { gated: ['11.8'] });
    open({ contexts: () => context(binding({ controls: free({ waive: gated }) })) });
    await screen.findByText('Old words.');
    note();
    expect(button('Waive').disabled).toBe(true);
    expect(screen.getByText(gated.words)).toBeTruthy();
    expect(button('Approve').disabled).toBe(false);
  });

  it('no return target: both refusals held with no_return (197.6 requirement 1)', async () => {
    const none = hold('no_return', 'nothing comes before 11.7 in the task, so it cannot be sent back');
    open({ contexts: () => context(binding({ controls: free({ changes: none, declined: none }) }), card({ throwback: null })) });
    await screen.findByText('Old words.');
    note();
    expect(button('Ask for changes').disabled).toBe(true);
    expect(button('Decline').disabled).toBe(true);
    expect(screen.getAllByText(none.words)).toHaveLength(2);
  });

  // sunna/queue#32: the screen offers and preselects only the returns the context reads as taken.
  const pageWith = () =>
    vi.spyOn(api, 'queueTask').mockResolvedValue({
      layers: [[{ act_id: '11.5', type: 'test-once', name: 'Pass' }], [{ act_id: '11.6', type: 'draft', name: 'Draft' }], [{ act_id: '11.7', type: 'review', name: 'Review the plan' }]],
      questions: [],
    } as never);
  const refused = hold('return_refused', "11.7's return would put 11.5 back to waiting, and 11.5 cannot be reopened: its work cannot be done twice; if you cannot approve, block your review with your reason");

  it('a throwback a return cannot reach: only the targets taken are offered, the nearest taken preselected and sent', async () => {
    const returns = { targets: [{ act: '11.5', hold: refused }, { act: '11.6', hold: null }], initial: '11.6' };
    const { move } = open({ contexts: () => context(binding(), card({ throwback: '11.5' }), { returns }) });
    pageWith();
    await screen.findByText('Old words.');
    const select = (await screen.findByLabelText('A refusal goes back to')) as HTMLSelectElement;
    await waitFor(() => expect(Array.from(select.options).map((o) => o.value)).toEqual(['11.6']));
    expect(select.value).toBe('11.6');
    note();
    fireEvent.click(button('Ask for changes'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'changes', note: 'Looks right.', pin: A, return_to: '11.6' }));
  });

  it('a throwback a return reaches names no target and sends none', async () => {
    const returns = { targets: [{ act: '11.5', hold: null }, { act: '11.6', hold: null }], initial: '11.5' };
    const { move } = open({ contexts: () => context(binding(), card({ throwback: '11.5' }), { returns }) });
    pageWith();
    await screen.findByText('Old words.');
    note();
    expect(screen.queryByLabelText('A refusal goes back to')).toBeNull();
    fireEvent.click(button('Decline'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'declined', note: 'Looks right.', pin: A }));
  });

  it('no return taken: both refusals held in the route\'s words, with the block advice', async () => {
    const returns = { targets: [{ act: '11.5', hold: refused }, { act: '11.6', hold: refused }], initial: null };
    open({ contexts: () => context(binding({ controls: free({ changes: refused, declined: refused }) }), card({ throwback: null }), { returns }) });
    pageWith();
    await screen.findByText('Old words.');
    note();
    expect(button('Ask for changes').disabled).toBe(true);
    expect(button('Decline').disabled).toBe(true);
    expect(screen.getAllByText(refused.words)).toHaveLength(2);
  });

  it('no revision: nothing read, approval held with no_revision (197.6 requirement 1)', async () => {
    const nr = hold('no_revision', '11.7 names no revision, so it cannot be approved');
    const { houseRead } = open({ contexts: () => context(binding({ revision: null, controls: free({ approve: nr }) })) });
    expect(await screen.findByText(/The review names no revision to read/)).toBeTruthy();
    note();
    expect(button('Approve').disabled).toBe(true);
    expect(screen.getByText(nr.words)).toBeTruthy();
    expect(houseRead).not.toHaveBeenCalled();
  });

  it('a pending review opened read-only says when it opens', async () => {
    const later = hold('layer_to_open', 'waits for layer 4 to open', { layer: 4 });
    open({ contexts: () => context(binding({ state: later, controls: free({ approve: later, changes: later, declined: later, waive: later }) }), card({ view: 'waiting' })) });
    await screen.findByText('Old words.');
    expect(screen.getByText(/is yours · waits for layer 4 to open/)).toBeTruthy();
    note();
    for (const name of ['Approve', 'Ask for changes', 'Decline', 'Waive']) expect(button(name).disabled).toBe(true);
  });

  it('a waived review offers Unwaive only, and Unwaive posts to that activity', async () => {
    const waived = hold('waived', 'waived by you under your standing waiver');
    const { move } = open({ contexts: () => context(binding({ state: waived, controls: free({ approve: waived, changes: waived, declined: waived, waive: waived, unwaive: null }) }), card({ waived_by: 'witness:a1' } as Partial<QueueCard>)) });
    await screen.findByText('Old words.');
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
    fireEvent.click(button('Unwaive'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'unwaive', {}));
  });

  it('a pinned artifact: Reread at head reads the context again for the same activity and the words at the revision it now names', async () => {
    let now = binding();
    const { ctx } = open({ contexts: () => context(now), read: houseAt({ [A]: 'Old words.', [B]: 'New words.' }, B) });
    await screen.findByText('Head is now bbbbbbb. You opened aaaaaaa.');
    now = binding({ revision: B });
    fireEvent.click(button('Reread at head'));
    expect(await screen.findByText('New words.')).toBeTruthy();
    expect(screen.getByText(/Reviewing the revision at bbbbbbb/)).toBeTruthy();
    expect(ctx.mock.calls.every((c) => c[1] === '11.7')).toBe(true);
  });

  it('a pending review under a standing waiver (waived ahead, no waived_by) offers Unwaive, and Unwaive posts to that activity', async () => {
    // The server's real shape: waived_by null, its layer not open yet, Waive held waived_ahead, Unwaive allowed.
    const later = hold('layer_to_open', 'waits for layer 4 to open', { layer: 4 });
    const { move } = open({ contexts: () => context(binding({ state: later, controls: free({ approve: later, changes: later, declined: later, waive: hold('waived_ahead', '11.7 is waived ahead under your standing waiver'), unwaive: null }) }), card({ view: 'waiting', waived_by: null } as Partial<QueueCard>)) });
    await screen.findByText('Old words.');
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
    expect(button('Unwaive').disabled).toBe(false);
    fireEvent.click(button('Unwaive'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'unwaive', {}));
  });

  it('a waived review later work moved past: Unwaive shown, held with the words of its hold', async () => {
    const waived = hold('waived', 'waived by you under your standing waiver');
    // moved_on: the server's new hold (built beside this), not yet in the generated kinds.
    const movedOn = hold('moved_on' as ReviewHold['kind'], '197.5 after 197.4 has finished or been decided');
    open({ contexts: () => context(binding({ state: waived, controls: free({ approve: waived, changes: waived, declined: waived, waive: waived, unwaive: movedOn }) }), card({ waived_by: 'witness:a1' } as Partial<QueueCard>)) });
    await screen.findByText('Old words.');
    expect(screen.queryByRole('button', { name: 'Waive' })).toBeNull();
    const b = button('Unwaive');
    expect(b.disabled).toBe(true);
    expect(document.getElementById(b.getAttribute('aria-describedby') ?? '')?.textContent).toBe(movedOn.words);
  });

  it('an unpinned artifact whose head moved between the card and the tap: opened at the address, the move said, decisions held until Reread, then decided at the head', async () => {
    // The card loaded at A; the document changed to B; the server's binding for an unpinned artifact is the head now, B.
    const { move, houseRead } = open({ contexts: () => context(binding({ revision: B })), read: houseAt({ [A]: 'Old words.', [B]: 'New words.' }, B) });
    expect(await screen.findByText('Old words.')).toBeTruthy();
    expect(screen.queryByText('New words.')).toBeNull();
    expect(houseRead).toHaveBeenCalledWith('plans/week.md', A);
    expect(screen.getByText('Head is now bbbbbbb. You opened aaaaaaa.')).toBeTruthy();
    expect(button('See what changed')).toBeTruthy();
    note();
    for (const name of ['Approve', 'Ask for changes', 'Decline']) expect(button(name).disabled).toBe(true);
    fireEvent.click(button('Reread at head'));
    expect(await screen.findByText('New words.')).toBeTruthy();
    expect(screen.queryByText('Old words.')).toBeNull();
    expect(screen.queryByText(/Head is now/)).toBeNull();
    expect(button('Approve').disabled).toBe(false);
    fireEvent.click(button('Approve'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: B }));
  });

  it('an address with a short commit and a binding with the full one: the same commit, no move said, nothing held', async () => {
    const { move, houseRead } = open({ citation: `${DOC}@aaaaaaa`, contexts: () => context(binding()) });
    expect(await screen.findByText('Old words.')).toBeTruthy();
    expect(houseRead).toHaveBeenCalledWith('plans/week.md', A);
    expect(screen.queryByText(/Head is now/)).toBeNull();
    expect(screen.queryByText(/revision is now/)).toBeNull();
    note();
    expect(button('Approve').disabled).toBe(false);
    fireEvent.click(button('Approve'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: A }));
  });
});

describe('client#182: a review read only on its own page, bound', () => {
  const PR = 'github/o/r:pr/321';
  it('reads no document, says the revision, and approves that activity at it', async () => {
    const b = binding({ readable: false, own_page: true, unreadable: `${PR} is not read on the document screen: open it on its own page` });
    const { houseRead, move } = open({ citation: PR, contexts: () => context(b, card({ artifact: PR }), { citation: PR }) });
    expect(await screen.findByText('Reviewing the revision at aaaaaaa: an approval names it.')).toBeTruthy();
    expect(screen.queryByText(/cannot be approved from this screen/)).toBeNull();
    expect(houseRead).not.toHaveBeenCalled();
    note();
    fireEvent.click(button('Approve'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: A }));
  });

  it('a house citation that is no house document, read on its own page: nothing read under it, approved at its revision', async () => {
    const THREAD = 'house/rook:thread/plans';
    const b = binding({ readable: false, own_page: true, unreadable: `${THREAD} is not read on the document screen: open it on its own page` });
    const { houseRead, move } = open({ citation: THREAD, contexts: () => context(b, card({ artifact: THREAD }), { citation: THREAD }) });
    expect(await screen.findByText('Reviewing the revision at aaaaaaa: an approval names it.')).toBeTruthy();
    expect(houseRead).not.toHaveBeenCalled();
    note();
    fireEvent.click(button('Approve'));
    await waitFor(() => expect(move).toHaveBeenCalledWith(11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: A }));
  });

  it('a document the screen cannot display at its revision is no own page: approval stays off', async () => {
    const b = binding({ readable: false, own_page: false, unreadable: 'no words at that commit' });
    const { houseRead } = open({ contexts: () => context(b) });
    expect((await screen.findAllByText(/cannot be approved from this screen/)).length).toBeGreaterThan(0);
    expect(houseRead).not.toHaveBeenCalled();
    note();
    expect(button('Approve').disabled).toBe(true);
  });

  it('an own page with no revision: nothing to approve at', async () => {
    const b = binding({ readable: false, own_page: true, revision: null, controls: free({ approve: hold('no_revision', 'no revision the platform can read') }) });
    open({ citation: PR, contexts: () => context(b, card({ artifact: PR }), { citation: PR }) });
    expect(await screen.findByText(/The review names no revision to read/)).toBeTruthy();
    note();
    expect(button('Approve').disabled).toBe(true);
  });
});

describe('client#42: a decision never shown before the server answers', () => {
  it('says Sending… until the server answers, and decided only once the context was read again', async () => {
    let now = binding();
    let answer: (v: { ok: true }) => void = () => undefined;
    const { move } = open({ contexts: () => context(now) });
    move.mockImplementation(() => new Promise((r) => (answer = r)));
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    expect(await screen.findByText('Sending…')).toBeTruthy();
    expect(screen.queryByText(/Decided/)).toBeNull();
    expect(button('Approve').disabled).toBe(true);
    // The server answers ok, and the context read again is still on its way: not decided yet.
    let reread: (c: DocumentContext) => void = () => undefined;
    vi.mocked(api.documentContext).mockImplementation(() => new Promise((r) => (reread = r)));
    answer({ ok: true });
    expect(await screen.findByText('Sent; reading the review again…')).toBeTruthy();
    expect(screen.queryByText(/Decided/)).toBeNull();
    now = binding({ state: hold('awaiting_merge', 'waiting for github:pr/1 to merge') });
    reread(context(now));
    expect(await screen.findByText('Decided, approved, waiting for github:pr/1 to merge.')).toBeTruthy();
  });

  it('changes asked are shown as a decision made, never as a failure', async () => {
    let now = binding();
    const { move } = open({ contexts: () => context(now) });
    move.mockImplementation(() => {
      now = binding({ hold: hold('decided', 'decided: changes', { outcome: 'changes' }), revision: null, controls: null });
      return Promise.resolve({ ok: true });
    });
    await screen.findByText('Old words.');
    note('Monday is wrong.');
    fireEvent.click(button('Ask for changes'));
    expect(await screen.findByText('Decided, changes asked for.')).toBeTruthy();
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('different words promoted between load and approve: refused, undecided, the error whole, the note kept, Reread offered', async () => {
    const { move } = open({ contexts: () => context(binding()) });
    move.mockRejectedValue(
      new RequestFailed(409, { kind: 'sunna_pin_not_head', site: 'decide_pin', meaning: 'The words at aaaaaaa are no longer what 11.7 reviews', details: { pin: A, head: B }, remedy: 'Reread at head and decide on the words there.', request_id: 'r' }),
    );
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    const alert = await screen.findByRole('alert');
    expect(within(alert).getByText('Undecided: The words at aaaaaaa are no longer what 11.7 reviews.')).toBeTruthy();
    expect(within(alert).getByText('sunna_pin_not_head')).toBeTruthy();
    expect(within(alert).getByText('decide_pin')).toBeTruthy();
    expect(within(alert).getByText(JSON.stringify({ pin: A, head: B }))).toBeTruthy();
    expect(within(alert).getByText('Reread at head and decide on the words there.')).toBeTruthy();
    expect(within(alert).getByRole('button', { name: 'Reread at head' })).toBeTruthy();
    expect((screen.getByLabelText('Your note') as HTMLTextAreaElement).value).toBe('Looks right.');
    expect(screen.queryByText(/Decided/)).toBeNull();
  });

  it('participation withdrawn after load: refused by access, its kind, site and remedy shown', async () => {
    const { move } = open({ contexts: () => context(binding()) });
    move.mockRejectedValue(new RequestFailed(403, { kind: 'seshat_not_a_participant', site: 'household_participation', meaning: 'You no longer take part in the house', remedy: 'Ask the house to add you again.', request_id: 'r' }));
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Decline'));
    const alert = await screen.findByRole('alert');
    expect(within(alert).getByText('seshat_not_a_participant')).toBeTruthy();
    expect(within(alert).getByText('household_participation')).toBeTruthy();
    expect(within(alert).getByText('Ask the house to add you again.')).toBeTruthy();
  });

  it('decided in another tab: refused as not live, from the details', async () => {
    const { move } = open({ contexts: () => context(binding()) });
    move.mockRejectedValue(new RequestFailed(409, { kind: 'sunna_activity_not_live', site: 'decide', meaning: '11.7 is no longer live', details: { status: 'done', outcome: 'approved' }, request_id: 'r' }));
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    const alert = await screen.findByRole('alert');
    expect(within(alert).getByText('sunna_activity_not_live')).toBeTruthy();
    expect(within(alert).getByText(JSON.stringify({ status: 'done', outcome: 'approved' }))).toBeTruthy();
  });

  it("with no structured error, the status's explanation", async () => {
    const { move } = open({ contexts: () => context(binding()) });
    move.mockRejectedValue(new RequestFailed(502, null));
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    expect(await screen.findByText('Undecided: the send failed: the server answered with an error (502).')).toBeTruthy();
  });

  it('a dropped connection after an approval that landed: the reread shows it approved', async () => {
    let now = binding();
    const { move } = open({ contexts: () => context(now) });
    move.mockImplementation(() => {
      now = binding({ hold: hold('decided', 'decided: approved', { outcome: 'approved' }), revision: null, controls: null });
      return Promise.reject(new TypeError('Failed to fetch'));
    });
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    expect(await screen.findByText('No answer came (the server could not be reached), but the review read again shows it decided, approved.')).toBeTruthy();
  });

  it('a dropped connection after one that did not land, the revision unchanged: undecided, Retry resends the same decision with pin A (197.6 requirement 2)', async () => {
    const { move } = open({ contexts: () => context(binding()) });
    move.mockRejectedValueOnce(new TypeError('Failed to fetch'));
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    expect(await screen.findByText(/Undecided: no answer came \(the server could not be reached\), and the review read again shows it not decided/)).toBeTruthy();
    fireEvent.click(button('Retry'));
    await waitFor(() => expect(move).toHaveBeenCalledTimes(2));
    expect(move.mock.calls[1]).toEqual([11, '11.7', 'decide', { outcome: 'approved', note: 'Looks right.', pin: A }]);
  });

  it('a dropped connection and the head really changed (A to B): no Retry, Reread at head offered (197.6 requirement 2)', async () => {
    let now = binding();
    const { move } = open({ contexts: () => context(now), read: houseAt({ [A]: 'Old words.', [B]: 'New words.' }, A) });
    move.mockImplementation(() => {
      now = binding({ revision: B });
      return Promise.reject(new TypeError('Failed to fetch'));
    });
    await screen.findByText('Old words.');
    note();
    fireEvent.click(button('Approve'));
    const alert = await screen.findByRole('alert');
    expect(within(alert).getByText(/Its revision is now bbbbbbb: the decision is not sent again/)).toBeTruthy();
    expect(within(alert).queryByRole('button', { name: 'Retry' })).toBeNull();
    expect(within(alert).getByRole('button', { name: 'Reread at head' })).toBeTruthy();
    // The words opened stay until Reread at head: nothing retargets the screen by itself.
    expect(screen.getByText('Old words.')).toBeTruthy();
    expect(move).toHaveBeenCalledTimes(1);
  });
});
