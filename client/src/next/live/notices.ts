import { residentKey, unreadKey } from '../state/keys';
// What a change notice invalidates (apsu#24, client-state.md). Query
// keys are `residentKey(id, area, ...)`; a notice names its stream, and
// the stream's prefix says which areas showed what changed. An unknown
// stream invalidates the resident's whole cache: over-fetching is safe,
// missing a change is not.

export interface Notice {
  kind: string | null;
  stream: string;
  ref: string | null;
  position: number;
  /** Which reads the change reaches, where its fold named them (apsu#98); absent, everything its stream shows. */
  changed?: string[];
  /** Beside `changed`: the version the change wrote, read nothing again for when the page holds it. */
  revision?: string;
}

export type Area = 'chat' | 'sessions' | 'memory' | 'memory-reports' | 'records' | 'time' | 'soul' | 'bell' | 'settings' | 'threads' | 'succession' | 'capture-failures';

export const BY_PREFIX: Record<string, Area[]> = {
  conversation: ['chat', 'sessions', 'capture-failures'],
  reacts: ['chat'],
  memory: ['memory', 'chat', 'bell'],
  // Memory reports (seshat#134 to #141): the list, an open readback and
  // the annotations, and what waits on her (his proposals, her notices).
  // Named whole: its first word is another stream's.
  'memory-reports': ['memory-reports', 'bell'],
  library: ['records', 'bell'],
  kinds: ['records', 'bell', 'settings'],
  routes: ['records', 'settings'],
  judgement: ['records'],
  ethos: ['records', 'soul'],
  audits: ['records'],
  journal: ['time'],
  schedule: ['time', 'sessions'],
  // Her row's stream carries her coder's roles and settings and each start's read of them (sunna#218, sunna#222): Settings reads again.
  resident: ['soul', 'bell', 'settings'],
  governance: ['soul', 'bell'],
  ledger: ['settings'],
  subscription: ['settings'],
  xenia: ['bell', 'settings'],
  asks: ['bell'],
  pieces: ['bell'],
  work: ['sessions', 'bell', 'settings'],
  plugins: ['soul', 'bell'],
  // Her own threads (seshat#106): a thread written reads its sheet again.
  threads: ['threads'],
  // Her succession (janus): every page of it reads again (the witness,
  // 2026-11-26: pages are pushed to, not polled).
  succession: ['succession'],
};

/**
 * How often a page whose changes arrive as notices reads anyway: only for
 * a socket that dropped or a reader the channel does not reach. Pages are
 * pushed to, not polled (CLAUDE.md); this is the fallback, never the way.
 */
export const PUSHED_FALLBACK_MS = 5 * 60_000;

/** The document screen's context (its threads' counts, its tasks, its review), house-wide. */
export const DOC_CONTEXT = ['household', 'queue', 'context'];

/** The house queue's backlog read; its `revision` is what a backlog notice is checked against (apsu#98). */
export const HOUSE_BACKLOG = ['household', 'queue', 'backlog'];

/** The house backlog's arrangements while they save (sunna/backlog#14): their own notice waits for their answer. */
export const HOUSE_ARRANGING = ['household', 'queue', 'arrange-backlog'];

/**
 * The reads a change of the backlog's order reaches (apsu#98, sunna#265):
 * the backlog itself and every read that carries a step's place in the
 * one order (the activity lists, Waiting on me, the questions, a task's
 * page). Never the overview, triage, the plugins, the templates or the
 * reviews: none of them reads the order. The bell's backlog is pushed by
 * the server on the same notice (brain#94).
 */
export const orderKeys = (queue: unknown[]): unknown[][] => [
  [...queue, 'backlog'],
  [...queue, 'activities'],
  [...queue, 'waiting'],
  [...queue, 'questions'],
  [...queue, 'task'],
];

/**
 * The query-key prefixes a notice should invalidate for this resident.
 * The bell's own list is pushed by the server (brain#94), never read
 * again for a notice: the bell area invalidates only what waits on her.
 */
export function keysFor(residentId: string, notice: Notice): unknown[][] {
  // A stream whose name has a dash (`memory-reports`) is matched whole
  // before its first word is read as a prefix (`conversation-<key>`).
  const prefix = Object.hasOwn(BY_PREFIX, notice.stream) ? notice.stream : notice.stream.split('-')[0];
  const areas = BY_PREFIX[prefix];
  if (!areas) return [residentKey(residentId)];
  const keys = areas.map((area) => (area === 'bell' ? residentKey(residentId, 'bell', 'hers') : residentKey(residentId, area)));
  // A thread of hers on a document changes what its document screen says.
  if (prefix === 'threads') return [...keys, DOC_CONTEXT];
  // A conversation written changes the unread counts across her house.
  if (prefix === 'conversation') {
    if (notice.kind === 'RetrievalRecorded') {
      // The resident's existing notice follows settlement and reveals no citation data.
      return [...keys, unreadKey(), residentKey(residentId, 'records'), residentKey(residentId, 'threads'), residentKey(residentId, 'mail', 'letters')];
    }
    return [...keys, unreadKey()];
  }
  return keys;
}

/**
 * Every bell, whoever's it is (the witness, 2026-11-28: a finished queue
 * item stayed "ready for review" on the bell): a marker the house
 * channel reads as "every query whose key names the bell".
 */
export const BELLS = ['*', 'bell'];

/** Whether a query is a bell's: `residentKey(id, 'bell', …)`. */
export const isBell = (queryKey: readonly unknown[]) => queryKey[0] === 'resident' && queryKey[2] === 'bell';

/**
 * What a household notice reads again (sunna#80, seshat#109): a queue
 * change, the queue's queries (the document screens' contexts among
 * them) and the bell, which lists what of the queue waits on him; a
 * thread written, the house's reads and the unread counts; a react on a
 * thread's post, its thread's reads alone.
 *
 * Work's tabs (client#33 to #35, client#85) sit under these roots: its Chat's
 * threads under the house's (`['household', 'work', 'threads']`), read
 * again on a thread written, with Work's unread; its Questions, Records
 * and a task's page (its counts) under the queue's, read again on a
 * queue notice and on a thread written.
 */
export function houseKeys(notice: Notice): unknown[][] {
  if (notice.stream.startsWith('threads')) return [['household'], unreadKey()];
  // A react on a thread's post (seshat#160): its thread reads again, and
  // the shelf and your recents; never the unread counts, the queue or a bell.
  if (notice.stream.startsWith('household-reacts')) return [['household', 'thread'], ['household', 'shelf'], ['household', 'reacts']];
  // The charter and members; the rounds (2026-11-26); the sign-up sheet
  // (gaia#70 to #76). A resident's coverage is sealed and never arrives.
  if (notice.stream.startsWith('household')) return [['household']];
  if (notice.stream.startsWith('rounds') || notice.stream.startsWith('sheet')) return [['household', 'turns'], ['household', 'activity']];
  // A queue change whose fold named what it reaches (apsu#98): the backlog
  // and the order's reads for an arrangement; everything when a task's
  // batch moved too. A name this table does not know reads everything.
  const named = notice.changed ?? [];
  if (named.length > 0 && named.every((name) => name === 'backlog')) return orderKeys(['household', 'queue']);
  return [['household', 'queue'], BELLS];
}

/** Notices arrive once per projector that folded the event: keep the first. */
export function fresh(seen: Set<number>, notice: Notice): boolean {
  if (seen.has(notice.position)) return false;
  seen.add(notice.position);
  if (seen.size > 2000) seen.delete(seen.values().next().value as number);
  return true;
}
