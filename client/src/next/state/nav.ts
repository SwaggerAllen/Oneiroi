import { useLayoutEffect, useMemo, useRef, type RefObject } from 'react';
import { useLocation, useNavigate } from 'react-router';
import { create } from 'zustand';
import { subjectBase, useSubject } from './resident';
import { baseOf, basePath, isTabPlace, parsePlace, placePath, tabHref, tabPath, type Base, type Location, type Place, type SettingsSection, type Tab } from './routes';

// Every move in the app is a navigation (client#30): the address is where
// you are, and these are the ways to change it. What the address alone
// cannot say is remembered here, in memory only, never as the truth: each
// bottom bar's tabs' stacks of places (so a tab tapped comes back where it
// was, and Back inside a tab steps to the page it came from); which tab
// each bar was last on (the tab under a settings page); and which address
// each history entry holds, so Back can be the browser's own back when the
// entry before is the place Back means.
//
// Every bottom bar keeps its tabs by one rule (the witness, 2026-12-11:
// "any place we use the bottom nav gets that treatment"): a bar is a
// scope (a workspace's `/r/<slug>` or `/house`, Work's `/work`, her
// succession's workspace, deliberation or a step), each tab's places are
// remembered under it, and `barTarget` says where a tap goes: the tab you
// are on, to its root; any other, to where it was left.

/** A bar's tab's key in the memory: `<scope>|<tab>`. */
export const barKey = (scope: string, tab: string) => `${scope}|${tab}`;
const keyOf = (base: Base, tab: Tab) => barKey(basePath(base), tab);

interface NavMemory {
  /** Last Queue or History filters, independent of the bar's stack (client#143). */
  backlogFilters: string;
  /** Each bar's tabs' stacks of places, keyed `<scope>|<tab>`; a workspace's tab at its root is ['']. */
  stacks: Record<string, string[]>;
  /** The tab each bar (by its scope; a workspace's is its base path) was last on. */
  lastTab: Record<string, string>;
  /** The address each history entry (React Router's `idx`) was last seen holding. */
  entries: Record<number, string>;
  /** Where each place's page was scrolled when it was left, keyed `<scope>|<place>`. */
  scroll: Record<string, number>;
  /** The place a bar's tap is returning to (`<scope>|<place>`): its page, mounting, takes back its scroll. */
  returning: string | null;
  /** A place arrived at under a bar's tab: its stack (from `root`, '' by default) is cut back to it if it is on it, else it is pushed. */
  visit: (scope: string, tab: string, path: string, root?: string) => void;
  saw: (idx: number, pathname: string) => void;
  /** A page left at a scroll. */
  keepScroll: (key: string, top: number) => void;
  /** A tap returning to a place. */
  returnTo: (key: string | null) => void;
}

export const useNavMemory = create<NavMemory>((set) => ({
  backlogFilters: '',
  stacks: {},
  lastTab: {},
  entries: {},
  scroll: {},
  returning: null,
  visit: (scope, tab, path, root = '') =>
    set((s) => {
      const key = barKey(scope, tab);
      const stack = s.stacks[key] ?? [root];
      const at = stack.lastIndexOf(path);
      const next = at >= 0 ? stack.slice(0, at + 1) : [...stack, path];
      const same = next.length === stack.length && next.every((p, i) => p === stack[i]);
      if (same && s.lastTab[scope] === tab && s.stacks[key]) return {};
      return { stacks: { ...s.stacks, [key]: next }, lastTab: { ...s.lastTab, [scope]: tab } };
    }),
  saw: (idx, pathname) => set((s) => (s.entries[idx] === pathname ? {} : { entries: { ...s.entries, [idx]: pathname } })),
  keepScroll: (key, top) => set((s) => (s.scroll[key] === top ? {} : { scroll: { ...s.scroll, [key]: top } })),
  returnTo: (key) => set((s) => (s.returning === key ? {} : { returning: key })),
}));

/** A tab's stack in a workspace; a tab never visited is at its root. */
export const stackOf = (m: Pick<NavMemory, 'stacks'>, base: Base, tab: Tab): string[] => m.stacks[keyOf(base, tab)] ?? [''];
export const topOf = (stack: string[]) => stack[stack.length - 1] ?? '';

/**
 * Where a bar's tab, tapped, goes (the one rule for every bottom bar):
 * the tab you are on (`at`), to its root; any other, to the place it was
 * left, else its root.
 */
export function barTarget(m: Pick<NavMemory, 'stacks'>, scope: string, tab: string, at: string | null, root: string): string {
  if (tab === at) return root;
  const stack = m.stacks[barKey(scope, tab)];
  return stack ? topOf(stack) : root;
}

/**
 * A bottom bar's tabs kept (the witness, 2026-12-11), for a bar that is
 * not the shell's own four (Work's, her succession's): the place open
 * (`path`, its query included) is remembered under the tab it sits under
 * (`at`, none for a page under no tab), and the returned `select` opens
 * a tab tapped by `barTarget`'s rule, through `open`. A tap that returns
 * to a place left marks it, so its page takes back its scroll
 * (`useKeptScroll`).
 */
export function useBarTabs<K extends string>({
  scope,
  at,
  path,
  root,
  open,
}: {
  scope: string;
  at: K | null;
  path: string;
  root: (tab: K) => string;
  open: (path: string) => void;
}): (tab: K) => void {
  const visit = useNavMemory((m) => m.visit);
  useLayoutEffect(() => {
    if (at !== null) visit(scope, at, path, root(at));
    // `root` is a rule, not state: a new function each render says nothing new.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [scope, at, path, visit]);
  return (tab) => {
    const m = useNavMemory.getState();
    const target = barTarget(m, scope, tab, at, root(tab));
    m.returnTo(tab === at ? null : barKey(scope, target));
    open(target);
  };
}

/**
 * A page's scroll kept under its bar (the witness, 2026-12-11): while
 * it is up its scroll is noted under `key` (`<scope>|<place>`), and a
 * bar's tap returning to it puts the scroll back once the page is tall
 * enough, trying for a second while its reads settle. A change of key
 * alone (such as a filter) leaves the current scroll in place.
 */
export function useKeptScroll(ref: RefObject<HTMLElement | null>, key: string | null, resetOn?: string) {
  // Only a reused container needs resetting. A bar return restores last.
  const previousPath = useRef(resetOn);
  useLayoutEffect(() => {
    const el = ref.current;
    if (el && resetOn !== undefined && resetOn !== previousPath.current) el.scrollTop = 0;
    previousPath.current = resetOn;
  }, [ref, resetOn]);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el || !key) return;
    const m = useNavMemory.getState();
    let frame = 0;
    if (m.returning === key) {
      m.returnTo(null);
      const want = m.scroll[key] ?? 0;
      let tries = 0;
      const put = () => {
        el.scrollTop = want;
        if (Math.abs(el.scrollTop - want) > 1 && tries++ < 60) frame = requestAnimationFrame(put);
      };
      put();
    }
    let top = el.scrollTop;
    const note = () => {
      top = el.scrollTop;
    };
    el.addEventListener('scroll', note, { passive: true });
    return () => {
      cancelAnimationFrame(frame);
      el.removeEventListener('scroll', note);
      useNavMemory.getState().keepScroll(key, top);
    };
  }, [ref, key]);
}

/** The tab a workspace was last on, or chat. */
export const useLastTab = (base: Base | null): Tab => useNavMemory((m) => (base ? (m.lastTab[basePath(base)] as Tab | undefined) : undefined) ?? 'chat');

/** A tab's stack in a workspace, following it. */
export const useStack = (base: Base | null, tab: Tab): string[] => useNavMemory((m) => (base ? m.stacks[keyOf(base, tab)] : undefined) ?? ROOT);
const ROOT = [''];

export const historyIndex = (): number | null => {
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
    if (isTabPlace(place) && base) visit(basePath(base), place.tab, place.path);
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
  /** A tab tapped: the tab where it was; the tab open now, tapped again, to its root. */
  setTab: (tab: Tab) => void;
  /** A settings page, Work (`queue`) or her succession (`succession`); null closes a page, back to the tab under it. */
  setPage: (section: SettingsSection | null, path?: string) => void;
  /** Any address. */
  open: (path: string, opts?: { replace?: boolean }) => void;
}

/** The navigations, in the subject's workspace (client#30). */
export function useNav(): Nav {
  const navigate = useNavigate();
  const { pathname, search, hash } = useLocation();
  const subject = useSubject();
  const kind = subject.kind;
  const slug = subject.slug;
  return useMemo(() => {
    const place = parsePlace(pathname);
    const base = subjectBase({ id: '', name: '', slug, kind });
    const mem = () => useNavMemory.getState();
    const active = (): Tab => (isTabPlace(place) ? place.tab : base && (mem().lastTab[basePath(base)] as Tab | undefined)) || 'chat';
    const url = (tab: Tab, path: string) => (base ? tabPath(base, tab, path) : null);
    // Skipped only for the address open now, its query and fragment included (client#181):
    // `doc/X?review=1.2` to `doc/X` is a navigation.
    const here = `${pathname}${search}${hash}`;
    const open = (target: string | null, opts?: { replace?: boolean }) => {
      if (target && target !== here) void navigate(target, opts);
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
        // Every bar's one rule (barTarget): the tab open now, tapped again, to its root by the address alone (client#31); any other where it was left.
        open(url(tab, barTarget(mem(), basePath(base), tab, isTabPlace(place) ? place.tab : null, '')));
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
  }, [navigate, pathname, search, hash, kind, slug]);
}

/** A link to a tab's place in the subject's workspace (`#/r/<slug>/<tab>/<path>`, or the house's). */
export function useTabHref(): (to: Location) => string {
  const subject = useSubject();
  const base = subjectBase(subject);
  return (to) => tabHref(base, to);
}
