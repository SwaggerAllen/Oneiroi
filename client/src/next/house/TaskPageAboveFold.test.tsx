import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { DocumentContext, QueueTaskPage } from '../../api/types';
import * as css from '../settings/settings.css';
import { Routed } from '../state/Routed';
import { NO_ACTIONS } from './actionList';
import { DocumentScreen } from './DocumentScreen';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE } from './space';
import {
  checkinHolder,
  checkinOther,
  checkinWitness,
  completeOther,
  completeWitness,
  contraryContext,
  contraryPage,
  coderReadyHers,
  coderReadyOther,
  coderReadyWitness,
  heldByQuestionPage,
  heldReviewContext,
  heldReviewPage,
  holderActivePage,
  holderReadyPage,
  listeningPage,
  markedAnswerer,
  markedHolder,
  markedMarker,
  noListContext,
  noListPage,
  noPrOther,
  noPrReviewer,
  noPrWitness,
  othersStepPage,
  outOfRunsHers,
  outOfRunsWitness,
  overviewAs,
  proceededHolder,
  rereadPage,
  stalePage,
  taskPage,
  taskStories,
  tenLayerPage,
  witnessOnTheirsPage,
  closeWaits,
  markedWaitingWitness,
  completionHeldWitness,
} from './storyData';
import { ActivityPage, TaskPage } from './TaskPage';
import * as w from './work.css';

// Task #198 (client#85, client#53): the task's page above the fold, and
// every action on it, the activity's page, a question's page and the
// document screen's review controls, the server's list for the viewer.
// The screen's examples, by number (screen:next-house, *Task page above
// the fold*).

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const names = { 'witness:a1': 'Andrew', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett', 'coder:r1': "Lily's coder" };
const LILY = 'resident:r1';
const SCARLETT = 'resident:r2';
const ANDREW = 'witness:a1';

function frame(node: ReactNode) {
  return (
    <Routed>
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE), nav: () => {} }}>{node}</QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>
  );
}

/** The task's page read by `me`; each read after the first gives the next page, the last one standing. */
function taskAs(me: string, ...pages: QueueTaskPage[]) {
  const read = vi.spyOn(api, 'queueTask');
  pages.slice(0, -1).forEach((p) => read.mockResolvedValueOnce(p));
  read.mockResolvedValue(pages[pages.length - 1]);
  render(frame(<TaskPage number={pages[0].task.number} names={names} overview={overviewAs(me)} />));
  return read;
}

function activityAs(me: string, page: QueueTaskPage, actId: string) {
  vi.spyOn(api, 'queueTask').mockResolvedValue(page);
  render(frame(<ActivityPage number={page.task.number} actId={actId} names={names} overview={overviewAs(me)} />));
}

function documentAs(context: DocumentContext, page: QueueTaskPage = taskPage) {
  vi.spyOn(api, 'documentContext').mockResolvedValue(context);
  vi.spyOn(api, 'queue').mockRejectedValue(new Error('no queue'));
  vi.spyOn(api, 'householdRead').mockResolvedValue({ path: 'plans/week.md', title: 'Week', content: 'Plans.' } as never);
  vi.spyOn(api, 'queueTask').mockResolvedValue(page);
  render(frame(<DocumentScreen citation={context.citation} onBack={() => undefined} />));
}

const refusal = (meaning: string) => new RequestFailed(422, { kind: 'sunna_queue_question_open', site: 'sunna_queue_question_open', meaning, remedy: null, request_id: 'r1' });

/** The action buttons in a block, in order, by their words. */
const actionsIn = (el: HTMLElement) => Array.from(el.querySelectorAll<HTMLButtonElement>('button[data-action]')).map((b) => b.textContent);

/** A block's actions and reasons, More moves opened: what the two pages must agree on. */
function shown(el: HTMLElement) {
  const more = within(el).queryByRole('button', { name: 'More moves' });
  if (more) fireEvent.click(more);
  const buttons = Array.from(el.querySelectorAll<HTMLButtonElement>('button[data-action]')).map((b) => ({
    label: b.textContent,
    disabled: b.getAttribute('aria-disabled') === 'true',
    reasons: (b.getAttribute('aria-describedby') ?? '')
      .split(' ')
      .filter(Boolean)
      .map((id) => document.getElementById(id)?.textContent),
  }));
  return { buttons, none: within(el).queryByText(NO_ACTIONS) !== null };
}

const before = (a: Element, b: Element) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0;

describe('the task page above the fold (client#85, client#53)', () => {
  it('example 1: a task with a blocker reads title, links, blocker, Now, layers, controls; the links appear once', async () => {
    taskAs(LILY, holderReadyPage);
    const title = await screen.findByRole('heading', { level: 1, name: 'On rivers' });
    const links = screen.getByRole('navigation', { name: 'The task in Work' });
    // On a house task its one task control, Note…, is offered once, in the card under the layers (client#85), so the controls row has nothing to show.
    const order = [title, links, screen.getByRole('region', { name: 'Blockers' }), screen.getByRole('region', { name: 'Now' }), screen.getByRole('region', { name: 'Layers' }), screen.getByRole('region', { name: 'Task note and live runs' })];
    order.slice(1).forEach((el, i) => expect(before(order[i], el)).toBe(true));
    expect(screen.queryByRole('region', { name: 'Controls' })).toBeNull();
    expect(screen.getAllByRole('navigation', { name: 'The task in Work' })).toHaveLength(1);
    expect(screen.getAllByRole('link', { name: /^Chat/ })).toHaveLength(1);
    expect(screen.getAllByRole('link', { name: /^Records/ })).toHaveLength(1);
    expect(screen.getAllByRole('link', { name: /^Questions/ })).toHaveLength(1);
    expect(screen.getAllByRole('link', { name: /^History/ })).toHaveLength(1);
    // A house task has no History card: its history is read in its thread.
    expect(screen.queryByText(/^History ·/)).toBeNull();
  });

  it('example 2: her ready step has Take; pressing it makes the step active on the page, and Finish… becomes the primary', async () => {
    const move = vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
    const read = taskAs(LILY, holderReadyPage, holderActivePage);
    const block = await screen.findByLabelText('Now 1.2');
    expect(actionsIn(block)).toEqual(['Ask a question…', 'Block…', 'Take']);
    const take = within(block).getByRole('button', { name: 'Take' });
    expect(take.className).toContain(css.primary);
    fireEvent.click(take);
    await waitFor(() => expect(move).toHaveBeenCalledWith(1, '1.2', 'take', {}));
    await waitFor(() => expect(read).toHaveBeenCalledTimes(2));
    const finish = await within(screen.getByLabelText('Now 1.2')).findByRole('button', { name: 'Finish…' });
    expect(finish.className).toContain(css.primary);
    expect(actionsIn(screen.getByLabelText('Now 1.2'))).toEqual(['Ask a question…', 'Block…', 'Finish…']);
    expect(screen.getByRole('heading', { name: /^Now: 1\.2 Draft the second part · Lily · active$/ })).toBeTruthy();
  });

  it("example 3: her step held by its question: Finish… disabled with the server's words naming q1 and its answerer, read on focus, and Skip with the same", async () => {
    taskAs(LILY, heldByQuestionPage);
    const block = await screen.findByLabelText('Now 1.2');
    const finish = within(block).getByRole('button', { name: 'Finish…' });
    expect(finish.getAttribute('aria-disabled')).toBe('true');
    // Held, the primary action reads disabled: never the primary fill.
    expect(finish.className).not.toContain(css.primary);
    expect(finish.className).toContain(css.secondary);
    const reason = document.getElementById(finish.getAttribute('aria-describedby') ?? '');
    expect(reason?.textContent).toBe(closeWaits('1.2', '1.2/q1', 'Andrew'));
    finish.focus();
    expect(document.activeElement).toBe(finish);
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    const skip = within(block).getByRole('button', { name: 'Skip' });
    expect(skip.getAttribute('aria-disabled')).toBe('true');
    expect(skip.getAttribute('aria-describedby')).toBe(finish.getAttribute('aria-describedby'));
    // A press that the list holds does nothing.
    const move = vi.spyOn(api, 'queueMove');
    fireEvent.click(finish);
    expect(within(block).queryByLabelText('Why')).toBeNull();
    expect(move).not.toHaveBeenCalled();
  });

  it("example 4: another member on the holder's active step sees the read-only line, Open document and Open step ›, and no moves, on both pages", async () => {
    taskAs(SCARLETT, othersStepPage);
    const block = await screen.findByLabelText('Now 1.2');
    expect(within(block).getByText("1.2 is Lily's")).toBeTruthy();
    expect(within(block).getByRole('link', { name: 'Open document' })).toBeTruthy();
    expect(within(block).getByRole('link', { name: 'Open step ›' })).toBeTruthy();
    for (const name of ['Finish…', 'Block…', 'Skip', 'Assign…', 'More moves']) expect(within(block).queryByRole('button', { name })).toBeNull();
    cleanup();
    activityAs(SCARLETT, othersStepPage, '1.2');
    const stands = await screen.findByRole('region', { name: 'Where it stands' });
    expect(within(stands).getByText("1.2 is Lily's")).toBeTruthy();
    expect(within(stands).getByRole('link', { name: 'Open document' })).toBeTruthy();
    expect(actionsIn(stands)).toEqual([]);
  });

  it("example 5: a witness on a resident's ready step has Take, Block…, and Skip and Assign… under More moves", async () => {
    taskAs(ANDREW, witnessOnTheirsPage);
    const block = await screen.findByLabelText('Now 1.2');
    expect(actionsIn(block)).toEqual(['Ask a question…', 'Block…', 'Take']);
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    expect(actionsIn(within(block).getByLabelText('More moves'))).toEqual(['Skip', 'Assign…']);
  });

  it('example 6: her coder\'s ready step: she and a witness see Take and Hand it over for her, as the list says; another member neither', async () => {
    taskAs(LILY, coderReadyHers);
    let block = await screen.findByLabelText('Now 1.2');
    expect(within(block).getByRole('button', { name: 'Take' })).toBeTruthy();
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    expect(actionsIn(within(block).getByLabelText('More moves'))).toEqual(['Hand it over for her']);
    cleanup();
    taskAs(ANDREW, coderReadyWitness);
    block = await screen.findByLabelText('Now 1.2');
    expect(within(block).getByRole('button', { name: 'Take' })).toBeTruthy();
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    expect(within(block).getByRole('button', { name: 'Hand it over for her' })).toBeTruthy();
    cleanup();
    taskAs(SCARLETT, coderReadyOther);
    block = await screen.findByLabelText('Now 1.2');
    expect(within(block).queryByRole('button', { name: 'Take' })).toBeNull();
    expect(within(block).queryByRole('button', { name: 'Hand it over for her' })).toBeNull();
  });

  it("example 7: a witness's held review still opens with Review ›, its reason beside it, and the document screen holds every decision with the same words", async () => {
    taskAs(ANDREW, heldReviewPage);
    const block = await screen.findByLabelText('Now 1.2');
    const review = within(block).getByRole('link', { name: 'Review ›' });
    expect(review.getAttribute('href')).toContain('lily');
    expect(review.getAttribute('aria-disabled')).toBeNull();
    expect(document.getElementById(review.getAttribute('aria-describedby') ?? '')?.textContent).toBe(closeWaits('1.2', '1.2/q1', 'Lily'));
    cleanup();
    documentAs(heldReviewContext, heldReviewPage);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    for (const name of ['Approve', 'Waive', 'Ask for changes', 'Decline']) {
      const b = screen.getByRole('button', { name });
      expect(b.getAttribute('aria-disabled')).toBe('true');
      expect(document.getElementById(b.getAttribute('aria-describedby') ?? '')?.textContent).toBe(closeWaits('1.2', '1.2/q1', 'Lily'));
    }
  });

  it('example 8: a merge review naming no pull request: its link disabled ("slot:pr is empty"), Attach PR for whoever may attach, and nobody else', async () => {
    taskAs(SCARLETT, noPrReviewer);
    let block = await screen.findByLabelText('Now 1.2');
    const link = within(block).getByRole('button', { name: 'Review ›' });
    expect(link.getAttribute('aria-disabled')).toBe('true');
    expect(document.getElementById(link.getAttribute('aria-describedby') ?? '')?.textContent).toBe('slot:pr is empty');
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    expect(within(block).getByRole('button', { name: 'Attach PR' })).toBeTruthy();
    cleanup();
    taskAs(ANDREW, noPrWitness);
    block = await screen.findByLabelText('Now 1.2');
    expect(within(block).getByRole('button', { name: 'Open document' }).getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    fireEvent.click(within(block).getByRole('button', { name: 'Attach PR' }));
    expect(within(block).getByRole('button', { name: 'Attach the PR' })).toBeTruthy();
    cleanup();
    taskAs(LILY, noPrOther);
    block = await screen.findByLabelText('Now 1.2');
    expect(within(block).queryByRole('button', { name: 'Attach PR' })).toBeNull();
    expect(within(block).queryByRole('button', { name: 'More moves' })).toBeNull();
  });

  it("example 9: marked questionable: the mark is the first blocker, the holder's Take held by its words and Block… still works; the answerer's and the marker's moves; after Proceed, Take", async () => {
    taskAs(LILY, markedHolder);
    const blockers = await screen.findByRole('region', { name: 'Blockers' });
    expect(within(blockers).getByLabelText('Questionable')).toBeTruthy();
    const block = screen.getByLabelText('Now 1.2');
    const take = within(block).getByRole('button', { name: 'Take' });
    expect(take.getAttribute('aria-disabled')).toBe('true');
    expect(document.getElementById(take.getAttribute('aria-describedby') ?? '')?.textContent).toBe('Questionable — Scarlett asked Is this still wanted?: the task is marked questionable, so its work waits, every decision and waiver among it, until the mark is answered or withdrawn (sunna#230)');
    expect(within(block).getByRole('button', { name: 'Block…' }).getAttribute('aria-disabled')).toBeNull();
    cleanup();

    const sent = vi.spyOn(api, 'queueAction').mockResolvedValue({ ok: true });
    taskAs(ANDREW, markedAnswerer);
    const mark = await screen.findByLabelText('Questionable');
    expect(actionsIn(mark)).toEqual(['Proceed', 'Proceed, revised', 'Drop', 'Refer', 'Add a concern']);
    fireEvent.click(within(mark).getByRole('button', { name: 'Proceed' }));
    fireEvent.click(within(mark).getByRole('button', { name: 'Say why first' }));
    expect(sent).not.toHaveBeenCalled();
    fireEvent.change(within(mark).getByLabelText('Reason'), { target: { value: 'Still wanted.' } });
    fireEvent.click(within(mark).getByRole('button', { name: 'Confirm proceed' }));
    await waitFor(() => expect(sent).toHaveBeenCalledWith({ action: 'mark_answer', task: 1, answer: 'proceed', note: 'Still wanted.' }));
    cleanup();

    taskAs(SCARLETT, markedMarker);
    expect(actionsIn(await screen.findByLabelText('Questionable'))).toEqual(['Add a concern', 'Withdraw']);
    cleanup();

    taskAs(LILY, proceededHolder);
    const after = await screen.findByLabelText('Now 1.2');
    expect(within(after).getByRole('button', { name: 'Take' }).getAttribute('aria-disabled')).toBeNull();
    expect(screen.queryByLabelText('Questionable')).toBeNull();
  });

  it('example 10: out of runs: her Reopen… disabled saying a witness gives the runs back; the witness has Give the runs back, and pressing it sends it', async () => {
    taskAs(LILY, outOfRunsHers);
    const block = await screen.findByLabelText('Now 1.2');
    const reopen = within(block).getByRole('button', { name: 'Reopen…' });
    expect(reopen.getAttribute('aria-disabled')).toBe('true');
    expect(document.getElementById(reopen.getAttribute('aria-describedby') ?? '')?.textContent).toMatch(/^1\.2 ran out of runs: a witness gives the runs back on its task/);
    cleanup();

    vi.spyOn(api, 'work').mockResolvedValue({ activity_runs: [{ act: '1.2', runs: 20 }], runs_an_activity: 20 } as never);
    const move = vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
    taskAs(ANDREW, outOfRunsWitness);
    const his = await screen.findByLabelText('Now 1.2');
    fireEvent.click(within(his).getByRole('button', { name: 'More moves' }));
    fireEvent.click(within(his).getByRole('button', { name: 'Give the runs back' }));
    expect(await within(his).findByText('20 of 20 runs since it last moved; out of runs, so blocked.')).toBeTruthy();
    fireEvent.click(within(within(his).getByLabelText('Give the runs back')).getByRole('button', { name: 'Give the runs back' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(1, '1.2', 'runs_back', { note: undefined }));
    expect(await within(his).findByText('Draft the second part has its runs back and is open again.')).toBeTruthy();
  });

  it('example 12: her listening step has Finish… enabled, saying it ends the listening, and finishing sends it', async () => {
    const move = vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
    taskAs(LILY, listeningPage);
    const block = await screen.findByLabelText('Now 1.2');
    const finish = within(block).getByRole('button', { name: 'Finish…' });
    expect(finish.getAttribute('aria-disabled')).toBeNull();
    expect(within(block).getByText('Finish ends the listening.')).toBeTruthy();
    fireEvent.click(finish);
    expect(within(block).getByText('This ends the listening.')).toBeTruthy();
    fireEvent.click(within(within(block).getByLabelText('Finish')).getByRole('button', { name: 'Finish' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith(1, '1.2', 'finish', { note: undefined }));
  });

  it('example 13: a stale page: the refused press shows the refusal where it was pressed, the page reads again, and Finish… is disabled with that reason', async () => {
    const words = closeWaits('1.2', '1.2/q1', 'Andrew');
    const move = vi.spyOn(api, 'queueMove').mockRejectedValue(refusal(words));
    const read = taskAs(LILY, stalePage, rereadPage);
    const block = await screen.findByLabelText('Now 1.2');
    fireEvent.click(within(block).getByRole('button', { name: 'Finish…' }));
    fireEvent.click(within(within(block).getByLabelText('Finish')).getByRole('button', { name: 'Finish' }));
    await waitFor(() => expect(move).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(read).toHaveBeenCalledTimes(2));
    const after = screen.getByLabelText('Now 1.2');
    await waitFor(() => expect(within(after).getByRole('button', { name: 'Finish…' }).getAttribute('aria-disabled')).toBe('true'));
    // The refusal where it was pressed, and the reason under the button: the same words.
    expect(within(after).getAllByText(words).length).toBe(2);
  });

  it('example 15: the client decides nothing: a list that disagrees with the holder and state is what all four pages show; with no list they show none and say so', async () => {
    taskAs(SCARLETT, contraryPage);
    expect(actionsIn(await screen.findByLabelText('Now 1.2'))).toEqual(['Finish…']);
    cleanup();
    activityAs(SCARLETT, contraryPage, '1.2');
    expect(actionsIn(await screen.findByRole('region', { name: 'Where it stands' }))).toEqual(['Finish…']);
    cleanup();
    activityAs(SCARLETT, contraryPage, '1.2/q1');
    expect(await screen.findByLabelText('Your answer')).toBeTruthy();
    expect(screen.queryByText('Andrew answers it.')).toBeNull();
    cleanup();
    documentAs(contraryContext);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(screen.getByRole('button', { name: 'Say why first' })).toBeTruthy();
    for (const name of ['Waive', 'Ask for changes', 'Decline']) expect(screen.queryByRole('button', { name })).toBeNull();
    cleanup();

    taskAs(ANDREW, noListPage);
    const block = await screen.findByLabelText('Now 1.2');
    expect(within(block).getByText(NO_ACTIONS)).toBeTruthy();
    expect(actionsIn(block)).toEqual([]);
    expect(within(screen.getByRole('region', { name: 'Controls' })).getByText(NO_ACTIONS)).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Drop|Archive|New activity/ })).toBeNull();
    cleanup();
    activityAs(ANDREW, noListPage, '1.2');
    expect(within(await screen.findByRole('region', { name: 'Where it stands' })).getByText(NO_ACTIONS)).toBeTruthy();
    cleanup();
    activityAs(ANDREW, noListPage, '1.2/q1');
    expect(await screen.findByText(NO_ACTIONS)).toBeTruthy();
    expect(screen.queryByLabelText('Your answer')).toBeNull();
    cleanup();
    documentAs(noListContext);
    fireEvent.click(await screen.findByRole('button', { name: 'Review' }));
    expect(screen.getByText(NO_ACTIONS)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Approve' })).toBeNull();
  });

  for (const story of taskStories)
    it(`example 16: the Now block and the activity's page show the same actions with the same reasons (${story.name})`, async () => {
      taskAs(story.me, story.page);
      const now = shown(await screen.findByLabelText(`Now ${story.step}`));
      cleanup();
      activityAs(story.me, story.page, story.step);
      const there = shown(await screen.findByRole('region', { name: 'Where it stands' }));
      expect(there).toEqual(now);
    });

  it("example 17: a complete task: a witness sees the line, then the last layer's steps with Reopen…, enabled or disabled with the server's reason; a member who is not the owner the line alone", async () => {
    taskAs(ANDREW, completeWitness);
    const now = await screen.findByRole('region', { name: 'Now' });
    expect(within(now).getByText('Nothing is open: the task is complete')).toBeTruthy();
    expect(within(screen.getByLabelText('Last layer 1.2')).getByRole('button', { name: 'Reopen…' }).getAttribute('aria-disabled')).toBeNull();
    const skipped = screen.getByLabelText('Last layer 1.3');
    const reopen = within(skipped).getByRole('button', { name: 'Reopen…' });
    expect(reopen.getAttribute('aria-disabled')).toBe('true');
    expect(document.getElementById(reopen.getAttribute('aria-describedby') ?? '')?.textContent).toBe('1.3 was skipped after 1.2 was decided: reopen 1.2 first.');
    expect(within(skipped).getByRole('button', { name: 'Move to its own layer' })).toBeTruthy();
    cleanup();
    taskAs(SCARLETT, completeOther);
    const line = await screen.findByText('Nothing is open: the task is complete');
    expect(within(screen.getByRole('region', { name: 'Now' })).queryAllByRole('button')).toHaveLength(0);
    expect(line).toBeTruthy();
  });

  it("example 18: a check-in's blocked reply step: a witness's Reopen and Skip each need a note; its holder has no Reopen on the task page (sunna#261); any other member neither", async () => {
    taskAs(ANDREW, checkinWitness);
    let block = await screen.findByLabelText('Now 4.1');
    fireEvent.click(within(block).getByRole('button', { name: 'Reopen…' }));
    expect(within(block).getByRole('button', { name: 'Say why first' }).getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(within(block).getByRole('button', { name: 'More moves' }));
    fireEvent.click(within(block).getByRole('button', { name: 'Skip' }));
    expect(within(block).getByRole('button', { name: 'Say why first' })).toBeTruthy();
    cleanup();
    taskAs(LILY, checkinHolder);
    block = await screen.findByLabelText('Now 4.1');
    expect(actionsIn(block)).toEqual([]);
    expect(within(block).queryByRole('button', { name: 'Reopen…' })).toBeNull();
    cleanup();
    taskAs(SCARLETT, checkinOther);
    block = await screen.findByLabelText('Now 4.1');
    expect(actionsIn(block)).toEqual([]);
  });

  it('example 19: Stop waiting opens a reason field under its line, saying "Say why first" until he writes one; another member sees the line without it', async () => {
    const unwait = vi.spyOn(api, 'queueTaskUnwait').mockResolvedValue({ ok: true });
    taskAs(ANDREW, taskPage);
    const line = await screen.findByLabelText('Waits on task #2');
    fireEvent.click(within(line).getByRole('button', { name: 'Stop waiting' }));
    const field = within(line).getByLabelText('Why it no longer waits');
    expect(before(within(line).getByText(/^Waits on task #2/), field)).toBe(true);
    fireEvent.click(within(line).getByRole('button', { name: 'Say why first' }));
    expect(unwait).not.toHaveBeenCalled();
    fireEvent.change(field, { target: { value: 'The lakes essay is done.' } });
    const confirm = within(line).getAllByRole('button', { name: 'Stop waiting' }).find((b) => !b.hasAttribute('data-action'))!;
    fireEvent.click(confirm);
    await waitFor(() => expect(unwait).toHaveBeenCalledWith(1, 2, 'The lakes essay is done.'));
    cleanup();
    taskAs(SCARLETT, othersStepPage);
    const theirs = await screen.findByLabelText('Waits on task #2');
    expect(within(theirs).getByText(/^Waits on task #2 On lakes/)).toBeTruthy();
    expect(within(theirs).queryByRole('button')).toBeNull();
  });

  it('example 20: on a ten-layer task with layer 5 open, the list shows "1–4 · done", layers 5 to 9 and "10 · show 1", layer 5 bold', async () => {
    taskAs(ANDREW, tenLayerPage);
    const list = await screen.findByRole('list', { name: 'Layers' });
    // The step lines and folds, without the copy control beside each step line (client#71).
    const lines = within(list).getAllByRole('button', { name: /^(?!Copy citation)/ });
    expect(lines.map((b) => b.textContent?.split(' · ')[0])).toEqual(['1–4', '1.5', '1.6', '1.7', '1.8', '1.9', '10']);
    expect(lines[0].textContent).toBe('1–4 · done · show');
    expect(lines[6].textContent).toBe('10 · show 1');
    expect(lines[1].className).toBe(w.layerLineOpen);
    expect(lines[2].className).toBe(w.layerLine);
    expect(lines[2].getAttribute('aria-label')).toBe('layer 6 of 10, review, Andrew, waiting, gate: 1.6 Step 6');
    fireEvent.click(lines[6]);
    expect(within(list).getByRole('button', { name: /^layer 10 of 10/ })).toBeTruthy();
  });

  it('example 21: on a phone the links scroll sideways and never wrap, and the buttons stack with the primary one last', async () => {
    taskAs(LILY, holderReadyPage);
    const block = await screen.findByLabelText('Now 1.2');
    expect(screen.getByRole('navigation', { name: 'The task in Work' }).className).toBe(w.linksRow);
    const row = within(block).getByRole('button', { name: 'Take' }).parentElement!;
    expect(row.className).toBe(w.moveRow);
    const buttons = Array.from(row.querySelectorAll('button[data-action]'));
    expect(buttons[buttons.length - 1].textContent).toBe('Take');
  });

  it('example 21: on load focus lands on the Now heading when the viewer has an action there, else on the title', async () => {
    taskAs(LILY, holderReadyPage);
    await screen.findByLabelText('Now 1.2');
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole('heading', { level: 2, name: 'Now' })));
    cleanup();
    taskAs(SCARLETT, othersStepPage);
    await screen.findByLabelText('Now 1.2');
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole('heading', { level: 1, name: 'On rivers' })));
  });
});

describe('the task page above the fold: asking and the priority, from the list', () => {
  it("shows Ask a question… from the step's list, and asks beside the step", async () => {
    const ask = vi.spyOn(api, 'askQuestion').mockResolvedValue({ citation: '1.2/q2' });
    taskAs(LILY, holderActivePage);
    const block = await screen.findByLabelText('Now 1.2');
    fireEvent.click(within(block).getByRole('button', { name: 'Ask a question…' }));
    expect(within(block).getByLabelText('Who answers')).toBeTruthy();
    expect(within(block).getByRole('button', { name: 'Write the decision first' }).getAttribute('aria-disabled')).toBe('true');
    expect(ask).not.toHaveBeenCalled();
    cleanup();
    taskAs(SCARLETT, othersStepPage);
    expect(within(await screen.findByLabelText('Now 1.2')).queryByRole('button', { name: 'Ask a question…' })).toBeNull();
  });

  it("gates the priority on the page's own offer, whoever the viewer is (client#59)", async () => {
    taskAs(LILY, { ...holderReadyPage, priority: { offered: true, reason: null } });
    expect(await screen.findByLabelText('Priority')).toBeTruthy();
    cleanup();
    taskAs(SCARLETT, { ...othersStepPage, priority: { offered: false, reason: 'Only a witness or a resident sets it' } });
    await screen.findByLabelText('Now 1.2');
    expect(screen.queryByLabelText('Priority')).toBeNull();
  });
});

describe('the task page above the fold: activity page and the open step', () => {
  it('example 2: the activity page renders the same Now block, its layout kept, with no Open step link of its own', async () => {
    activityAs(LILY, holderActivePage, '1.2');
    const stands = await screen.findByRole('region', { name: 'Where it stands' });
    expect(actionsIn(stands)).toEqual(['Ask a question…', 'Block…', 'Finish…']);
    expect(within(stands).queryByRole('link', { name: 'Open step ›' })).toBeNull();
    expect(screen.getByRole('heading', { level: 1, name: 'Draft the second part' })).toBeTruthy();
  });
});

describe("the wait's banner on the task's page (client#90, client#85)", () => {
  it('sits in Blockers after the mark and before the wait line, above Now, with no Stop waiting of its own; the line keeps its own', async () => {
    taskAs(ANDREW, markedWaitingWitness);
    const blockers = await screen.findByRole('region', { name: 'Blockers' });
    const mark = within(blockers).getByLabelText('Questionable');
    const banner = within(blockers).getByRole('status', { name: 'Task #1 is blocked' });
    const line = within(blockers).getByLabelText('Waits on task #2');
    expect(banner.textContent).toContain('Blocked by #2. Review keeps going');
    expect(before(mark, banner)).toBe(true);
    expect(before(banner, line)).toBe(true);
    expect(before(blockers, screen.getByRole('region', { name: 'Now' }))).toBe(true);
    expect(within(banner).queryByText('Stop waiting…')).toBeNull();
    expect(within(line).getByRole('button', { name: 'Stop waiting' })).toBeTruthy();
    expect(within(blockers).getAllByRole('button', { name: 'Stop waiting' })).toHaveLength(1);
  });

  it('draws a held completion: no open step, the banner saying it completes when the wait clears, and Stop waiting from the list', async () => {
    taskAs(ANDREW, completionHeldWitness);
    const blockers = await screen.findByRole('region', { name: 'Blockers' });
    expect(within(blockers).getByRole('status', { name: 'Task #1 is blocked' }).textContent).toContain('Everything here is done; the task completes when #2 clears.');
    const line = within(blockers).getByLabelText('Waits on task #2');
    expect(within(line).getByRole('button', { name: 'Stop waiting' }).getAttribute('aria-disabled')).toBeNull();
    expect(screen.queryByLabelText(/^Now \d/)).toBeNull();
  });

  it("keeps the banner under the activity page's title, with Stop waiting… leading to the task's page", async () => {
    activityAs(ANDREW, markedWaitingWitness, '1.2');
    const banner = await screen.findByRole('status', { name: 'Task #1 is blocked' });
    expect(before(screen.getByRole('heading', { level: 1 }), banner)).toBe(true);
    expect(within(banner).getByRole('link', { name: 'Stop waiting…' }).getAttribute('href')).toContain('task');
  });
});
