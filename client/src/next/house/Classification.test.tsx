import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueTaskPage } from '../../api/types';
import { Routed } from '../state/Routed';
import { Classification, TaskClassification } from './Classification';
import { TaskProject } from './TaskPage';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE, type Space } from './space';
import { overview, task, taskPage } from './storyData';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function show(node: ReactNode, space: Space = HOUSE_SPACE) {
  render(
    <Routed>
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <QueueSpaceContext.Provider value={{ space, api, key: queueKey(space), nav: () => {} }}>{node}</QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

const succession: Space = { kind: 'succession', residentId: 'r1', workspaceId: 'w1' };
const dropped = (restore: QueueTaskPage['restore']): QueueTaskPage => ({ ...taskPage, task: { ...taskPage.task, status: 'dropped' }, restore });

// Priority on the Backlog's card and the task's page (client#59, sunna/queue#16, #46).
describe('priority', () => {
  it("shows a card's level by number and name, and nothing when it has none", () => {
    show(<Classification task={task(1, 'On rivers', { priority: 2 })} labels={overview.labels} names={{}} />);
    expect(screen.getByText('2 Next')).toBeTruthy();
    cleanup();
    show(<Classification task={task(1, 'On rivers', { priority: null })} labels={overview.labels} names={{}} />);
    expect(screen.queryByText(/priority|Next/)).toBeNull();
  });

  it('reads no priority on the page, and whoever the server offers it to sets it there', async () => {
    const sent = vi.spyOn(api, 'queueAction').mockResolvedValue({ ok: true });
    show(<TaskClassification page={{ ...taskPage, task: { ...taskPage.task, priority: null } }} overview={overview} names={{}} />);
    expect(screen.getByText('no priority')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Priority'), { target: { value: '3' } });
    await vi.waitFor(() => expect(sent).toHaveBeenCalledWith({ action: 'task_priority', task: 1, priority: '3' }));
  });

  it("offers the control exactly where the server's offer does, a witness's page included, and shows a succession's task neither priority nor Restore", () => {
    // The server's offer, never the viewer's kind: a witness offered none gets none, a resident offered one gets it.
    show(<TaskClassification page={{ ...taskPage, priority: { offered: false, reason: 'Task 1 is finished' } }} overview={overview} names={{}} />);
    expect(screen.queryByLabelText('Priority')).toBeNull();
    cleanup();
    show(<TaskClassification page={taskPage} overview={{ ...overview, me: 'resident:r1' }} names={{}} />);
    expect(screen.getByLabelText('Priority')).toBeTruthy();
    cleanup();
    show(<TaskClassification page={{ ...taskPage, priority: undefined }} overview={overview} names={{}} />);
    expect(screen.queryByLabelText('Priority')).toBeNull();
    cleanup();
    show(<TaskClassification page={dropped({ offered: true, reason: null })} overview={overview} names={{}} />, succession);
    expect(screen.queryByText('no priority')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Restore' })).toBeNull();
  });
});

// Restore on a dropped task's page (client#59, sunna/queue#19).
describe('restore', () => {
  it('says what restore does, then names what its drop released and its waits', async () => {
    vi.spyOn(api, 'queueAction').mockResolvedValue({
      task: 1,
      released: [4],
      waits_stand: [{ on: 2, reason: 'the frame' }],
      waits_cleared: [{ on: 3, why: 'T3 completed' }],
      waits_moved: [],
    });
    show(<TaskClassification page={dropped({ offered: true, reason: null })} overview={overview} names={{}} />);
    expect(screen.getByText(/comes back loose at the bottom|back loose at the bottom/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Restore' }));
    expect(await screen.findByText('Its drop released #4, which stay released.')).toBeTruthy();
    expect(screen.getByText('Still waits on #2: the frame')).toBeTruthy();
    expect(screen.getByText('No longer waits on #3: T3 completed')).toBeTruthy();
  });

  it('says a task dropped from triage goes back to triage, and names a wait moved to a fold\'s source', async () => {
    vi.spyOn(api, 'queueAction').mockResolvedValue({
      task: 1,
      into: 'triage',
      released: [],
      waits_stand: [],
      waits_cleared: [],
      waits_moved: [{ on: 5, to: 6, reason: 'T5, which it waited on, was folded into T6: after it' }],
    });
    const page = dropped({ offered: true, reason: null });
    show(<TaskClassification page={{ ...page, task: { ...page.task, triage: 'dropped' } }} overview={overview} names={{}} />);
    expect(screen.getByText(/back to triage, attached to nothing/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Restore' }));
    expect(await screen.findByText('Restored #1, back in triage, attached to nothing.')).toBeTruthy();
    expect(screen.getByText('Waits on #6 in place of #5, folded into it')).toBeTruthy();
  });

  it('shows no Restore where it would be refused, saying why', () => {
    show(<TaskClassification page={dropped({ offered: false, reason: 'task #1 is archived' })} overview={overview} names={{}} />);
    expect(screen.queryByRole('button', { name: 'Restore' })).toBeNull();
    expect(screen.getByText('Not restored: task #1 is archived')).toBeTruthy();
  });
});

describe("Moving a task's project (client#170, client#171)", () => {
  it('38. A succession workspace names the house-only limit and offers no move', () => {
    show(<TaskProject page={{ ...taskPage, move_projects: ['ui'], task: { ...taskPage.task, index_doc: 'tasks/oneiroi/t1.md' } }} names={{}} />, succession);
    expect(screen.getByText(/Only the house queue allows project changes/)).toBeTruthy();
    expect(screen.queryByRole('button')).toBeNull();
    expect(screen.queryByRole('link')).toBeNull();
  });
});
