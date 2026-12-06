import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { WorkLine } from '../../api/types';
import { Routed } from '../state/Routed';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE, type Space } from './space';
import { activity, oldServer, pausedHere, twoRuns } from './storyData';
import { RunNow } from './TaskPage';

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
