import { useEffect } from 'react';
import { useNavigate } from 'react-router';
import { useLive } from '../live/context';
import { useNav } from '../state/nav';
import { placePath } from '../state/routes';
import { useQueueSpace } from './queueSpace';

// The house queue's pages (screen:next-house) under `#/work/…` (client#30):
// each a path the browser's back steps through.

export const isBacklogPath = (path: string) => ['', 'history', 'triage', 'templates'].includes(path);

export type WorkRoute =
  | { page: 'list' }
  | { page: 'history' }
  | { page: 'templates' }
  | { page: 'task'; number: number }
  | { page: 'activity'; number: number; act: string }
  | { page: 'new-activity'; number: number }
  | { page: 'new-task'; citation: string | null; from?: string }
  | { page: 'template'; name: string }
  | { page: 'template-activity'; name: string; at: string }
  // `review` (client#41): the review activity it is opened for, `?review=<task>.<act>`, the screen that activity's alone.
  | { page: 'doc'; citation: string; review?: string | null }
  // Work's tabs (client#33): Chat (a thread open in it, or none), Questions and Records; their filters are the query's.
  | { page: 'chat'; thread: string | null; session?: { task: number; who: string } | null }
  | { page: 'questions' }
  | { page: 'records' }
  // Triage (client#44): inside Backlog at its own address, no fifth tab; `?all=true` the whole decided list.
  | { page: 'triage' };

/** Work's four tabs (client#33): Backlog is the task list, its root. */
export const WORK_TABS = ['backlog', 'chat', 'questions', 'records'] as const;
export type WorkTab = (typeof WORK_TABS)[number];

/** Work's bar's scope in the tabs' memory (`state/nav.ts`): its address's own prefix. */
export const WORK_BAR = '/work';

/** A Work tab's root: Backlog's the task list, each other its own page, unfiltered. */
export const workTabRoot = (tab: WorkTab): string => (tab === 'backlog' ? '' : tab);

/** The tab a Work page sits under: a tab's own pages under it; the task list, a task, an activity, a template and a new task under Backlog; a document under none. */
export function workTabOf(path: string): WorkTab | null {
  const first = path.split('?')[0].split('/')[0];
  if (first === 'chat' || first === 'questions' || first === 'records') return first;
  if (first === 'doc') return null;
  return 'backlog';
}

/** A path with its filters as the query (client#33): empty ones left out. */
export function withQuery(path: string, params: Record<string, string | number | null | undefined>): string {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v !== null && v !== undefined && v !== '') q.set(k, String(v));
  const query = q.toString();
  return query ? `${path}?${query}` : path;
}

/**
 * A value a Work path carries after its page's name (a citation, a thread,
 * an activity, a member): written so the address keeps it whole
 * (client#181). The router folds `//` to `/`, resolves a `.` or `..`
 * segment and drops a trailing `/`, and the path's first `?` starts its
 * query, so a pull request's or a page's address (`https://…`, a query, a
 * fragment) reached the screen changed. Its `%`, `?` and `#`, each `/`
 * that would leave a segment empty and each `.` or `..` segment are
 * escaped; every other `/` stays, so a document's path still reads as one.
 */
export function routeText(value: string): string {
  return value
    .replace(/[%?#]/g, (c) => encodeURIComponent(c))
    .replace(/^\/|\/(?=\/|$)/g, '%2F')
    .split('/')
    .map((seg) => (seg === '.' || seg === '..' ? seg.replace(/\./g, '%2E') : seg))
    .join('/');
}

/** A value `routeText` wrote, read back; an older address's unescaped value as it is. */
export function fromRouteText(text: string): string {
  try {
    return decodeURIComponent(text);
  } catch {
    return text;
  }
}

/** A value kept to one segment (a template's name, its activity): every `/` escaped too. */
const one = (value: string) => routeText(value).replace(/\//g, '%2F');

/** A thread in Chat's path: a first segment `session` escaped, so a thread is never read as a task's session. */
const threadText = (thread: string) => routeText(thread).replace(/^session(?=\/|$)/, '%73ession');

export const workPath = {
  task: (n: number) => `task/${n}`,
  activity: (n: number, act: string) => `task/${n}/act/${routeText(act)}`,
  newActivity: (n: number) => `task/${n}/new`,
  history: () => 'history' as const,
  templates: () => 'templates' as const,
  newTask: (citation?: string, from?: string) => (citation ? `new/${routeText(citation)}` : withQuery('new', { from })),
  template: (name: string) => `template/${one(name)}`,
  templateActivity: (name: string, at: string) => `template/${one(name)}/act/${one(at)}`,
  /** The document screen; with `review` (client#41) bound to that one review activity. */
  doc: (citation: string, review?: string | null) => withQuery(`doc/${routeText(citation)}`, { review }),
  /**
   * Where a review of hers is taken from its activity's page (Review it,
   * client#182): the document screen at the activity's artifact, bound to
   * that activity, so the screen reads that review alone and its revision
   * (a pin, a document's head or a pull request's), never another review
   * of the same artifact. The backlog card's button goes here too for a
   * review read only on its own page.
   */
  reviewIt: (artifact: string, act: string): string => workPath.doc(artifact, act),
  /** Work's Chat, a thread open in it, filtered (client#34). */
  chat: (thread?: string | null, filters: { task?: number | null } = {}) => withQuery(thread ? `chat/${threadText(thread)}` : 'chat', filters),
  /** A task's session in Work's Chat (client#43): a resident's by her id, or `worker`. */
  session: (task: number, who: string) => `chat/session/${task}/${routeText(who)}`,
  /** Work's Questions, filtered to a task and a status (client#34, sunna#197): open, answered, withdrawn or superseded. */
  questions: (filters: { task?: number | null; who?: string | null; state?: 'open' | 'answered' | 'withdrawn' | 'superseded' | null } = {}) => withQuery('questions', filters),
  /** Work's Records, filtered to a task (client#35, #36). */
  records: (filters: { task?: number | null } = {}) => withQuery('records', filters),
  /** Triage (client#44), under Backlog: with `all`, every decision, not the last seven days'. */
  triage: (all = false) => withQuery('triage', { all: all ? 'true' : null }),
};

/** A queue page's name, as a back link says it. */
export function workPageName(route: WorkRoute): string {
  switch (route.page) {
    case 'history':
      return 'History';
    case 'templates':
      return 'Templates';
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
    case 'chat':
      return 'Chat';
    case 'questions':
      return 'Questions';
    case 'records':
      return 'Records';
    case 'triage':
      return 'Triage';
  }
}

/** A queue page's path to its route; anything unknown is the list. */
export function parseWorkPath(full: string): WorkRoute {
  // A query (client#33, #41) is the page's filters: a document's review or New task's origin is part of its route.
  const q = full.indexOf('?');
  const path = q < 0 ? full : full.slice(0, q);
  const query = new URLSearchParams(q < 0 ? '' : full.slice(q + 1));
  const parts = path.split('/');
  const n = Number(parts[1]);
  // The values after a page's name, as routeText wrote them (client#181).
  const from = (i: number) => fromRouteText(parts.slice(i).join('/'));
  if (parts[0] === 'task' && Number.isInteger(n) && n > 0) {
    if (parts[2] === 'act' && parts[3]) return { page: 'activity', number: n, act: from(3) };
    if (parts[2] === 'new') return { page: 'new-activity', number: n };
    return { page: 'task', number: n };
  }
  if (path === 'history' || path === 'templates') return { page: path };
  if (parts[0] === 'new') {
    if (parts.length > 1) return { page: 'new-task', citation: from(1) };
    // client#144: validate the entire path, leaving the tab's own query intact.
    const origin = query.get('from');
    const valid = origin && isBacklogPath(origin.split('?')[0]);
    return { page: 'new-task', citation: null, ...(valid ? { from: origin } : {}) };
  }
  if (parts[0] === 'template' && parts[1]) {
    if (parts[2] === 'act' && parts[3]) return { page: 'template-activity', name: fromRouteText(parts[1]), at: fromRouteText(parts[3]) };
    return { page: 'template', name: fromRouteText(parts[1]) };
  }
  if (parts[0] === 'doc' && parts.length > 1) {
    const review = query.get('review');
    return { page: 'doc', citation: from(1), ...(review ? { review } : {}) };
  }
  if (parts[0] === 'chat' && parts[1] === 'session' && Number(parts[2]) > 0 && parts[3]) return { page: 'chat', thread: null, session: { task: Number(parts[2]), who: from(3) } };
  if (parts[0] === 'chat') return { page: 'chat', thread: parts.length > 1 ? from(1) : null };
  if (parts[0] === 'questions') return { page: 'questions' };
  if (parts[0] === 'records') return { page: 'records' };
  if (parts[0] === 'triage') return { page: 'triage' };
  return { page: 'list' };
}

/** Opens a queue page over whatever is showing: from Records too; a succession's queue moves within its own screen (sunna#135). */
export function useWorkNav(): (path: string) => void {
  const { setPage } = useNav();
  const navigate = useNavigate();
  const { nav } = useQueueSpace();
  // A path may carry its filters as a query (client#33): the path's segments encoded, the query as it is.
  return (
    nav ??
    ((path: string) => {
      const at = path.indexOf('?');
      if (at < 0) return setPage('queue', path);
      void navigate(`${placePath({ at: 'work', path: path.slice(0, at) })}${path.slice(at)}`);
    })
  );
}

/** A Work page's link (client#37): its address, the filters its query. */
export function workHref(path: string): string {
  const at = path.indexOf('?');
  return at < 0 ? `#${placePath({ at: 'work', path })}` : `#${placePath({ at: 'work', path: path.slice(0, at) })}${path.slice(at)}`;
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
