import { useEffect } from 'react';
import { api, type HouseDoc, type ShelfPage } from '../../api/client';
import type { LibraryIndex } from '../../api/types';
import { useLive } from '../live/context';
import { HOUSE } from './keys';

/**
 * Which workspace a house screen shows (seshat#113, #114, #118): the
 * house, or a succession's own, named by whose succession it is and its
 * workspace's id (janus#102). The house's screens take one and read and
 * write through it, so a succession's screens mount them over its own
 * repository; the house's machinery (rounds, ballots, mentions, who is
 * thinking, unread marks) runs in the house alone.
 */
export type Space = { kind: 'house' } | { kind: 'succession'; residentId: string; workspaceId: string | null };

export const HOUSE_SPACE: Space = { kind: 'house' };

/** The root of a space's query keys: the house's is the house's own, so one write reads every tab again. */
export const spaceRoot = (space: Space): readonly unknown[] => (space.kind === 'house' ? HOUSE : ['succession-workspace', space.residentId]);

export const shelfKey = (space: Space) => [...spaceRoot(space), 'shelf'];
export const filesKey = (space: Space) => [...spaceRoot(space), 'files'];
export const threadKeyIn = (space: Space, path: string) => [...spaceRoot(space), 'thread', path];

/** The space's reads and writes, over the house's routes or the succession's. */
export function spaceApi(space: Space): {
  shelf: (from: number) => Promise<ShelfPage>;
  files: () => Promise<LibraryIndex>;
  read: (path: string) => Promise<HouseDoc>;
  post: (post: { title?: string; content: string; doc?: string }) => Promise<{ path: string; note?: string }>;
  reply: (thread: string, content: string) => Promise<{ number: number; note?: string }>;
} {
  if (space.kind === 'house')
    return {
      shelf: (from) => api.householdShelf(from),
      files: () => api.householdFiles(),
      read: (path) => api.householdRead(path),
      post: (post) => api.householdPost(post),
      reply: (thread, content) => api.householdReply(thread, content),
    };
  const id = space.residentId;
  return {
    shelf: (from) => api.workspaceShelf(id, from),
    files: () => api.workspaceFiles(id),
    read: (path) => api.workspaceRead(id, path),
    post: (post) => api.workspacePost(id, post),
    reply: (thread, content) => api.workspaceReply(id, thread, content),
  };
}

/**
 * Joins a succession's workspace channel (`workspace:<id>`, brain#145)
 * while the page is up: a write there reads its space's queries again.
 * Pushed, never polled; nothing for the house, whose own channel its
 * screens join.
 */
export function useWorkspaceLive(space: Space) {
  const live = useLive();
  const id = space.kind === 'succession' ? space.workspaceId : null;
  const root = JSON.stringify(spaceRoot(space));
  useEffect(() => (live && id ? live.workspace(id, JSON.parse(root) as unknown[]) : undefined), [live, id, root]);
}
