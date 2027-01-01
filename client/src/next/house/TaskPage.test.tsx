import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { WorkLine } from '../../api/types';
import { Routed } from '../state/Routed';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE, type Space } from './space';
import { activity, coderTaskPage, oldServer, overview, pausedHere, twoRuns } from './storyData';
import { ActivityPage, RunNow, TaskPage } from './TaskPage';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const step = activity(1, { assignee: 'resident:r1', view: 'active' });

function runNow(work: WorkLine, space: Space = HOUSE_SPACE) {
  vi.spyOn(api, 'work').mockResolvedValue(work);
  render(
    <Routed>
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <QueueSpaceContext.Provider value={{ space, api, key: queueKey(space), nav: () => {} }}>
          <RunNow a={step} names={{ 'resident:r1': 'Lily' }} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

// The task page's running lines name their run (sunna#169), with her line holding two.
describe('the runs holding a step (sunna#169)', () => {
  it("names the run holding this step by its title, with its turn, and leaves the line's other run out", async () => {
    runNow(twoRuns);
    const line = await screen.findByText(/^Now: Work · #1 · 1\.2 running on Lily's line for /);
    expect(line.textContent).toMatch(/running document_write for .*, 3 rounds, 5 tool calls\.$/);
    expect(screen.queryByText(/2\.1/)).toBeNull();
  });

  it('says a paused run is paused, and stale', async () => {
    runNow(pausedHere);
    const line = await screen.findByText(/^Now: Work · #1 · 1\.2 paused on Lily's line for /);
    expect(line.textContent).toMatch(/; stale: its next turn rereads before going on\.$/);
  });

  it("reads an older server's one run from running_*", async () => {
    runNow(oldServer);
    expect(await screen.findByText(/^Now: 1\.2 running on Lily's line for .*Its turn began/)).toBeTruthy();
  });

  it("shows a house run on no succession workspace's task of the same number", async () => {
    runNow(twoRuns, { kind: 'succession', residentId: 'r1', workspaceId: 'w1' });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByText(/^Now:/)).toBeNull();
  });
});

function page(node: ReactNode) {
  vi.spyOn(api, 'queueTask').mockResolvedValue(coderTaskPage);
  render(
    <Routed>
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE), nav: () => {} }}>{node}</QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'coder:r1': "Lily's coder" };

// Her coder on a step (sunna#218, #219): its binding, a limit's source, and each delegated run.
describe("her coder's steps (sunna#218, #219)", () => {
  it("says where a bound step's handoff stands, with the conversation's title and runtime", async () => {
    page(<ActivityPage number={1} actId="1.2" names={names} overview={overview} />);
    expect(await screen.findByText('read in turn t-118 (On rivers: the client · Claude Code)')).toBeTruthy();
  });

  it("falls back to the binding's state when the server gives no words, and names a limit's source turn and reset", async () => {
    page(<ActivityPage number={1} actId="1.3" names={names} overview={overview} />);
    expect(await screen.findByText('bound to a live conversation (On rivers: the docs · Claude Code)')).toBeTruthy();
    expect(screen.getByText(/^Blocked by Claude Code's usage limit in turn t-121; resets /)).toBeTruthy();
    expect(screen.queryByRole('list', { name: 'Delegated runs' })).toBeNull();
  });

  it('lists each delegated run: runtime, model, outcome or running, times, worktree, and its brief and final message folded', async () => {
    page(<ActivityPage number={1} actId="1.2" names={names} overview={overview} />);
    const runs = await screen.findByRole('list', { name: 'Delegated runs' });
    const [done, running] = within(runs).getAllByRole('listitem');
    expect(within(done).getByText(/^Codex · gpt-6\.3-astra · done · started .*, ended /)).toBeTruthy();
    expect(within(done).getByText('from turn t-118 · worktree ~/Oneiroi/lily-code/wt-1-2-client')).toBeTruthy();
    fireEvent.click(within(done).getByText('Final message'));
    expect(within(done).getByText(/^Done: three files/)).toBeTruthy();
    expect(within(running).getByText(/^Codex · model not reported · running · started /)).toBeTruthy();
    expect(within(running).queryByText('Final message')).toBeNull();
  });

  it("shows each open step's coder facts in its Now block on the task's page", async () => {
    page(<TaskPage number={1} names={names} overview={overview} />);
    const built = await screen.findByLabelText('Now 1.2');
    expect(within(built).getByRole('list', { name: 'Delegated runs' })).toBeTruthy();
    expect(within(screen.getByLabelText('Now 1.3')).getByText(/usage limit in turn t-121/)).toBeTruthy();
    // Said once: the open layer's steps are not repeated below.
    expect(screen.queryByLabelText('Build it: her coder')).toBeNull();
  });
});
