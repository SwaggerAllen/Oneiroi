import { parse, STORED } from '../citation';

// Recent (client#49): the last 20 citations inserted with the picker on
// this device by this account, never what was opened. Each is kept
// without its pin, with the title its row showed (120 characters at
// most), the scope it was cited in and when; no pin, snippet or excerpt.
// Kept in this browser's storage under the account and this server's
// name; with either unknown, Recent is off.

export interface RecentEntry {
  /** The citation without its pin. */
  citation: string;
  title: string;
  /** The workspace it was cited in: `house`, `resident:<slug>` or `succession`. */
  scope: string;
  at: string;
}

export const RECENT_MAX = 20;
export const TITLE_MAX = 120;
const PREFIX = 'oneiroi.citations.recent';

const keyOf = (account: string, server: string) => `${PREFIX}|${account}|${server}`;

const storage = (): Storage | null => {
  try {
    return window.localStorage;
  } catch {
    return null;
  }
};

/** The entries kept for this account on this server, newest first; whatever does not read as an entry is dropped. */
export function loadRecent(account: string, server: string): RecentEntry[] {
  try {
    const raw = storage()?.getItem(keyOf(account, server));
    const parsed: unknown = raw ? JSON.parse(raw) : [];
    if (!Array.isArray(parsed)) return [];
    return parsed.filter(
      (e): e is RecentEntry => !!e && typeof e === 'object' && typeof e.citation === 'string' && typeof e.title === 'string' && typeof e.scope === 'string' && typeof e.at === 'string',
    );
  } catch {
    return [];
  }
}

function save(account: string, server: string, entries: RecentEntry[]) {
  try {
    const s = storage();
    if (!s) return;
    if (entries.length === 0) s.removeItem(keyOf(account, server));
    else s.setItem(keyOf(account, server), JSON.stringify(entries.slice(0, RECENT_MAX)));
  } catch {
    // not kept
  }
}

/** The citation as Recent keeps it: without its pin; null when it is not one citation. */
export function unpinned(citation: string): string | null {
  const o = parse(citation, STORED);
  return o && !o.malformed ? o.bare : null;
}

/** Keeps one inserted citation at the top, once, the oldest past 20 let go. */
export function remember(account: string, server: string, entry: { citation: string; title: string; scope: string }, now: Date = new Date()) {
  const citation = unpinned(entry.citation);
  if (!citation) return;
  const rest = loadRecent(account, server).filter((e) => e.citation !== citation);
  save(account, server, [{ citation, title: entry.title.slice(0, TITLE_MAX), scope: entry.scope, at: now.toISOString() }, ...rest]);
}

/** Deletes the entries named, unseen. */
export function forget(account: string, server: string, citations: string[]) {
  if (citations.length === 0) return;
  const gone = new Set(citations);
  save(account, server, loadRecent(account, server).filter((e) => !gone.has(e.citation)));
}

/** Every key this account keeps, on any server's name. */
function accountKeys(account: string): string[] {
  const s = storage();
  if (!s) return [];
  const keys: string[] = [];
  for (let i = 0; i < s.length; i += 1) {
    const k = s.key(i);
    if (k && k.startsWith(`${PREFIX}|${account}|`)) keys.push(k);
  }
  return keys;
}

/** Signing out deletes this account's entries. */
export function forgetAccount(account: string) {
  for (const k of accountKeys(account)) storage()?.removeItem(k);
}

/** On opening: entries kept under another name for this server are deleted. */
export function forgetOtherServers(account: string, server: string) {
  for (const k of accountKeys(account)) if (k !== keyOf(account, server)) storage()?.removeItem(k);
}
