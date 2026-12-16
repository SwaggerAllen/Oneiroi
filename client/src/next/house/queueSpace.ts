import { createContext, useContext } from 'react';
import { api, queueRoutes } from '../../api/client';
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

/**
 * Which queue the Work screens show, and how they move between their
 * pages: the house's by default, at `#/work/…` (client#30); a succession's
 * workspace's when its screen mounts them with its own space and paths.
 */
export type QueueSpace = { space: Space; api: QueueApi; key: unknown[]; nav?: (path: string) => void };

export const QueueSpaceContext = createContext<QueueSpace>({ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE) });

export const useQueueSpace = (): QueueSpace => useContext(QueueSpaceContext);
