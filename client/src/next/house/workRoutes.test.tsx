import { act, cleanup, render } from '@testing-library/react';
import { useEffect } from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import { createMemoryRouter } from 'react-router';
import { parsePlace, placePath } from '../state/routes';
import { parseWorkPath, routeText, useWorkNav, workHref, workPath, type WorkRoute } from './workRoutes';

// client#181: a Work address carries the citation, thread, activity or
// member it names whole, whatever its characters, through a link and
// through a navigation alike. The router folds `//` to `/`, resolves
// `.` and `..` segments and drops a trailing `/`, and a path's first
// `?` starts its query: a pull request stored as its address reached the
// document screen as `https:/github.com/…`, no review of it there.

afterEach(cleanup);

/** A seeded generator, so a failing case is the same case again. */
function rng(seed: number) {
  // mulberry32: well spread from the first draw, even for small seeds.
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
  };
}
type R = () => number;
const pick = <T,>(r: R, xs: readonly T[]): T => xs[Math.floor(r() * xs.length)];
const some = <T,>(r: R, lo: number, hi: number, f: () => T): T[] => Array.from({ length: lo + Math.floor(r() * (hi - lo + 1)) }, f);

const WORDS = ['plans', 'week.md', 'a b', 'x%20y', '100%', 'ü', 'é.md', '~t', 'a+b', 'q&a', 'v=1', 'pull', '321', 'file.name.md', 'café'] as const;
const NASTY = ['/', '/', '.', '..', '%', '?', '#', 'a', ':', '@', '\\', ' ', '&', '=', '%2F', '%3F', 'session'] as const;
const pin = (r: R) => (r() < 0.4 ? `@${pick(r, ['4e1c9a2', 'abc1234def', 'aaaaaaa0000000000000000000000000000000a1'])}` : '');
const path = (r: R) => some(r, 1, 3, () => pick(r, WORDS)).join('/');

/** Citations in every form a review's artifact or a document takes, and strings of what an address cannot carry as it is. */
function citation(r: R): string {
  switch (pick(r, ['house', 'member', 'pr', 'url', 'nasty'] as const)) {
    case 'house':
      return `house/${pick(r, ['rook', 'strut'])}:${pick(r, ['doc', 'thread'])}/${path(r)}${pin(r)}`;
    case 'member':
      return `${pick(r, ['lily', 'scarlett'])}:${pick(r, ['design', 'journal', 'bookmark', 'notes'])}/${path(r)}${pin(r)}`;
    case 'pr':
      return `github/${pick(r, ['SwaggerAllen', 'o'])}/${pick(r, ['Oneiroi', 'r'])}:pr/${1 + Math.floor(r() * 999)}`;
    case 'url': {
      const query = r() < 0.5 ? `?${some(r, 1, 3, () => `${pick(r, ['q', 'x', 'utm'])}=${pick(r, WORDS)}`).join('&')}` : '';
      const fragment = r() < 0.4 ? `#${pick(r, ['part-2', 'L10-L20', '', 'a/b'])}` : '';
      const slash = r() < 0.3 ? '/' : '';
      return `${pick(r, ['https', 'http'])}://${pick(r, ['github.com/o/r/pull/321', 'example.com', 'medium.com/@lily', 'a.b.c:8080'])}/${path(r)}${slash}${query}${fragment}${pin(r)}`;
    }
    case 'nasty':
      return r() < 0.3 ? pick(r, ['.', '..', 'a/./b', '../x', 'x/..', 'session', 'session/3/lily', '/', '//', 'a//b/']) : some(r, 1, 10, () => pick(r, NASTY)).join('');
  }
}

/** Each Work route that carries a value, built by workPath, and the route it must read back as. */
function cases(v: string, review: string | null): [string, WorkRoute][] {
  return [
    [workPath.doc(v), { page: 'doc', citation: v }],
    [workPath.doc(v, review), review ? { page: 'doc', citation: v, review } : { page: 'doc', citation: v }],
    [workPath.reviewIt(v, review ?? '9.2'), { page: 'doc', citation: v, review: review ?? '9.2' }],
    [workPath.newTask(v), { page: 'new-task', citation: v }],
    [workPath.chat(v), { page: 'chat', thread: v }],
    [workPath.session(9, v), { page: 'chat', thread: null, session: { task: 9, who: v } }],
    [workPath.activity(9, v), { page: 'activity', number: 9, act: v }],
    [workPath.template(v), { page: 'template', name: v }],
    [workPath.templateActivity(v, v), { page: 'template-activity', name: v, at: v }],
  ];
}

/** A Work page's route as the screen reads it from an address: its path through parsePlace, its query as it is. */
function readBack(pathname: string, search: string): WorkRoute | null {
  const place = parsePlace(pathname);
  return place?.at === 'work' ? parseWorkPath(`${place.path}${search}`) : null;
}

const SEEDS = Array.from({ length: 300 }, (_, i) => i + 1);

it('the generator reaches every form', () => {
  const seen = new Set(SEEDS.map((seed) => {
    const v = citation(rng(seed));
    return v.startsWith('house/') ? 'house' : v.startsWith('github/') ? 'pr' : /^https?:\/\//.test(v) ? 'url' : /^(lily|scarlett):/.test(v) ? 'member' : 'nasty';
  }));
  expect([...seen].sort()).toEqual(['house', 'member', 'nasty', 'pr', 'url']);
});

describe('a Work address carries its value whole (client#181)', () => {
  it('through a link: the address workHref writes reads back as the route it was written for', () => {
    for (const seed of SEEDS) {
      const r = rng(seed);
      const v = citation(r);
      for (const [p, route] of cases(v, pick(r, [null, '12.3', '197.11']))) {
        const href = workHref(p);
        const at = href.indexOf('?');
        const [pathname, search] = at < 0 ? [href.slice(1), ''] : [href.slice(1, at), href.slice(at)];
        expect({ seed, v, p, got: readBack(pathname, search) }).toEqual({ seed, v, p, got: route });
      }
    }
  });

  it('through a navigation: what the router holds after it reads back as the route it was written for', async () => {
    const router = createMemoryRouter([{ path: '*', element: null }], { initialEntries: ['/work'] });
    for (const seed of SEEDS) {
      const r = rng(seed);
      const v = citation(r);
      for (const [p, route] of cases(v, pick(r, [null, '12.3']))) {
        const at = p.indexOf('?');
        // The very string useWorkNav navigates to.
        await router.navigate(at < 0 ? placePath({ at: 'work', path: p }) : `${placePath({ at: 'work', path: p.slice(0, at) })}${p.slice(at)}`);
        const { pathname, search } = router.state.location;
        expect({ seed, v, p, got: readBack(pathname, search) }).toEqual({ seed, v, p, got: route });
      }
    }
  });

  it("through the app's own navigation hook over the window's hash", async () => {
    const hook: { nav: (p: string) => void } = { nav: () => undefined };
    function Hook() {
      const nav = useWorkNav();
      useEffect(() => {
        hook.nav = nav;
      });
      return null;
    }
    render(<Hook />);
    for (const seed of SEEDS.slice(0, 60)) {
      const r = rng(seed);
      const v = citation(r);
      for (const [p, route] of cases(v, pick(r, [null, '12.3']))) {
        // From Work's root each time, so each navigation is one.
        await act(async () => hook.nav(''));
        await act(async () => hook.nav(p));
        const hash = window.location.hash.slice(1);
        const at = hash.indexOf('?');
        const got = at < 0 ? readBack(hash, '') : readBack(hash.slice(0, at), hash.slice(at));
        expect({ seed, v, p, got }).toEqual({ seed, v, p, got: route });
      }
    }
  });

  it("through the app's own navigation hook, from the same path with another query and back (client#181)", async () => {
    const hook: { nav: (p: string) => void } = { nav: () => undefined };
    function Hook() {
      const nav = useWorkNav();
      useEffect(() => {
        hook.nav = nav;
      });
      return null;
    }
    render(<Hook />);
    const landed = () => {
      const hash = window.location.hash.slice(1);
      const at = hash.indexOf('?');
      return at < 0 ? readBack(hash, '') : readBack(hash.slice(0, at), hash.slice(at));
    };
    for (const seed of SEEDS.slice(0, 80)) {
      const r = rng(seed);
      const v = citation(r);
      const review = pick(r, ['12.3', '197.11', '1.2']);
      const other = review === '1.2' ? '4.5' : '1.2';
      // Each step changes only the query; the path stays.
      const steps: [string, WorkRoute][] = [
        [workPath.doc(v, review), { page: 'doc', citation: v, review }],
        [workPath.doc(v), { page: 'doc', citation: v }],
        [workPath.doc(v, review), { page: 'doc', citation: v, review }],
        [workPath.doc(v, other), { page: 'doc', citation: v, review: other }],
        [workPath.doc(v), { page: 'doc', citation: v }],
      ];
      await act(async () => hook.nav(''));
      for (const [p, route] of steps) {
        await act(async () => hook.nav(p));
        expect({ seed, v, p, got: landed() }).toEqual({ seed, v, p, got: route });
      }
    }
  });

  it('a review address to the same document without it, and back, by name', async () => {
    const hook: { nav: (p: string) => void } = { nav: () => undefined };
    function Hook() {
      const nav = useWorkNav();
      useEffect(() => {
        hook.nav = nav;
      });
      return null;
    }
    render(<Hook />);
    const at = () => window.location.hash.slice(1);
    await act(async () => hook.nav(workPath.doc('house/rook:doc/plans/week.md', '1.2')));
    expect(at()).toBe('/work/doc/house/rook%3Adoc/plans/week.md?review=1.2');
    await act(async () => hook.nav(workPath.doc('house/rook:doc/plans/week.md')));
    expect(at()).toBe('/work/doc/house/rook%3Adoc/plans/week.md');
    await act(async () => hook.nav(workPath.doc('house/rook:doc/plans/week.md', '1.2')));
    expect(at()).toBe('/work/doc/house/rook%3Adoc/plans/week.md?review=1.2');
  });

  it('a pull request as its address and a page with a query and a fragment, by name', () => {
    for (const v of ['https://github.com/SwaggerAllen/Oneiroi/pull/503', 'https://example.com/essay?a=1&b=2#part-2@abc1234', 'https://medium.com/@lily/post/', 'a/./b/..']) {
      const href = workHref(workPath.reviewIt(v, '1.4'));
      expect(href).not.toContain('//');
      expect(href.slice(1).split('/')).not.toContain('.');
      expect(readBack(href.slice(1), '')).toEqual({ page: 'doc', citation: v, review: '1.4' });
    }
    // A thread whose path begins \`session\` is that thread, never a task's session.
    expect(readBack(workHref(workPath.chat('session/3/lily')).slice(1), '')).toEqual({ page: 'chat', thread: 'session/3/lily' });
  });

  it("a document's path still reads as one in the address, and older addresses still open", () => {
    expect(workHref(workPath.doc('house/rook:doc/plans/week.md'))).toBe('#/work/doc/house/rook%3Adoc/plans/week.md');
    expect(workHref(workPath.doc('github/o/r:pr/5', '1.4'))).toBe('#/work/doc/github/o/r%3Apr/5?review=1.4');
    expect(parseWorkPath('doc/lily:design/x.md@4e1c9a2?review=9.2')).toEqual({ page: 'doc', citation: 'lily:design/x.md@4e1c9a2', review: '9.2' });
    expect(parseWorkPath('doc/house/x 100%.md')).toEqual({ page: 'doc', citation: 'house/x 100%.md' });
  });

  it('escapes only what the address cannot carry', () => {
    expect(routeText('house/rook:doc/a.md')).toBe('house/rook:doc/a.md');
    expect(routeText('https://x.com/a/')).toBe('https:%2F/x.com/a%2F');
    expect(routeText('a?b#c%d')).toBe('a%3Fb%23c%25d');
    expect(routeText('./a/../b')).toBe('%2E/a/%2E%2E/b');
  });
});
