import type { QueryClient } from '@tanstack/react-query';
import { createContext, useContext } from 'react';
import { api, queueRoutes } from '../../api/client';
import type { BacklogEntry, QueueArranged, QueueBacklog } from '../../api/types';
import { orderKeys } from '../live/notices';
import { HOUSE_SPACE, spaceRoot, type Space } from './space';

/** The house queue's calls, over one queue's routes (sunna#135). */
export type QueueApi = ReturnType<typeof queueRoutes>;

/**
 * A space's queue (sunna#135): the house queue keyed on a workspace. The
 * house's is the house's own routes (and `api` itself, so a test's spy on
 * `api.queue…` still sees the house's calls); a succession's workspace's
 * is the same routes under `/v1/residents/<her id>/succession/workspace/queue`.
 */
export function queueApi(space: Space): QueueApi {
  return space.kind === 'house' ? api : queueRoutes(`/v1/residents/${space.residentId}/succession/workspace/queue`);
}

/** A space's queue's query keys: under the space's root, so its live notices read them again. */
export const queueKey = (space: Space): unknown[] => [...spaceRoot(space), 'queue'];

export const backlogArrangementKey = (queue: unknown[]) => [...queue, 'arrange-backlog'];

/** Each live task's batch in these entries, or null when loose. */
function batches(entries: BacklogEntry[]): Map<number, number | null> {
  const of = new Map<number, number | null>();
  for (const e of entries) {
    if (e.kind === 'batch') for (const t of e.tasks ?? []) of.set(t, e.number);
    else of.set(e.number, null);
  }
  return of;
}

/** Whether any task's batch differs between two backlogs: what the overview and the task pages show of it. */
function moved(before: BacklogEntry[] | undefined, after: BacklogEntry[]): boolean {
  if (!before) return true;
  const was = batches(before);
  const now = batches(after);
  return was.size !== now.size || [...now].some(([t, b]) => was.get(t) !== b);
}

/**
 * After an arrangement or a sort's Apply settles (sunna/backlog#14). Its
 * answer is the backlog it wrote: set straight into the backlog's read,
 * so the next move names that revision at once, and only the reads that
 * carry the one order read again, the overview and the task pages too
 * when a task's batch changed. Its own notice, at the same revision,
 * reads nothing (apsu#98). Refused, or with no answer, every read of the
 * queue is refreshed and the save holds until the backlog is read back.
 */
export function settleArrangement(queries: QueryClient, queue: unknown[], backlog: unknown[], answer?: QueueArranged['backlog']): Promise<void> {
  const same = JSON.stringify(backlog);
  if (!answer) {
    void queries.invalidateQueries({ queryKey: queue, predicate: (q) => JSON.stringify(q.queryKey) !== same });
    return queries.invalidateQueries({ queryKey: backlog, exact: true });
  }
  const before = queries.getQueryData<QueueBacklog>(backlog)?.entries;
  queries.setQueryData<QueueBacklog>(backlog, (old) => ({ finished: [], ...old, entries: answer.entries, revision: answer.revision }));
  if (moved(before, answer.entries)) void queries.invalidateQueries({ queryKey: queue, predicate: (q) => JSON.stringify(q.queryKey) !== same });
  else for (const queryKey of orderKeys(queue).filter((k) => JSON.stringify(k) !== same)) void queries.invalidateQueries({ queryKey });
  return Promise.resolve();
}

/**
 * Which queue the Work screens show, and how they move between their
 * pages: the house's by default, at `#/work/…` (client#30); a succession's
 * workspace's when its screen mounts them with its own space and paths.
 */
export type QueueSpace = { space: Space; api: QueueApi; key: unknown[]; nav?: (path: string) => void };

export const QueueSpaceContext = createContext<QueueSpace>({ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE) });

export const useQueueSpace = (): QueueSpace => useContext(QueueSpaceContext);
