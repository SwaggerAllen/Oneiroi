// The address is the app's one source of truth for where you are
// (client#30; Andrew, 2026-12-04: "the behaviors I described are pretty
// standard for web apps, I think we just did something non-standard when
// we laid out the app"). Hash routing, because Phoenix serves the client
// as static files with no fallback route; React Router reads the hash
// (`createHashRouter`, App.tsx), and these are its shapes:
//
//   #/r/<slug>/<tab>/<path>        a resident's tab (chat, time, records, soul)
//   #/r/<slug>/succession/<page>   her succession (screen:next-succession)
//   #/house/<tab>/<path>           the house (chat, time, records, charter)
//   #/work/<path>                  the house queue (screen:next-house)
//   #/settings/<section>/<path>    a settings page, over the last resident
//   #/operator/<section>           the operator's own shell
//   #/hour, #/welcome              the public hour; the sign-in door
//
// Anything else is an old address, sent on by `legacyPath`.

import { HOUSE_SUBJECT, WORK_SUBJECT } from './resident';

export const TABS = ['chat', 'time', 'records', 'soul'] as const;
export type Tab = (typeof TABS)[number];

/** A place inside a workspace's tab: which tab, and where in it ('' is its root). */
export interface Location {
  tab: Tab;
  path: string;
}

/** The house's tabs in its addresses: a resident's four, the soul tab its charter (screen:next-house). */
export const HOUSE_TABS: Record<Tab, string> = { chat: 'chat', time: 'time', records: 'records', soul: 'charter' };

// Settings sections are full pages over the resident's tabs. The house
// queue (`queue`) and her succession (`succession`) were sections once,
// and are workspaces of their own now, at `#/work` and
// `#/r/<slug>/succession` (client#30); the old addresses still open them.
export const SETTINGS = ['ledger', 'kinds', 'connections', 'notifications', 'regression', 'queue', 'backups', 'presence', 'delete', 'succession'] as const;
export type SettingsSection = (typeof SETTINGS)[number];
/** The sections that are pages at `#/settings/<section>`. */
export const SETTINGS_PAGES: readonly SettingsSection[] = SETTINGS.filter((s) => s !== 'queue' && s !== 'succession');

/** A workspace whose tabs an address names: a resident by her slug, or the house. */
export type Base = { kind: 'resident'; slug: string } | { kind: 'house' };

/** Where the address points. */
export type Place =
  | { at: 'resident'; slug: string; tab: Tab; path: string }
  | { at: 'succession'; slug: string; path: string }
  | { at: 'house'; tab: Tab; path: string }
  | { at: 'work'; path: string }
  | { at: 'settings'; section: SettingsSection; path: string }
  | { at: 'operator'; path: string };

const decode = (s: string) => {
  try {
    return decodeURIComponent(s);
  } catch {
    return s;
  }
};

/** Path segments after a prefix, decoded, joined: '' for none. */
const rest = (parts: string[]) => parts.map(decode).join('/').replace(/\/+$/, '');

/** A path as segments of an address, each encoded: '' for the root. */
export const encodePath = (path: string) => (path ? '/' + path.split('/').map(encodeURIComponent).join('/') : '');

const segments = (pathname: string) => pathname.replace(/^#?\/*/, '').split('/');

/** The workspace's own prefix: `/r/<slug>` or `/house`. */
export const basePath = (base: Base) => (base.kind === 'house' ? '/house' : `/r/${encodeURIComponent(base.slug)}`);

/** A tab's address in a workspace (the router's path, without the `#`). */
export function tabPath(base: Base, tab: Tab, path = ''): string {
  return `${basePath(base)}/${base.kind === 'house' ? HOUSE_TABS[tab] : tab}${encodePath(path)}`;
}

/** The address of a place, without the `#`. */
export function placePath(p: Place): string {
  switch (p.at) {
    case 'resident':
      return tabPath({ kind: 'resident', slug: p.slug }, p.tab, p.path);
    case 'house':
      return tabPath({ kind: 'house' }, p.tab, p.path);
    case 'succession':
      return `/r/${encodeURIComponent(p.slug)}/succession${encodePath(p.path)}`;
    case 'work': {
      // Keep the citation separator readable on New task (client#144, example 30).
      const path = encodePath(p.path);
      return '/work' + (p.path.startsWith('new/') ? path.replaceAll('%3A', ':') : path);
    }
    case 'settings':
      return `/settings/${p.section}${encodePath(p.path)}`;
    case 'operator':
      return `/operator${encodePath(p.path)}`;
  }
}

/** A link's `href` for a place. */
export const placeHref = (p: Place) => `#${placePath(p)}`;

/** A tab's link in a workspace; with none (Work, which has no tabs), the old shape, which the redirect sends to the last resident. */
export const tabHref = (base: Base | null, { tab, path }: Location) => (base ? `#${tabPath(base, tab, path)}` : `#/${tab}${encodePath(path)}`);

/** The workspace an address's tabs belong to, or null for one that has none. */
export function baseOf(p: Place | null): Base | null {
  if (p?.at === 'resident' || p?.at === 'succession') return { kind: 'resident', slug: p.slug };
  if (p?.at === 'house') return { kind: 'house' };
  return null;
}

/** The place an address names, or null for one that is not today's shape. */
export function parsePlace(pathname: string): Place | null {
  const parts = segments(pathname);
  const [first, second, third] = parts;
  if (first === 'r' && second) {
    const slug = decode(second);
    if (third === 'succession') return { at: 'succession', slug, path: rest(parts.slice(3)) };
    if ((TABS as readonly string[]).includes(third)) return { at: 'resident', slug, tab: third as Tab, path: rest(parts.slice(3)) };
    return null;
  }
  if (first === 'house') {
    const tab = TABS.find((t) => HOUSE_TABS[t] === second);
    return tab ? { at: 'house', tab, path: rest(parts.slice(2)) } : null;
  }
  if (first === 'work') return { at: 'work', path: rest(parts.slice(1)) };
  if (first === 'settings' && SETTINGS_PAGES.includes(second as SettingsSection)) return { at: 'settings', section: second as SettingsSection, path: rest(parts.slice(2)) };
  if (first === 'operator') return { at: 'operator', path: rest(parts.slice(1)) };
  return null;
}

/** Whether a place is one of a workspace's tabs. */
export const isTabPlace = (p: Place | null): p is Extract<Place, { at: 'resident' | 'house' }> => p?.at === 'resident' || p?.at === 'house';

/**
 * Where an address that is not today's shape goes (client#30): old links
 * and bookmarks keep working. `resident` is the last resident's slug (or
 * the first's), `home` the last subject's root.
 *
 * - `#/chat/…`, `#/time/…`, `#/records/…`, `#/soul/…` → that resident's same tab and path
 * - `#/settings/queue/…`, `#/settings/work/…` → `#/work/…`
 * - `#/settings/succession/…` → her `#/r/<slug>/succession/…`
 * - `#/r/<slug>` (or an unknown tab) → her chat; `#/house` → its chat
 * - empty, `#/welcome` once signed in, or anything unknown → `home`
 */
export function legacyPath(pathname: string, { resident, home }: { resident: string | null; home: string }): string {
  const parts = segments(pathname);
  const [first, second] = parts;
  // The rest of the address as it was written: already encoded.
  const tail = (from: number) => {
    const t = parts.slice(from).join('/').replace(/\/+$/, '');
    return t ? `/${t}` : '';
  };
  const her = resident ? `/r/${encodeURIComponent(resident)}` : null;
  if ((TABS as readonly string[]).includes(first)) return her ? `${her}/${first}${tail(1)}` : home;
  if (first === 'settings' && (second === 'queue' || second === 'work')) return `/work${tail(2)}`;
  if (first === 'settings' && second === 'succession') return her ? `${her}/succession${tail(2)}` : home;
  if (first === 'r' && second) return `/r/${second}/chat`;
  if (first === 'house') return '/house/chat';
  return home;
}

/**
 * A subject's root (client#30): her chat, the house's chat, or Work.
 * Choosing a subject goes here, the current one included.
 */
export function rootOf(subject: { kind: 'resident'; slug: string } | { kind: 'house' } | { kind: 'work' }): string {
  if (subject.kind === 'work') return '/work';
  return tabPath(subject, 'chat');
}

/**
 * The last subject's root, for an empty address: the house, Work, or the
 * resident remembered (by id), else the first awake one.
 */
export function homePath(last: string | null, residents: { id: string; slug: string }[]): string {
  if (last === HOUSE_SUBJECT) return rootOf({ kind: 'house' });
  if (last === WORK_SUBJECT) return rootOf({ kind: 'work' });
  const r = residents.find((x) => x.id === last) ?? residents[0];
  return r ? rootOf({ kind: 'resident', slug: r.slug }) : rootOf({ kind: 'house' });
}
