import { useLayoutEffect, useMemo } from 'react';
import { useLocation, useNavigate } from 'react-router';
import { create } from 'zustand';
import { subjectBase, useSubject } from './resident';
import { baseOf, basePath, isTabPlace, parsePlace, placePath, tabHref, tabPath, type Base, type Location, type Place, type SettingsSection, type Tab } from './routes';

// Every move in the app is a navigation (client#30): the address is where
// you are, and these are the ways to change it. What the address alone
// cannot say is remembered here, in memory only, never as the truth: each
// tab's stack of places, per workspace and tab (so a tab tapped comes back
// where it was, and Back inside a tab steps to the page it came from);
// which tab each workspace was last on (the tab under a settings page);
// how many times each active tab was tapped again (its remount key); and
// which address each history entry holds, so Back can be the browser's
// own back when the entry before is the place Back means.

const keyOf = (base: Base, tab: Tab) => `${basePath(base)}|${tab}`;

interface NavMemory {
  /** Each workspace's tabs' stacks of in-tab paths, keyed `<base>|<tab>`; [''] is a tab at its root. */
  stacks: Record<string, string[]>;
  /** The tab each workspace (by its base path) was last on. */
  lastTab: Record<string, Tab>;
  /** How many times each tab was tapped while it was the one open: its subtree's key. */
  retaps: Record<string, number>;
  /** The address each history entry (React Router's `idx`) was last seen holding. */
  entries: Record<number, string>;
  /** The address arrived at a tab's place: its stack is cut back to it if it is on it, else it is pushed. */
  visit: (base: Base, tab: Tab, path: string) => void;
  retap: (base: Base, tab: Tab) => void;
  saw: (idx: number, pathname: string) => void;
}

export const useNavMemory = create<NavMemory>((set) => ({
  stacks: {},
  lastTab: {},
  retaps: {},
  entries: {},
  visit: (base, tab, path) =>
    set((s) => {
      const key = keyOf(base, tab);
      const stack = s.stacks[key] ?? [''];
      const at = stack.lastIndexOf(path);
      const next = at >= 0 ? stack.slice(0, at + 1) : [...stack, path];
      const b = basePath(base);
      const same = next.length === stack.length && next.every((p, i) => p === stack[i]);
      if (same && s.lastTab[b] === tab && s.stacks[key]) return {};
      return { stacks: { ...s.stacks, [key]: next }, lastTab: { ...s.lastTab, [b]: tab } };
    }),
  retap: (base, tab) =>
    set((s) => {
      const key = keyOf(base, tab);
      return { retaps: { ...s.retaps, [key]: (s.retaps[key] ?? 0) + 1 } };
    }),
  saw: (idx, pathname) => set((s) => (s.entries[idx] === pathname ? {} : { entries: { ...s.entries, [idx]: pathname } })),
}));

/** A tab's stack in a workspace; a tab never visited is at its root. */
export const stackOf = (m: Pick<NavMemory, 'stacks'>, base: Base, tab: Tab): string[] => m.stacks[keyOf(base, tab)] ?? [''];
export const topOf = (stack: string[]) => stack[stack.length - 1] ?? '';

/** A tab's remount key: bumped each time the tab is tapped while open (client#30). */
export const useRetaps = (base: Base | null, tab: Tab) => useNavMemory((m) => (base ? (m.retaps[keyOf(base, tab)] ?? 0) : 0));

/** The tab a workspace was last on, or chat. */
export const useLastTab = (base: Base | null): Tab => useNavMemory((m) => (base ? m.lastTab[basePath(base)] : undefined) ?? 'chat');

/** A tab's stack in a workspace, following it. */
export const useStack = (base: Base | null, tab: Tab): string[] => useNavMemory((m) => (base ? m.stacks[keyOf(base, tab)] : undefined) ?? ROOT);
const ROOT = [''];

const historyIndex = (): number | null => {
  const idx = (window.history.state as { idx?: unknown } | null)?.idx;
  return typeof idx === 'number' ? idx : null;
};

/** Keeps the memory in step with the address: once, under the router. */
export function useTrackLocation() {
  const location = useLocation();
  const visit = useNavMemory((m) => m.visit);
  const saw = useNavMemory((m) => m.saw);
  useLayoutEffect(() => {
    const idx = historyIndex();
    if (idx !== null) saw(idx, location.pathname);
    const place = parsePlace(location.pathname);
    const base = baseOf(place);
    if (isTabPlace(place) && base) visit(base, place.tab, place.path);
  }, [location, visit, saw]);
}

/** Where the address points now, or null for an address that is not today's shape. */
export function usePlace(): Place | null {
  const { pathname } = useLocation();
  return useMemo(() => parsePlace(pathname), [pathname]);
}

/** Where inside a page the address points: a settings page's, Work's or her succession's path, '' elsewhere. */
export function usePagePath(): string {
  const place = usePlace();
  return place && (place.at === 'settings' || place.at === 'work' || place.at === 'succession') ? place.path : '';
}

export interface Nav {
  place: Place | null;
  /** To a tab's place in this workspace. */
  go: (to: Location, opts?: { replace?: boolean }) => void;
  /** Deeper in the tab open now. */
  push: (path: string) => void;
  /** Back within the tab open now: the browser's back when the entry before is the page this came from, else that page; never past the tab's root. */
  back: () => void;
  /** A tab tapped: the tab where it was; the tab open now, tapped again, to its root with its state reset. */
  setTab: (tab: Tab) => void;
  /** A settings page, Work (`queue`) or her succession (`succession`); null closes a page, back to the tab under it. */
  setPage: (section: SettingsSection | null, path?: string) => void;
  /** Any address. */
  open: (path: string, opts?: { replace?: boolean }) => void;
}

/** The navigations, in the subject's workspace (client#30). */
export function useNav(): Nav {
  const navigate = useNavigate();
  const { pathname } = useLocation();
  const subject = useSubject();
  const kind = subject.kind;
  const slug = subject.slug;
  return useMemo(() => {
    const place = parsePlace(pathname);
    const base = subjectBase({ id: '', name: '', slug, kind });
    const mem = () => useNavMemory.getState();
    const active = (): Tab => (isTabPlace(place) ? place.tab : (base && mem().lastTab[basePath(base)]) || 'chat');
    const url = (tab: Tab, path: string) => (base ? tabPath(base, tab, path) : null);
    const open = (target: string | null, opts?: { replace?: boolean }) => {
      if (target && target !== pathname) void navigate(target, opts);
    };
    // Back as the browser's own back where the entry before is where Back goes; else a navigation there.
    const stepTo = (target: string | null) => {
      const idx = historyIndex();
      if (target && idx !== null && idx > 0 && mem().entries[idx - 1] === target) void navigate(-1);
      else open(target);
    };
    return {
      place,
      open,
      go: ({ tab, path }, opts) => open(url(tab, path), opts),
      push: (path) => open(url(active(), path)),
      back: () => {
        if (!base) return;
        const tab = active();
        const here = isTabPlace(place) ? place.path : '';
        if (here === '') return;
        const stack = stackOf(mem(), base, tab);
        const at = stack.lastIndexOf(here);
        stepTo(url(tab, at > 0 ? stack[at - 1] : ''));
      },
      setTab: (tab) => {
        if (!base) return;
        if (isTabPlace(place) && place.tab === tab) {
          mem().retap(base, tab);
          return open(url(tab, ''));
        }
        open(url(tab, topOf(stackOf(mem(), base, tab))));
      },
      setPage: (section, path = '') => {
        if (section === null) {
          if (!base) return;
          const tab = active();
          return stepTo(url(tab, topOf(stackOf(mem(), base, tab))));
        }
        if (section === 'queue') return open(placePath({ at: 'work', path }));
        if (section === 'succession') return open(placePath({ at: 'succession', slug, path }));
        open(placePath({ at: 'settings', section, path }));
      },
    };
  }, [navigate, pathname, kind, slug]);
}

/** A link to a tab's place in the subject's workspace (`#/r/<slug>/<tab>/<path>`, or the house's). */
export function useTabHref(): (to: Location) => string {
  const subject = useSubject();
  const base = subjectBase(subject);
  return (to) => tabHref(base, to);
}
