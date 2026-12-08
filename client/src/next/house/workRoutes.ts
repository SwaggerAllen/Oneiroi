import { useEffect } from 'react';
import { useLive } from '../live/context';
import { useNav } from '../state/nav';
import { useQueueSpace } from './queueSpace';

// The house queue's pages (screen:next-house) under `#/work/…` (client#30):
// each a path the browser's back steps through.

export type WorkRoute =
  | { page: 'list' }
  | { page: 'task'; number: number }
  | { page: 'activity'; number: number; act: string }
  | { page: 'new-activity'; number: number }
  | { page: 'new-task'; citation: string | null }
  | { page: 'template'; name: string }
  | { page: 'template-activity'; name: string; at: string }
  | { page: 'doc'; citation: string };

export const workPath = {
  task: (n: number) => `task/${n}`,
  activity: (n: number, act: string) => `task/${n}/act/${act}`,
  newActivity: (n: number) => `task/${n}/new`,
  newTask: (citation?: string) => (citation ? `new/${citation}` : 'new'),
  template: (name: string) => `template/${name}`,
  templateActivity: (name: string, at: string) => `template/${name}/act/${at}`,
  doc: (citation: string) => `doc/${citation}`,
};

/** A queue page's name, as a back link says it. */
export function workPageName(route: WorkRoute): string {
  switch (route.page) {
    case 'list':
      return 'Work';
    case 'task':
      return `Task #${route.number}`;
    case 'activity':
      return route.act;
    case 'new-activity':
      return `New activity on #${route.number}`;
    case 'new-task':
      return 'New task';
    case 'template':
    case 'template-activity':
      return `Template ${route.name}`;
    case 'doc':
      return 'The document';
  }
}

/** A queue page's path to its route; anything unknown is the list. */
export function parseWorkPath(path: string): WorkRoute {
  const parts = path.split('/');
  const n = Number(parts[1]);
  if (parts[0] === 'task' && Number.isInteger(n) && n > 0) {
    if (parts[2] === 'act' && parts[3]) return { page: 'activity', number: n, act: parts.slice(3).join('/') };
    if (parts[2] === 'new') return { page: 'new-activity', number: n };
    return { page: 'task', number: n };
  }
  if (parts[0] === 'new') return { page: 'new-task', citation: parts.length > 1 ? parts.slice(1).join('/') : null };
  if (parts[0] === 'template' && parts[1]) {
    if (parts[2] === 'act' && parts[3]) return { page: 'template-activity', name: parts[1], at: parts[3] };
    return { page: 'template', name: parts[1] };
  }
  if (parts[0] === 'doc' && parts.length > 1) return { page: 'doc', citation: parts.slice(1).join('/') };
  return { page: 'list' };
}

/** Opens a queue page over whatever is showing: from Records too; a succession's queue moves within its own screen (sunna#135). */
export function useWorkNav(): (path: string) => void {
  const { setPage } = useNav();
  const { nav } = useQueueSpace();
  return nav ?? ((path: string) => setPage('queue', path));
}

/** Joins the caller's own household's channel (`house:mine`) while the page is up, for a page that does not hold its id. */
export function useMyHouseLive() {
  const live = useLive();
  useEffect(() => (live ? live.house('mine') : undefined), [live]);
}

/** Joins the household's channel while the page is up (sunna#80, seshat#109); shared, never polled. */
export function useHouseLive(householdId: string | null | undefined) {
  const live = useLive();
  useEffect(() => (live && householdId ? live.house(householdId) : undefined), [live, householdId]);
}
