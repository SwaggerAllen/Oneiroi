import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { installApi, fail, type ApiMocks } from '../../stories/mockApi';
import { Routed } from '../state/Routed';
import { SubjectContext, type Subject } from '../state/resident';
import { TaskGates, TemplateGates } from './Gates';
import { dropReady, reviewsDiffer } from './gateText';
import { gatedTaskPage, influencerTaskPage, pluggedOverview, pluginApi, residentGateSheet, residentOverview, settingsHidden } from './pluginStoryData';
import { ActivityPage, TaskPage } from './TaskPage';

// Task #150's gates on the screens (sunna/queue#29, #30, #36; xenia#29).

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };

function mount(node: ReactNode, mocks: ApiMocks = {}) {
  installApi({ ...pluginApi, ...mocks });
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <Routed>
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={WORK}>{node}</SubjectContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const names = { 'witness:a1': 'Andrew', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };

describe('the gate sheet (sunna/queue#29, #30)', () => {
  it("A9: a plugin's suggested review shows on its step as advice, and no review is added until a person applies it with the gate act", async () => {
    const queueGate = vi.fn(() => ({ ok: true as const }));
    mount(<ActivityPage number={1} actId="1.1" names={names} overview={pluggedOverview} />, { queueGate });
    const advice = await screen.findByLabelText('A suggested review');
    expect(advice.textContent).toMatch(/^This plugin suggests a review after it: a review of the draft\. It is advice: a review is added only with the gate act\./);
    expect(screen.getByText('plugin queue.draft@1')).toBeTruthy();
    fireEvent.click(within(advice).getByRole('button', { name: 'Change gates…' }));
    expect(await screen.findByRole('list', { name: 'Its reviews' })).toBeTruthy();
    expect(queueGate).not.toHaveBeenCalled();
  });

  it("A13: a resident is offered no drop, and is told the drop is the witness's and how to ask him", async () => {
    mount(<TaskGates number={1} page={{ ...gatedTaskPage, gates: residentGateSheet }} names={names} overview={residentOverview} startOpen />);
    const row = await screen.findByLabelText('Gate 1.2');
    expect(within(row).queryByRole('button', { name: 'Drop…' })).toBeNull();
    expect(within(row).getByText("Drop: dropping a gate is the witness's alone; ask him with a queue question")).toBeTruthy();
    // Adding is the server's to offer: here it is.
    expect(within(row).getByRole('button', { name: 'Add a gate after' })).toBeTruthy();
  });

  it("A32: dropping influencer's review shows the endorsement consequence in plain words before Save, which needs it shown and a note", async () => {
    const queueGate = vi.fn((_task: number, _gate: unknown) => ({ ok: true as const }));
    mount(<TaskGates number={7} page={influencerTaskPage} names={names} overview={pluggedOverview} startOpen />, { queueGate });
    fireEvent.click(await screen.findByRole('button', { name: 'Drop…' }));
    const sheet = screen.getByLabelText('Drop 7.2');
    const words = within(sheet).getByRole('note', { name: 'What dropping it means' });
    expect(words.textContent).toMatch(/your endorsement/);
    expect(words.textContent).toMatch(/Each interaction still needs your own approval\.$/);
    const save = within(sheet).getByRole<HTMLButtonElement>('button', { name: 'Save the drop' });
    expect(save.disabled).toBe(true);
    // client#47: a note saved for others to read carries "+".
    expect(within(sheet).getByRole('button', { name: 'Add a citation' })).toBeTruthy();
    fireEvent.change(within(sheet).getByLabelText('Why it is dropped'), { target: { value: 'I approve each one anyway' } });
    expect(save.disabled).toBe(false);
    fireEvent.click(save);
    await waitFor(() => expect(queueGate).toHaveBeenCalledWith(7, { change: 'drop', review: '7.2', note: 'I approve each one anyway' }));
  });

  it('A32: Save stays disabled until the consequence has been shown', () => {
    const words = 'Each interaction still needs your own approval.';
    expect(dropReady('a note', words, false)).toBe(false);
    expect(dropReady('a note', words, true)).toBe(true);
    expect(dropReady(' ', words, true)).toBe(false);
    // A gate whose plugin words no consequence needs only its note.
    expect(dropReady('a note', null, false)).toBe(true);
  });

  it("draws each review's state with its actor and note, the one action valid now, and the Dropped list's Add a gate here ending the drop", async () => {
    const queueTemplateGate = vi.fn((_name: string, _gate: unknown) => ({ ok: true as const }));
    mount(<TemplateGates name="influencer-day" names={names} overview={pluggedOverview} />, { queueTemplateGate });
    fireEvent.click(screen.getByRole('button', { name: 'Change gates…' }));
    const decided = await screen.findByLabelText('Gate 2.1');
    expect(within(decided).getByText('approved by Andrew: reads right')).toBeTruthy();
    expect(within(decided).getByText('Drop: 2.1 already approved; reopen it to change it')).toBeTruthy();
    expect(within(screen.getByLabelText('Gate 3.1')).getByRole('button', { name: 'Drop…' })).toBeTruthy();
    // Waived and skipped: their record, the drop refused in the server's words.
    const waived = screen.getByLabelText('Gate 4.1');
    expect(within(waived).getByText(/^waived by Scarlett .*: covered by 3\.1$/)).toBeTruthy();
    expect(within(waived).getByText(/^Drop: 4\.1 was waived/)).toBeTruthy();
    expect(within(screen.getByLabelText('Gate 5.1')).getByText(/^skipped by Andrew.*: not today$/)).toBeTruthy();
    // Guarding a done gated activity: drop and add in front of it refused.
    const ran = screen.getByLabelText('Gate 6.1');
    expect(within(ran).getByText('Drop: 6.1 already ran')).toBeTruthy();
    expect(within(ran).getByText('Add a gate after: 6.2 already ran; there is nothing in front of it to guard')).toBeTruthy();
    const drop = within(screen.getByRole('list', { name: 'Dropped' })).getByLabelText('Drop d1');
    expect(within(drop).getByText(/^dropped by Andrew .*: a one-line fix$/)).toBeTruthy();
    fireEvent.click(within(drop).getByRole('button', { name: 'Add a gate here' }));
    const add = within(drop).getByLabelText('A gate in front of 7.2');
    const button = within(add).getByRole<HTMLButtonElement>('button', { name: 'Add the gate' });
    expect(button.disabled).toBe(true);
    expect(within(add).getByRole('button', { name: 'Add a citation' })).toBeTruthy();
    fireEvent.change(within(add).getByLabelText('Held by'), { target: { value: 'witness:a1' } });
    fireEvent.change(within(add).getByLabelText('Why it is added'), { target: { value: 'it is no longer small' } });
    fireEvent.click(button);
    await waitFor(() =>
      expect(queueTemplateGate).toHaveBeenCalledWith('influencer-day', {
        change: 'add',
        guards: '7.2',
        spec: { assignee: 'witness:a1', name: 'Review' },
        note: 'it is no longer small',
      }),
    );
  });

  it("shows the gate act's refusal in the server's words", async () => {
    mount(<TaskGates number={7} page={influencerTaskPage} names={names} overview={pluggedOverview} startOpen />, { queueGate: fail(422, '7.2 already approved; reopen it to change it') });
    fireEvent.click(await screen.findByRole('button', { name: 'Add a gate after' }));
    const add = screen.getByLabelText('A gate after 7.2');
    fireEvent.change(within(add).getByLabelText('Held by'), { target: { value: 'resident:r2' } });
    fireEvent.change(within(add).getByLabelText('Why it is added'), { target: { value: 'a second pair of eyes' } });
    fireEvent.click(within(add).getByRole('button', { name: 'Add the gate' }));
    expect(await screen.findByText(/7\.2 already approved; reopen it to change it/)).toBeTruthy();
  });

  it("refuses a house template's save that would change its reviews, naming the gate act (sunna/queue#29)", () => {
    const review = { type: 'review', artifact: 'draft', destination: null, action: null };
    const draft = { type: 'draft' };
    expect(reviewsDiffer([[draft], [review]], [[draft], [review]])).toBe(false);
    expect(reviewsDiffer([[draft], [review]], [[draft], [{ ...draft, type: 'implement' }], [review]])).toBe(false);
    expect(reviewsDiffer([[draft], [review]], [[draft]])).toBe(true);
    expect(reviewsDiffer([[draft], [review]], [[draft], [{ ...review, action: 'merge' }]])).toBe(true);
  });
});

describe("a step's settings (sunna/queue#36)", () => {
  it("A86: the step's holder and the witnesses read its words; another member sees that they are set, and not what they are", async () => {
    mount(<ActivityPage number={1} actId="1.1" names={names} overview={pluggedOverview} />);
    const read = await screen.findByLabelText('Its settings');
    expect(within(read).getByText(/How did the call go\?/)).toBeTruthy();
    cleanup();
    mount(<ActivityPage number={1} actId="1.1" names={names} overview={residentOverview} />, { queueTask: settingsHidden });
    const hidden = await screen.findByLabelText('Its settings');
    expect(within(hidden).getByText(/^set/)).toBeTruthy();
    expect(within(hidden).queryByText(/How did the call go/)).toBeNull();
  });
});

describe('a scheduled task (sunna/checkins#3, #9)', () => {
  it('shows the schedule that opened it, its timing and its expiry, and offers Change gates…', async () => {
    mount(<TaskPage number={7} names={names} overview={pluggedOverview} />, { queueTask: influencerTaskPage });
    const line = await screen.findByLabelText('Its schedule');
    expect(line.textContent).toMatch(/^Opened by the schedule community for 2026-12-29 · scheduled for .* \(America\/Los_Angeles\) · it ends .*, when the next one opens\.$/);
    expect(screen.getByRole('button', { name: 'Change gates…' })).toBeTruthy();
  });

  it('reads a task opened by hand as ordinary, whatever its project', async () => {
    mount(<TaskPage number={1} names={names} overview={pluggedOverview} />, { queueTask: { ...gatedTaskPage, task: { ...gatedTaskPage.task, project: 'check-ins' } } });
    expect(await screen.findByRole('button', { name: 'New activity' })).toBeTruthy();
    expect(screen.queryByLabelText('Its schedule')).toBeNull();
  });
});

