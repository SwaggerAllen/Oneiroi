import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueOverview, WorkQueue } from '../../api/types';
import { Routed } from '../state/Routed';
import { defaultHolders } from './queueText';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE } from './space';
import { overview } from './storyData';
import { LineStatus, NewTask } from './Work';

afterEach(cleanup);

// The starter doc-to-pr's roles (sunna#150), in a house of a witness and two residents.
const docToPr = {
  name: 'doc-to-pr',
  title: 'A document to a pull request',
  defined_at: '2026-12-01T10:00:00Z',
  layers: [
    [{ name: 'Draft the behavior proposal', type: 'draft', role: 'author', artifact: 'design' }],
    [{ name: 'Resident behavior review', type: 'review', role: 'peer', artifact: 'design' }],
    [{ name: 'Final behavior review', type: 'review', role: 'witness', artifact: 'design' }],
    [{ name: 'Implement with maintained docs', type: 'implement', role: 'builder', artifact: 'pr' }],
  ],
};
const house: QueueOverview = { ...overview, me: 'resident:r1', templates: [docToPr, ...overview.templates] };

function opened(q: QueueOverview) {
  const queueOpenTask = vi.fn(async () => ({ number: 7 }));
  render(
    <Routed>
      <QueryClientProvider client={new QueryClient()}>
        <QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api: { ...api, queueOpenTask }, key: queueKey(HOUSE_SPACE), nav: () => {} }}>
          <NewTask overview={q} citation={null} onBack={() => {}} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
  fireEvent.change(screen.getByLabelText('Title'), { target: { value: 'Rivers' } });
  fireEvent.change(screen.getByLabelText('Done when'), { target: { value: 'It is merged.' } });
  return queueOpenTask;
}

const card = () => screen.getByRole('region', { name: 'Who holds what' });
const optionsOf = (label: string) => Array.from((within(card()).getByLabelText(label) as HTMLSelectElement).options).map((o) => o.text);

describe('who holds what at opening (sunna#150)', () => {
  it('names the automatic holders and sends no roles when nothing changed', async () => {
    const send = opened(house);
    expect(optionsOf('Author (the task owner)')[0]).toBe('Automatic (you)');
    expect(optionsOf('Reviewing resident')[0]).toBe('Automatic (Scarlett)');
    expect(optionsOf('Witness')[0]).toBe('Automatic (Andrew)');
    expect(optionsOf('Builder')).toEqual(['Automatic (your Claude Code)', "Lily's Claude Code", 'nobody yet']);
    fireEvent.click(screen.getByRole('button', { name: 'Open the task' }));
    await waitFor(() => expect(send).toHaveBeenCalledTimes(1));
    const sent = (send.mock.calls[0] as unknown[])[0] as Record<string, unknown>;
    expect(sent.roles).toBeUndefined();
    expect(sent.owner).toBeUndefined();
  });

  it('sends a changed reviewer as roles.peer, and a changed author as the owner', async () => {
    const send = opened({ ...house, me: 'witness:a1' });
    fireEvent.change(within(card()).getByLabelText('Reviewing resident'), { target: { value: 'resident:r2' } });
    fireEvent.change(within(card()).getByLabelText('Author (the task owner)'), { target: { value: 'resident:r1' } });
    fireEvent.click(screen.getByRole('button', { name: 'Open the task' }));
    await waitFor(() => expect(send).toHaveBeenCalledTimes(1));
    const sent = (send.mock.calls[0] as unknown[])[0] as Record<string, unknown>;
    expect(sent.roles).toEqual({ peer: 'resident:r2' });
    expect(sent.owner).toBe('resident:r1');
  });

  it('leaves the author out of the reviewers', () => {
    opened(house);
    expect(optionsOf('Reviewing resident').slice(1)).toEqual(['Scarlett']);
    fireEvent.change(within(card()).getByLabelText('Author (the task owner)'), { target: { value: 'resident:r2' } });
    expect(optionsOf('Reviewing resident')).toEqual(['Automatic (you)', 'Lily']);
  });

  it('is hidden for a template with no roles', () => {
    opened(overview);
    expect(screen.queryByRole('region', { name: 'Who holds what' })).toBeNull();
  });

  it('resolves as the server does', () => {
    const three = overview.members;
    expect(defaultHolders(three, 'resident:r1')).toEqual({ author: 'resident:r1', peer: 'resident:r2', witness: 'witness:a1', builder: 'claude-code:r1' });
    // A witness owner: two residents other than the author, so no reviewer and no builder by default.
    expect(defaultHolders(three, 'witness:a1')).toEqual({ author: 'witness:a1', peer: 'unknown', witness: 'witness:a1', builder: 'unknown' });
  });
});

// sunna#173 to #175: her line's read names the setting, and every hold on
// a held run or a rest; "Start work now" only while her free time alone holds.
describe("a resident's line", () => {
  const line = (over: Partial<WorkQueue>): WorkQueue => ({
    running_since: null,
    running_act: null,
    running_task: null,
    running_key: null,
    progress: null,
    rested: null,
    rested_at: null,
    runs_today: 1,
    runs_a_day: 6,
    activity_runs: [],
    runs_an_activity: 3,
    cut: null,
    budget: null,
    work_in_quiet_hours: 'held',
    held: null,
    ...over,
  });

  function mount(q: WorkQueue) {
    vi.spyOn(api, 'work').mockResolvedValue(q);
    render(
      <Routed>
        <QueryClientProvider client={new QueryClient()}>
          <LineStatus residentId="r1" name="Lily" witness />
        </QueryClientProvider>
      </Routed>,
    );
  }

  afterEach(() => vi.restoreAllMocks());

  it('names every hold on a held run, and the setting', async () => {
    mount(line({ running_act: '29.8', running_task: 29, held: { words: 'waiting: quiet hours, until 13:30; and her free time', quiet_until: '13:30', free_time: true } }));
    expect(await screen.findByText("Lily's line: running 29.8 of task #29; its next step held, waiting: quiet hours, until 13:30; and her free time")).toBeTruthy();
    expect(screen.getByText('Work in quiet hours: held.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Start work now' })).toBeNull();
  });

  it('offers Start work now on her free time alone, never on a quiet hold', async () => {
    mount(line({ rested: 'waiting: quiet hours, until 13:30; and her free time', work_in_quiet_hours: 'held' }));
    expect(await screen.findByText("Lily's line: waiting: quiet hours, until 13:30; and her free time")).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Start work now' })).toBeNull();
    cleanup();
    mount(line({ rested: 'waiting: a free-time pass is underway, and care comes first; work resumes when it closes', work_in_quiet_hours: 'on' }));
    expect(await screen.findByRole('button', { name: 'Start work now' })).toBeTruthy();
    expect(screen.getByText('Work in quiet hours: on.')).toBeTruthy();
  });
});
