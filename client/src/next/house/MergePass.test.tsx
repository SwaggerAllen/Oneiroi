import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { QueueActivity, QueueOverview } from '../../api/types';
import { factHeading, factLines, historyLine, holderChoices, removedBy, resetLine, showsRangeDiff, TYPES } from './queueText';
import { DocumentScreen } from './DocumentScreen';
import { conflictFact, documentReset, escalatedTaskPage, overview, prReviewDocContext, rangeDiffTaskPage, rerunFact, resetTaskPage, resolveTaskPage } from './storyData';
import { TaskThread } from './TaskThread';
import { ActivityPage, TaskPage } from './TaskPage';

// Task #56 (sunna#198 to #207): resolve-conflicts, the merge pass's
// facts beside it, and the witness's two reset buttons.

const names = { 'witness:a1': 'Andrew', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const asResident: QueueOverview = { ...overview, me: 'resident:r1' };

function withQueries(ui: ReactNode) {
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>{ui}</QueryClientProvider>);
}

const refusal = (kind: string, meaning: string) => new RequestFailed(422, { kind, site: kind, meaning, remedy: null, request_id: 'r1' });

/** Presses a page-built confirm: its label, then its confirm. */
function confirm(label: string) {
  const button = screen.getByRole('button', { name: label });
  fireEvent.click(button);
  fireEvent.click(button);
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

it('shows the steps occupying docs slots until the server offers the transfer', async () => {
  const transfer: QueueActivity = {
    ...resolveTaskPage.layers[0][0],
    act_id: '1.5',
    type: 'decision-transfer',
    name: 'Prepare the decision transfer',
    assignee: 'coder:r1',
    view: 'ready',
    status: 'pending',
    handed_off: false,
    slot_wait: {
      class: 'docs' as const, cap: 4, count: 4, holders: ['2.5', '3.5', '4.5', '5.5'],
      words: 'waiting for a docs slot (4 of 4)',
    },
  };
  const read = vi.spyOn(api, 'queueTask').mockResolvedValue({ ...resolveTaskPage, layers: [[transfer]] });
  const first = withQueries(<ActivityPage number={1} actId="1.5" names={names} overview={overview} />);
  expect(await screen.findByText(/Steps holding slots in this queue: 2.5, 3.5, 4.5, 5.5/)).toBeTruthy();
  first.unmount();

  read.mockResolvedValue({ ...resolveTaskPage, layers: [[{ ...transfer, slot_wait: null }]] });
  withQueries(<ActivityPage number={1} actId="1.5" names={names} overview={overview} />);
  expect(await screen.findByText(/Waiting on Lily to hand it to her coder/)).toBeTruthy();
  expect(screen.queryByText(/waiting for a docs slot/i)).toBeNull();
});

describe('the reset buttons (sunna#205, #206)', () => {
  it('shows both to a witness, each with its optional reason', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    expect(await screen.findByRole('button', { name: 'Update to current template' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Reset documents' })).toBeTruthy();
    expect(screen.getByLabelText('Why, for Update to current template (optional)')).toBeTruthy();
    expect(screen.getByLabelText('Why, for Reset documents (optional)')).toBeTruthy();
  });

  it('shows neither to anyone the list gives neither, nor on a closed task', async () => {
    // A resident's read: the list carries no reset (sunna/queue#22).
    vi.spyOn(api, 'queueTask').mockResolvedValue({ ...resolveTaskPage, actions: { task: [], steps: {}, questions: {} } });
    withQueries(<TaskPage number={1} names={names} overview={asResident} />);
    await screen.findByText(resolveTaskPage.task.title);
    expect(screen.queryByRole('button', { name: 'Update to current template' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Reset documents' })).toBeNull();
    cleanup();
    vi.spyOn(api, 'queueTask').mockResolvedValue({ ...resolveTaskPage, task: { ...resolveTaskPage.task, status: 'complete', open_layer: null }, actions: { task: [], steps: {}, questions: {} } });
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    await screen.findByText(resolveTaskPage.task.title);
    expect(screen.queryByRole('button', { name: 'Reset documents' })).toBeNull();
  });

  it('asks on the page before it acts, never the browser, and sends the typed reason', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    const reset = vi.spyOn(api, 'queueResetTemplate').mockResolvedValue({ ok: true });
    const browser = vi.spyOn(window, 'confirm');
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    fireEvent.change(await screen.findByLabelText('Why, for Update to current template (optional)'), { target: { value: 'onto current flow' } });
    const button = screen.getByRole('button', { name: 'Update to current template' });
    fireEvent.click(button);
    expect(reset).not.toHaveBeenCalled();
    expect(button.textContent).toBe('Rebuild it on its own template, doc-to-pr, at its current version? Refused if anything has started.');
    fireEvent.click(button);
    await waitFor(() => expect(reset).toHaveBeenCalledWith(1, 'onto current flow', null));
    expect(await screen.findByText("Task #1 is rebuilt on doc-to-pr's current version.")).toBeTruthy();
    expect(browser).not.toHaveBeenCalled();
  });

  it('sends the document reset with no reason when none is typed', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    const reset = vi.spyOn(api, 'queueResetDocuments').mockResolvedValue({ ok: true });
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    await screen.findByRole('button', { name: 'Reset documents' });
    confirm('Reset documents');
    await waitFor(() => expect(reset).toHaveBeenCalledWith(1, ''));
  });

  it("posts a reason when one is typed and an empty body when not, to the house queue's routes", async () => {
    const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response('{"ok":true}', { status: 200 })));
    await api.queueResetTemplate(56, ' onto current flow ');
    await api.queueResetDocuments(56, '   ');
    expect(fetch.mock.calls[0][0]).toBe('/v1/household/queue/tasks/56/reset/template');
    expect(fetch.mock.calls[0][1]?.body).toBe('{"reason":"onto current flow"}');
    expect(fetch.mock.calls[1][0]).toBe('/v1/household/queue/tasks/56/reset/documents');
    expect(fetch.mock.calls[1][1]?.body).toBe('{}');
  });

  it("shows a refusal in the server's words", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    vi.spyOn(api, 'queueResetTemplate').mockRejectedValue(refusal('sunna_queue_reset_started', '1.1 done: a template reset is refused once the task has started.'));
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    await screen.findByRole('button', { name: 'Update to current template' });
    confirm('Update to current template');
    expect(await screen.findByText('1.1 done: a template reset is refused once the task has started.')).toBeTruthy();
  });

  it("lists the house's templates beside it, the task's own first and chosen", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    const list = (await screen.findByLabelText('Reset onto')) as HTMLSelectElement;
    expect(Array.from(list.options).map((o) => o.textContent)).toEqual(['doc-to-pr (its own template)', 'An essay (essay)']);
    expect(list.value).toBe('');
    expect(screen.getByRole('button', { name: 'Update to current template' })).toBeTruthy();
  });

  it('resets onto another template chosen, its confirm naming it, the name sent', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    const reset = vi.spyOn(api, 'queueResetTemplate').mockResolvedValue({ ok: true });
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    fireEvent.change(await screen.findByLabelText('Reset onto'), { target: { value: 'essay' } });
    const button = screen.getByRole('button', { name: 'Reset onto essay' });
    fireEvent.click(button);
    expect(button.textContent).toBe('Rebuild it on essay at its current version, in place of doc-to-pr? Refused if anything has started.');
    expect(reset).not.toHaveBeenCalled();
    fireEvent.click(button);
    await waitFor(() => expect(reset).toHaveBeenCalledWith(1, '', 'essay'));
    expect(await screen.findByText("Task #1 is rebuilt on essay's current version.")).toBeTruthy();
  });

  it('holds the reset of a task opened from no template until one is chosen', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue({ ...resolveTaskPage, task: { ...resolveTaskPage.task, template: null, template_version: null } });
    const reset = vi.spyOn(api, 'queueResetTemplate').mockResolvedValue({ ok: true });
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    const list = (await screen.findByLabelText('Reset onto')) as HTMLSelectElement;
    expect(Array.from(list.options).map((o) => o.textContent)).toEqual(['Choose a template: it was opened from none', 'An essay (essay)']);
    const held = screen.getByRole('button', { name: 'Update to current template' }) as HTMLButtonElement;
    expect(held.disabled).toBe(true);
    expect(screen.getByText('Opened from no template: choose one to reset it onto.')).toBeTruthy();
    fireEvent.change(list, { target: { value: 'essay' } });
    const button = screen.getByRole('button', { name: 'Reset onto essay' });
    fireEvent.click(button);
    expect(button.textContent).toBe('Rebuild it on essay at its current version, in place of no template? Refused if anything has started.');
    fireEvent.click(button);
    await waitFor(() => expect(reset).toHaveBeenCalledWith(1, '', 'essay'));
  });

  it("sends the template's name only when one is chosen, never an empty one", async () => {
    const fetch = vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response('{"ok":true}', { status: 200 })));
    await api.queueResetTemplate(56, ' onto essay ', 'essay');
    await api.queueResetTemplate(56, '', null);
    await api.queueResetTemplate(56, '', '');
    expect(fetch.mock.calls[0][1]?.body).toBe('{"reason":"onto essay","template":"essay"}');
    expect(fetch.mock.calls[1][1]?.body).toBe('{}');
    expect(fetch.mock.calls[2][1]?.body).toBe('{}');
  });

  it("shows a refusal of the template chosen in the server's words", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    vi.spyOn(api, 'queueResetTemplate').mockRejectedValue(refusal('sunna_queue_no_such_template', 'the house has no template named essay: it may have been removed.'));
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    fireEvent.change(await screen.findByLabelText('Reset onto'), { target: { value: 'essay' } });
    confirm('Reset onto essay');
    expect(await screen.findByText('the house has no template named essay: it may have been removed.')).toBeTruthy();
  });

  it('names the template before and after a reset onto another', () => {
    const base = { ...resetTaskPage.resets[0], kind: 'template' as const, reason: null, version_before: 3, version_after: 2 };
    expect(resetLine({ ...base, template: 'essay', template_before: 'doc-to-pr' }, names)).toBe('Template reset by Andrew, 2026-12-10 · doc-to-pr version 3 → essay version 2');
    expect(resetLine({ ...base, template: 'essay', template_before: null, version_before: null }, names)).toBe('Template reset by Andrew, 2026-12-10 · no template → essay version 2');
    expect(resetLine({ ...base, template: 'doc-to-pr', template_before: 'doc-to-pr', version_after: 4 }, names)).toBe('Template reset by Andrew, 2026-12-10 · doc-to-pr version 3 → 4');
  });

  it('lists each reset in the history and in its inventory', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resetTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    expect(await screen.findByText('Document reset by Andrew, 2026-12-10 · doc-to-pr version 3 → 3 · reason: onto current flow')).toBeTruthy();
    expect(screen.getByText("Cancelled: 1.2 (Lily's coder)")).toBeTruthy();
    expect(screen.getByText('Withdrawn: 1.2/q1 (Scarlett)')).toBeTruthy();
    expect(screen.getByText('Detached: github:pr/236, lily:design/x.md')).toBeTruthy();
    expect(screen.getByText('Slots at the click: pr github:pr/236')).toBeTruthy();
    cleanup();
    const path = resetTaskPage.thread;
    vi.spyOn(api, 'householdRead').mockResolvedValue({ path, title: '', content: '' });
    vi.spyOn(api, 'unread').mockResolvedValue({ residents: [], house: null });
    withQueries(<TaskThread task={1} path={path} overview={asResident} events onJump={() => undefined} />);
    const feed = await screen.findByRole('feed');
    expect(feed.textContent).toContain('document reset · Andrew: Documents reset by the witness: doc-to-pr version 3 → 3. Detached: github:pr/236');
    expect(feed.textContent).toContain('1.2 1.2/q1 withdrawn · platform: Withdrawn by the document reset');
  });
});

describe('a step a reset removed (sunna#206)', () => {
  it('shows a cancelled step as cancelled, naming the reset, with its history', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resetTaskPage);
    withQueries(<ActivityPage number={1} actId="1.2" names={names} overview={overview} />);
    expect(await screen.findByText('Cancelled')).toBeTruthy();
    expect(screen.getByText("Cancelled by the document reset of 2026-12-10 (onto current flow): Lily's coder's work on it stopped there, and a later move on it is refused.")).toBeTruthy();
    expect(screen.getByText(/1\.2 cancelled · Andrew: Cancelled by the document reset/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'More moves' })).toBeNull();
  });

  it("opens a question the reset withdrew on the question's own page, by its citation", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resetTaskPage);
    withQueries(<ActivityPage number={1} actId="1.2/q1" names={names} overview={overview} />);
    expect((await screen.findAllByText(/Withdrawn by the document reset of 2026-12-10 \(onto current flow\); the lean stands\./)).length).toBeGreaterThan(0);
    expect(screen.getByText('Withdrawn')).toBeTruthy();
    expect(screen.queryByText('Cancelled')).toBeNull();
  });

  it('keeps the refusal of a late move once the page reads the step gone', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValueOnce(resolveTaskPage).mockResolvedValue(resetTaskPage);
    const move = vi.spyOn(api, 'queueMove').mockRejectedValue(refusal('sunna_queue_step_cancelled', '1.2 was cancelled by the document reset of 2026-12-10 (onto current flow)'));
    withQueries(<ActivityPage number={1} actId="1.2" names={names} overview={overview} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Finish…' }));
    fireEvent.click(screen.getByRole('button', { name: 'Finish' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(1, '1.2', 'finish', expect.anything()));
    expect(await screen.findByText('Cancelled')).toBeTruthy();
    expect(screen.getByText('1.2 was cancelled by the document reset of 2026-12-10 (onto current flow)')).toBeTruthy();
  });

  it('finds the newest reset that removed an id', () => {
    expect(removedBy([documentReset], '1.2')?.how).toBe('cancelled');
    expect(removedBy([documentReset], '1.3')?.how).toBe('replaced');
    expect(removedBy([documentReset], '1.9')).toBeNull();
  });
});

describe('resolve-conflicts and the merge facts (sunna#198, #201 to #204)', () => {
  it("draws resolve-conflicts in its own layer and names the task's template version", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    expect(await screen.findByRole('button', { name: /^layer 2 of 3, resolve-conflicts, .+, active: 1\.2 Resolve conflicts$/ })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Show more' }));
    expect(screen.getByText(/from the doc-to-pr template, version 3/)).toBeTruthy();
  });

  it('shows the latest fact beside resolve-conflicts, with the bounce count, and every fact below', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(resolveTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    expect(await screen.findByText('Beside 1.2 Resolve conflicts · Bounce count 1')).toBeTruthy();
    // The latest is a re-run: the server's words name its head and that it is the head's one re-run (sunna#201); the client adds none.
    expect(screen.getAllByText("2222222's failed Actions jobs re-run (runs 9001, 9002): the head's one re-run (sunna#201).")).toHaveLength(2);
    expect(screen.queryByText(/Re-ran the failed checks/)).toBeNull();
    // The return before it: the head that lost approval and its base, the base it failed against, the new head.
    expect(screen.getByText('Every return, refusal and re-run · 2')).toBeTruthy();
    expect(screen.getByText('Lost approval: 1111111, approved on b0b0b0b.')).toBeTruthy();
    expect(screen.getByText('Failed against b1b1b1b.')).toBeTruthy();
    expect(screen.getByText('New head awaiting review: 2222222 on b1b1b1b.')).toBeTruthy();
    expect(screen.getByText('Merged ahead of it: github:pr/233.')).toBeTruthy();
  });

  it("shows the latest on resolve-conflicts' own page", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(rangeDiffTaskPage);
    withQueries(<ActivityPage number={1} actId="1.2" names={names} overview={overview} />);
    expect(await screen.findByText('github:pr/236 returned: a conflict')).toBeTruthy();
    expect(screen.getByText(conflictFact.words as string)).toBeTruthy();
    expect(screen.getByText('Bounce count: 1.')).toBeTruthy();
  });

  it("says an escalated pull request so, with the witness's question beside it", async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(escalatedTaskPage);
    withQueries(<TaskPage number={1} names={names} overview={overview} />);
    expect(await screen.findByText(/^Escalated to the witness: it is out of the merge pass/)).toBeTruthy();
    expect(screen.getByRole('button', { name: "The witness's question, 1.2/q1: Release github:pr/236 for another try, or handle it by hand? ›" })).toBeTruthy();
    expect(screen.getByText('This return escalated it to the witness instead of reopening resolve-conflicts.')).toBeTruthy();
  });

  it('shows the range-diff as the main evidence on the reviews after resolve-conflicts, and nowhere else', async () => {
    vi.spyOn(api, 'queueTask').mockResolvedValue(rangeDiffTaskPage);
    withQueries(<ActivityPage number={1} actId="1.4" names={names} overview={overview} />);
    expect(await screen.findByText('git range-diff b0b0b0b0000..1111111aaaa b1b1b1b1111..2222222bbbb')).toBeTruthy();
    expect(screen.getByText('Approved 1111111 on b0b0b0b · now 2222222 on b1b1b1b')).toBeTruthy();
    cleanup();
    withQueries(<ActivityPage number={1} actId="1.1" names={names} overview={overview} />);
    await screen.findByRole('heading', { name: 'Implement with maintained docs' });
    expect(screen.queryByText(/git range-diff/)).toBeNull();
  });
});

describe('the document screen on a review after resolve-conflicts (sunna#202, #204)', () => {
  it('shows the latest fact and the range-diff once the review is opened', async () => {
    vi.spyOn(api, 'documentContext').mockResolvedValue(prReviewDocContext);
    vi.spyOn(api, 'queue').mockResolvedValue(overview);
    withQueries(<DocumentScreen citation="github:pr/236" onBack={() => undefined} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(await screen.findByText('github:pr/236 returned: a conflict')).toBeTruthy();
    expect(screen.getByText('git range-diff b0b0b0b0000..1111111aaaa b1b1b1b1111..2222222bbbb')).toBeTruthy();
  });

  it('shows neither when the task is not on the resolve-conflicts version', async () => {
    vi.spyOn(api, 'documentContext').mockResolvedValue({ ...prReviewDocContext, merge: null });
    vi.spyOn(api, 'queue').mockResolvedValue(overview);
    withQueries(<DocumentScreen citation="github:pr/236" onBack={() => undefined} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(screen.queryByText(/git range-diff/)).toBeNull();
  });
});

describe('the words for task #56', () => {
  it('heads each kind of fact, a refusal never as a return', () => {
    expect(factHeading(conflictFact)).toBe('github:pr/236 returned: a conflict');
    expect(factHeading({ ...conflictFact, kind: 'refusal', reason: 'checks_not_green' })).toBe('github:pr/236 not merged: checks not green yet');
    expect(factHeading(rerunFact)).toBe('github:pr/236: failed checks re-run');
    expect(factLines(rerunFact)).toEqual([]);
    expect(factHeading({ ...conflictFact, kind: 'lapsed', pr: null })).toBe('Its pull request: approvals lapsed');
    expect(factLines({ ...conflictFact, bounces: null })).not.toContain('Bounce count: 1.');
    expect(factLines({ ...conflictFact, new_head: null })).toContain('No new head yet.');
    expect(factLines({ ...conflictFact, kind: 'refusal', reason: 'head_mismatch', head: '4444444dddd', approved_head: '1111111aaaa', new_head: null })).toEqual([
      'Head read: 4444444; approved: 1111111, approved on b0b0b0b.',
      'Failed against b1b1b1b.',
      'Merged ahead of it: github:pr/233.',
      'Bounce count: 1.',
    ]);
  });

  it("writes the platform's merge rows and a reset in the history", () => {
    const row = { act_id: '1.2', pin: null, note: 'x', actor_kind: 'platform', actor_id: null };
    expect(historyLine({ ...row, what: 'returned', outcome: 'failing_checks' }, names)).toBe('1.2 returned (failing checks) · platform: x');
    expect(historyLine({ ...row, what: 'merge refused', outcome: 'head_mismatch' }, names)).toBe('1.2 merge refused (head mismatch) · platform: x');
    expect(historyLine({ ...row, act_id: null, what: 'reset', outcome: 'template', actor_kind: 'witness', actor_id: 'a1' }, names)).toBe('template reset · Andrew: x');
  });

  it('offers resolve-conflicts as a type, held by a Claude Code or nobody yet, like an implement', () => {
    expect(TYPES).toContain('resolve-conflicts');
    const members = [
      { assignee: 'witness:a1', kind: 'witness', name: 'Andrew' },
      { assignee: 'resident:r1', kind: 'resident', name: 'Lily', builder: true },
    ];
    expect(holderChoices(members, 'resolve-conflicts').map((c) => c.value)).toEqual(['coder:r1', 'unknown']);
  });

  it('shows the range-diff only on a pr review after resolve-conflicts', () => {
    const layers = rangeDiffTaskPage.layers;
    expect(showsRangeDiff(layers, layers[2][0])).toBe(true);
    expect(showsRangeDiff(layers, layers[0][0])).toBe(false);
  });
});
