import type { HouseDoc, HousePost } from '../../api/client';
import type { QueueTaskPage } from '../../api/types';

type History = QueueTaskPage['history'];
type Thread = HouseDoc | null | undefined;
type Line = { kind: 'post' | 'link' | 'platform' | 'trunk'; post: HousePost };
export type Entry = { id: string; at: string; time: number } & ({ kind: 'history'; row: History[number] } | Line);
export type Filter = 'all' | 'posts' | 'events';

// Parse the zone and whole seconds separately from all six fractional digits.
// The two reads and the mark can spell the same instant at different precisions.
function micros(at: string) {
  const fraction = /\.(\d+)/.exec(at);
  const whole = fraction ? at.replace(fraction[0], '') : at;
  return Date.parse(whole) * 1000 + Number((fraction?.[1] ?? '').padEnd(6, '0'));
}

export const after = (at: string, since: string | null) => since !== null && micros(at) > micros(since);

function compare(a: Entry, b: Entry) {
  const time = a.time - b.time;
  if (time) return time;
  if (a.kind === 'history') {
    if (b.kind !== 'history') return -1;
    // Like the task read, numbered rows first and old rows by id.
    if (a.row.event_number == null) return b.row.event_number == null ? a.row.id - b.row.id : 1;
    if (b.row.event_number == null) return -1;
    return a.row.event_number - b.row.event_number || (a.row.ordinal ?? 0) - (b.row.ordinal ?? 0);
  }
  if (b.kind === 'history') return 1;
  return (a.kind === 'trunk' ? 0 : Number(a.post.meta.reply)) - (b.kind === 'trunk' ? 0 : Number(b.post.meta.reply));
}

const author = (post: HousePost) => post.by_kind ?? post.meta.by_kind;
export const isMine = (post: HousePost, me: string) => `${author(post)}:${post.meta.by_id}` === me;

function threadEntries(doc: Thread) {
  const lines: (Entry & Line)[] = [];
  if (doc?.trunk) {
    const at = doc.trunk.meta.posted_at;
    lines.push({ kind: 'trunk', post: doc.trunk, at, time: micros(at), id: 't:trunk' });
  }
  for (const post of doc?.replies ?? []) {
    const by = author(post);
    const kind = by === 'platform' || by === 'link' ? by : 'post';
    const { at, reply } = post.meta;
    const id = /^[1-9]\d*$/.test(reply) ? `t:${reply}` : `t:path:${post.path}`;
    lines.push({ kind, post, at, time: micros(at), id });
  }
  return lines;
}

// client#81. Keep the key's digits intact, so an unproved line always survives.
function eventOf(entry: Entry) {
  if (entry.kind !== 'platform') return undefined;
  return /^(?:event|review):(\d+)$/.exec(entry.post.meta.line)?.[1];
}

/** The whole filtered stream, oldest first. Presentation order only applies after paging. */
export function taskStream(doc: Thread, history: History = [], filter: Filter): Entry[] {
  const entries = new Map<string, Entry>();
  const events = new Set<string>();
  if (filter !== 'posts') {
    for (const row of history) {
      const id = row.event_number == null ? `h:id:${row.id}` : `h:${row.event_number}:${row.ordinal}`;
      entries.set(id, { id, kind: 'history', row, at: row.at, time: micros(row.at) });
      if (row.event_number != null) events.add(String(row.event_number));
    }
  }
  for (const entry of threadEntries(doc)) {
    if (entry.kind === 'platform') {
      const event = eventOf(entry);
      if (filter === 'posts' || (event !== undefined && events.has(event))) continue;
    } else if (filter === 'events') continue;
    entries.set(entry.id, entry);
  }
  return [...entries.values()].sort(compare);
}

const PAGE = 30;

/** The boundary survives insertions and even the replacement of its own platform line (client#82). */
export function streamWindow(entries: Entry[], oldest: Entry | null, newestFirst: boolean) {
  const before = oldest ? entries.findIndex((entry) => compare(entry, oldest) >= 0) : -1;
  const remaining = Math.max(0, Math.min(before < 0 ? entries.length : before, entries.length - PAGE));
  const drawn = entries.slice(remaining);
  return {
    oldest: drawn[0] ?? null,
    next: remaining ? entries[Math.max(0, remaining - PAGE)] : null,
    remaining,
    drawn: newestFirst ? drawn.reverse() : drawn,
  };
}

export function arrivals(previous: Entry[], entries: Entry[]) {
  const known = new Set(previous.map((entry) => entry.id));
  const newest = previous.at(-1);
  const lines = new Set(previous.map(eventOf));
  const fresh: Entry[] = [];
  const earlier: Entry[] = [];
  const replaced: Entry[] = [];
  for (const entry of entries) {
    if (known.has(entry.id)) continue;
    if (newest && compare(entry, newest) < 0) earlier.push(entry);
    else fresh.push(entry);
    if (entry.kind === 'history' && lines.delete(String(entry.row.event_number))) replaced.push(entry);
  }
  return { fresh, earlier, replaced };
}

export const isNew = (entry: Entry, since: string | null) =>
  (entry.kind === 'history' || entry.kind === 'platform') && after(entry.at, since);

/** client#83. Only thread instants can advance the mark, even those of
 * matched lines. A single undrawn counted post protects its entire instant. */
export function readMark(doc: Thread, drawn: Entry[], since: string | null, me: string): string | null {
  const seen = since === null ? -Infinity : micros(since);
  const visible = new Set(drawn.map((entry) => entry.id));
  const lines = threadEntries(doc);
  // A malformed reply id must never let a different post stand for it.
  if (new Set(lines.map((line) => line.id)).size !== lines.length) return null;
  let stop = Infinity;
  for (const entry of lines) {
    const { time } = entry;
    if (!Number.isFinite(time) || entry.id.startsWith('t:path:')) return null;
    if (time > seen && entry.kind === 'post' && !isMine(entry.post, me) && !visible.has(entry.id)) stop = Math.min(stop, time);
  }
  let latest = seen;
  let mark = null;
  for (const entry of lines) {
    const { time } = entry;
    if (time > latest && time < stop) {
      latest = time;
      mark = entry.at;
    }
  }
  return mark;
}
