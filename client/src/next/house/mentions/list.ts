import { namedAmong, parseTasks, type Handled } from './grammar';

/**
 * What the mention list offers (client#63, client#64, client#66, client#67):
 * a pure reading of what was typed after the `@`, where the box posts and
 * what the reads hold. It only suggests text; what a sent mention means is
 * the server's (seshat/turns#3).
 */

/** Where the box's words post: a house thread, or task n's thread or one of its work document threads. */
export type Where = { kind: 'house' } | { kind: 'task'; task: number };

export interface Member extends Handled {
  name: string;
}

export interface OpenTask {
  number: number;
  title: string;
  opened_at: string;
}

/** A task's sessions as the list reads them: who is on it and its worker's state, nothing of their words. */
export interface Sessions {
  residents: { resident_id: string; name: string | null }[];
  worker: { resident_id: string; name: string; state: 'working' | 'released' | 'lost' } | null;
}

/** A row: the text it inserts after the `@`, who or what that is, what that mention does by itself here, and whom else it names. */
export interface Row {
  insert: string;
  who: string;
  does: string;
  also?: string;
}

export interface Offer {
  rows: Row[];
  /** Lines that cannot be chosen: a read not loaded, or "Type a task's number". */
  lines: string[];
}

export interface Reads {
  where: Where;
  /** The writer's member id: never offered (client#63). */
  me: string | null;
  /** Null while not loaded or failed. */
  members: Member[] | null;
  /** The open tasks, null while not loaded or failed. */
  tasks: OpenTask[] | null;
  /** A task's sessions: null while not loaded or failed. */
  sessions: (task: number) => Sessions | null;
}

export const MEMBERS_NOT_LOADED = 'Members not loaded: what you type is sent as written';
export const TASKS_NOT_LOADED = 'Open tasks not loaded: what you type is sent as written';
export const TYPE_A_NUMBER = "Type a task's number";
export const sessionsNotLoaded = (n: number) => `Task #${n}'s sessions not loaded: what you type is sent as written`;

/** At most this many other task numbers are listed (client#63). */
const OTHER_TASKS = 6;

const starts = (s: string, typed: string) => s.toLowerCase().startsWith(typed.toLowerCase());

/** A member's handles in client#66's order: a resident's as the contract gives them (slug, then name); a witness's without a space first. */
const preferred = (m: Member) => (m.kind === 'witness' ? [...m.handles.filter((h) => !/\s/.test(h)), ...m.handles.filter((h) => /\s/.test(h))] : m.handles);

const kindWord = (m: Member) => (m.kind === 'witness' ? 'witness' : 'resident');

/**
 * The handle a plain-name row inserts (client#66): the first, in order of
 * preference, whose `@<handle>` names this member and nobody else, those
 * starting with what was typed first; with none, the first that starts so,
 * saying whom else it names.
 */
function plainHandle(m: Member, members: Member[], typed: string): { handle: string; also?: string } | null {
  const order = preferred(m);
  const typedFirst = [...order.filter((h) => starts(h, typed)), ...order.filter((h) => !starts(h, typed))];
  const only = (h: string) => {
    const named = namedAmong(members, `@${h}`);
    return named.length === 1 && named[0].id === m.id;
  };
  const sole = typedFirst.find(only);
  if (sole) return { handle: sole };
  const handle = order.find((h) => starts(h, typed));
  if (!handle) return null;
  const others = namedAmong(members, `@${handle}`).filter((o) => o.id !== m.id);
  return { handle, also: others.length ? `also names ${others.map((o) => `${o.name} (${kindWord(o)})`).join(', ')}` : undefined };
}

/** The handle an `@T<n>-` row inserts: the first whose form reaches her session (or worker) alone; none, and the row is left out (client#66). */
function taskHandle(n: number, id: string, members: Member[], coder: boolean): string | null {
  const residents = members.filter((m) => m.kind === 'resident');
  const m = residents.find((r) => r.id === id);
  if (!m) return null;
  return (
    preferred(m).find((h) => {
      const found = parseTasks(`@T${n}-${h}${coder ? '-coder' : ''}`, residents);
      const [list, other] = coder ? [found.coders, found.sessions] : [found.sessions, found.coders];
      return found.bare.length === 0 && other.length === 0 && list.length === 1 && list[0][0] === String(n) && list[0][1] === id;
    }) ?? null
  );
}

function nameRows(typed: string, r: Reads, offer: Offer) {
  if (!r.members) {
    offer.lines.push(MEMBERS_NOT_LOADED);
    return;
  }
  const members = r.members;
  const own = r.where.kind === 'task' ? r.where.task : null;
  let reach: Member[] = members;
  if (own !== null) {
    // In a task's threads a plain name reaches the residents on it (and
    // only while it is open) and the witnesses (seshat/turns#3).
    if (!r.tasks) offer.lines.push(TASKS_NOT_LOADED);
    const open = r.tasks?.some((t) => t.number === own);
    const s = open ? r.sessions(own) : null;
    if (open && !s) offer.lines.push(sessionsNotLoaded(own));
    const on = new Set(s?.residents.map((e) => e.resident_id) ?? []);
    reach = members.filter((m) => m.kind === 'witness' || on.has(m.id));
  }
  for (const m of reach) {
    if (m.id === r.me || !m.handles.some((h) => starts(h, typed))) continue;
    const pick = plainHandle(m, members, typed);
    if (!pick) continue;
    const does = m.kind === 'witness' ? 'witness, notified' : own !== null ? `only her session on #${own}, no round` : 'resident';
    offer.rows.push({ insert: pick.handle, who: m.name, does, also: pick.also });
  }
  if (own === null && starts('all', typed)) offer.rows.push({ insert: 'all', who: 'Everyone', does: 'everyone in the house' });
}

/** A task's own rows: `@T<n>`, each resident on it, its worker while it works; `narrow` keeps those starting with what was typed. */
function taskRows(task: OpenTask, r: Reads, offer: Offer, narrow?: string) {
  const n = task.number;
  const here = r.where.kind === 'task' && r.where.task === n;
  const rows: Row[] = [
    here
      ? { insert: `T${n}`, who: 'everyone on this task and its worker', does: 'a round' }
      : { insert: `T${n}`, who: task.title, does: 'each of its sessions answers here once' },
  ];
  const s = r.sessions(n);
  if (!s) offer.lines.push(sessionsNotLoaded(n));
  else if (r.members) {
    for (const e of s.residents) {
      const h = taskHandle(n, e.resident_id, r.members, false);
      if (h) rows.push({ insert: `T${n}-${h}`, who: e.name ?? 'a resident', does: `only her session on #${n}, no round` });
    }
    if (s.worker?.state === 'working') {
      const h = taskHandle(n, s.worker.resident_id, r.members, true);
      if (h) rows.push({ insert: `T${n}-${h}-coder`, who: s.worker.name, does: `#${n}'s worker, one turn` });
    }
  } else offer.lines.push(MEMBERS_NOT_LOADED);
  offer.rows.push(...(narrow === undefined ? rows : rows.filter((row) => starts(row.insert, narrow))));
}

const newest = (a: OpenTask, b: OpenTask) => b.opened_at.localeCompare(a.opened_at) || b.number - a.number;

/** What typing `@` and `typed` offers here (client#63). */
export function offer(typed: string, r: Reads): Offer {
  const out: Offer = { rows: [], lines: [] };
  if (typed === '') return out;
  const t = /^[Tt]$/.test(typed);
  const digits = /^[Tt]([0-9]+)$/.exec(typed);
  const dashed = /^[Tt]([0-9]+)-(.*)$/.exec(typed);
  if (t) {
    if (r.where.kind === 'task') {
      const own = r.where.task;
      const task = r.tasks?.find((x) => x.number === own);
      if (task) taskRows(task, r, out);
      else if (!r.tasks) out.lines.push(TASKS_NOT_LOADED);
      return out;
    }
    nameRows(typed, r, out);
    out.lines.push(TYPE_A_NUMBER);
    return out;
  }
  if (digits || dashed) {
    if (!r.tasks) {
      out.lines.push(TASKS_NOT_LOADED);
      return out;
    }
    const d = (digits ?? dashed)![1];
    if (dashed) {
      const task = r.tasks.find((x) => String(x.number) === d);
      if (task) taskRows(task, r, out, typed);
      return out;
    }
    const exact = r.tasks.find((x) => String(x.number) === d);
    if (exact) taskRows(exact, r, out);
    const others = r.tasks
      .filter((x) => x !== exact && String(x.number).startsWith(d))
      .sort(newest)
      .slice(0, OTHER_TASKS);
    const here = r.where.kind === 'task' ? r.where.task : null;
    for (const x of others)
      out.rows.push(x.number === here ? { insert: `T${x.number}`, who: 'everyone on this task and its worker', does: 'a round' } : { insert: `T${x.number}`, who: x.title, does: 'each of its sessions answers here once' });
    return out;
  }
  nameRows(typed, r, out);
  return out;
}
