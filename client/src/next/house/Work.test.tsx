import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import { Routed } from '../state/Routed';
import { defaultHolders } from './queueText';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE } from './space';
import { householdRunsSet, oldServer, overview, overrun, twoRuns } from './storyData';
import { HouseholdRuns, LineStatus, NewTask } from './Work';
import { RequestFailed } from '../../api/client';
import type { WorkLine } from '../../api/types';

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
    expect(optionsOf('Builder')).toEqual(['Automatic (your coder)', "Lily's coder", 'nobody yet']);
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
    expect(defaultHolders(three, 'resident:r1')).toEqual({ author: 'resident:r1', peer: 'resident:r2', witness: 'witness:a1', builder: 'coder:r1' });
    // A witness owner: two residents other than the author, so no reviewer and no builder by default.
    expect(defaultHolders(three, 'witness:a1')).toEqual({ author: 'witness:a1', peer: 'unknown', witness: 'witness:a1', builder: 'unknown' });
  });
});

// Her line on the house queue with two runs (sunna#265, #166, #169).
function line(work: WorkLine, witness = true) {
  vi.spyOn(api, 'work').mockResolvedValue(work);
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <LineStatus residentId="r1" name="Lily" witness={witness} />
    </QueryClientProvider>,
  );
}

describe("her line's runs (sunna#169)", () => {
  afterEach(() => vi.restoreAllMocks());

  it('lists each live run apart, by title and activity, the paused one marked stale', async () => {
    line(twoRuns);
    const runs = await screen.findByRole('list', { name: "Lily's live runs" });
    const items = within(runs).getAllByRole('listitem').map((li) => li.textContent);
    expect(items).toHaveLength(2);
    expect(items[0]).toMatch(/^Work · #1 · 1\.2, running for /);
    expect(items[1]).toMatch(/^Work · #2 · 2\.1, paused for .*; stale: its next turn rereads before going on$/);
    expect(screen.getByText("Lily's line: 2 runs live")).toBeTruthy();
    expect(screen.getByText("Up to 2 runs at once (the household's limit is 3, across all its residents); 3 live across the household now.")).toBeTruthy();
    expect(screen.queryByText(/Overrun/)).toBeNull();
  });

  it('shows an overrun past the cap when there is one (sunna#166)', async () => {
    line(overrun);
    expect(await screen.findByText('Overrun past the cap: $0.12.')).toBeTruthy();
    expect(screen.getByText(/no household limit set/)).toBeTruthy();
  });

  it("reads an older server's one run from running_*, with no N to set", async () => {
    line(oldServer);
    expect(await screen.findByText(/^Lily's line: 1\.2 of task #1, running for /)).toBeTruthy();
    expect(screen.queryByLabelText('Runs at once (N)')).toBeNull();
  });

  it('lets a witness set N with a note, and a resident only read it (sunna#162)', async () => {
    const set = vi.spyOn(api, 'setWorkParallel').mockResolvedValue(undefined);
    line(twoRuns);
    const n = await screen.findByLabelText('Runs at once (N)');
    const button = screen.getByRole('button', { name: 'Set' });
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(n, { target: { value: '3' } });
    fireEvent.change(within(screen.getByRole('group', { name: 'Runs at once' })).getByLabelText('Why (a note)'), { target: { value: 'two essays at once' } });
    fireEvent.click(button);
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', 3, 'two essays at once'));
    cleanup();
    line(twoRuns, false);
    await screen.findByText(/Up to 2 runs at once/);
    expect(screen.queryByLabelText('Runs at once (N)')).toBeNull();
  });

  it("shows her coder's caps beneath N for anyone; a witness sets both, a resident only reads them (sunna#215)", async () => {
    const set = vi.spyOn(api, 'setClaudeCodeCaps').mockResolvedValue(undefined);
    line(twoRuns);
    expect(await screen.findByText('Her Claude Code at once (code and docs steps): code: 4 of 4 (120.8, 121.9, 123.8, 124.8), not counting 198.8 (waiting on input); docs: 1 of 4 (126.5); waiting for code: 125.8.')).toBeTruthy();
    const group = screen.getByRole('group', { name: "Her coder's caps" });
    const button = within(group).getByRole('button', { name: 'Set caps' });
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(within(group).getByLabelText('Code steps at once'), { target: { value: '6' } });
    fireEvent.click(button);
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', 6, 4, ''));
    cleanup();
    line(twoRuns, false);
    await screen.findByText(/waiting for code: 125\.8/);
    expect(screen.queryByLabelText('Code steps at once')).toBeNull();
  });

  it("reads an older server's line with no caps to show", async () => {
    line(oldServer);
    await screen.findByText(/^Lily's line: /);
    expect(screen.queryByText(/Her Claude Code at once/)).toBeNull();
  });

  it("shows the server's refusal as it says it, naming the limit", async () => {
    vi.spyOn(api, 'setWorkParallel').mockRejectedValue(new RequestFailed(422, { kind: 'sunna_work_parallel_above_household', meaning: "Above her household's limit: M is 3.", request_id: 'x' }));
    line(twoRuns);
    fireEvent.change(await screen.findByLabelText('Runs at once (N)'), { target: { value: '4' } });
    fireEvent.click(screen.getByRole('button', { name: 'Set' }));
    expect(await screen.findByText("Above her household's limit: M is 3.")).toBeTruthy();
  });
});

// The household's M on the house's Work screen (sunna#265, #179).
function houseRuns(q: QueueOverview, witness = true) {
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE), nav: () => {} }}>
        <HouseholdRuns householdId={q.household_id} parallel={q.parallel!} witness={witness} />
      </QueueSpaceContext.Provider>
    </QueryClientProvider>,
  );
}

describe("the household's M (sunna#179)", () => {
  afterEach(() => vi.restoreAllMocks());

  it('lets a witness set M with a required note, from the floor up to the bound', async () => {
    const set = vi.spyOn(api, 'setHouseholdRuns').mockResolvedValue(undefined);
    houseRuns(overview);
    expect(screen.getByText(/not set, so each resident's line runs on its own, up to the platform's default of 1/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Clear M' })).toBeNull();
    const field = screen.getByLabelText('Runs at once across the house (M)');
    // Two residents and a default of 1: the floor is 2, the bound 4.
    expect(field.getAttribute('min')).toBe('2');
    expect(field.getAttribute('max')).toBe('4');
    const button = screen.getByRole('button', { name: 'Set M' });
    fireEvent.change(field, { target: { value: '3' } });
    // A note is required.
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Why M (a note)'), { target: { value: 'three across the house' } });
    expect((button as HTMLButtonElement).disabled).toBe(false);
    // Out of its bounds, said beside it; the server still names the bound.
    fireEvent.change(field, { target: { value: '5' } });
    expect(screen.getByText('From 2 to 4.')).toBeTruthy();
    fireEvent.change(field, { target: { value: '3' } });
    fireEvent.click(button);
    await waitFor(() => expect(set).toHaveBeenCalledWith('h1', 3, 'three across the house'));
    expect(await screen.findByText('The house runs at most 3 at once.')).toBeTruthy();
  });

  it('clears a set M with a note, back to each line on its own', async () => {
    const set = vi.spyOn(api, 'setHouseholdRuns').mockResolvedValue(undefined);
    houseRuns(householdRunsSet);
    expect(screen.getByText(/Runs at once across the house: 3, the most live across all its residents/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Why M (a note)'), { target: { value: 'back to each her own' } });
    fireEvent.click(screen.getByRole('button', { name: 'Clear M' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('h1', null, 'back to each her own'));
  });

  it("shows the server's refusal as it says it, naming the bound", async () => {
    vi.spyOn(api, 'setHouseholdRuns').mockRejectedValue(new RequestFailed(422, { kind: 'sunna_work_household_runs_below_residents', meaning: "A household's M below its resident count: 2.", request_id: 'x' }));
    houseRuns(overview);
    fireEvent.change(screen.getByLabelText('Runs at once across the house (M)'), { target: { value: '1' } });
    fireEvent.change(screen.getByLabelText('Why M (a note)'), { target: { value: 'one' } });
    fireEvent.click(screen.getByRole('button', { name: 'Set M' }));
    expect(await screen.findByText("A household's M below its resident count: 2.")).toBeTruthy();
  });

  it('lets a resident read M but not set it', () => {
    houseRuns(householdRunsSet, false);
    expect(screen.getByText(/Runs at once across the house: 3/)).toBeTruthy();
    expect(screen.queryByLabelText('Runs at once across the house (M)')).toBeNull();
  });
});

// sunna#173 to #175: her line's read names the setting, and every hold on
// a held run or a rest; "Start work now" only while her free time alone holds.
describe("a resident's line", () => {
  const line = (over: Partial<WorkLine>): WorkLine => ({
    consent: null,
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

  function mount(q: WorkLine) {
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
    expect(await screen.findByText("Lily's line: 29.8 of task #29, running; its next step held, waiting: quiet hours, until 13:30; and her free time")).toBeTruthy();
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
