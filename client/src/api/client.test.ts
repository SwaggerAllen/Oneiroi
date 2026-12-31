import { afterEach, describe, expect, it, vi } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { api, isRecordedLate, READ_TIMEOUT_MS, RequestFailed, RequestTimedOut, whyFailed } from './client';

// The house page's reads hung about forty seconds in production, until the
// phone's browser gave up, and the page said nothing (2026-12-13): a read
// past its timeout is aborted here and arrives as a failure the page names.
describe('the read timeout', () => {
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  /** A fetch that never answers, until its signal aborts it. */
  const hanging = () => {
    const signals: (AbortSignal | undefined)[] = [];
    vi.stubGlobal('fetch', (_path: string, init?: RequestInit) => {
      signals.push(init?.signal ?? undefined);
      return new Promise((_resolve, reject) => {
        init?.signal?.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')));
      });
    });
    return signals;
  };

  it('turns a hung read of the house into a timed-out failure', async () => {
    vi.useFakeTimers();
    const signals = hanging();
    const read = api.householdShelf(0);
    const caught = read.catch((e: unknown) => e);
    await vi.advanceTimersByTimeAsync(READ_TIMEOUT_MS - 1);
    expect(signals[0]?.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    const error = await caught;
    expect(error).toBeInstanceOf(RequestTimedOut);
    expect(signals[0]?.aborted).toBe(true);
    expect(whyFailed(error)).toBe('the server did not answer within 20 seconds');
  });

  it('times out the files and the unread counts too', async () => {
    vi.useFakeTimers();
    hanging();
    const files = api.householdFiles().catch((e: unknown) => e);
    const unread = api.unread().catch((e: unknown) => e);
    await vi.advanceTimersByTimeAsync(READ_TIMEOUT_MS);
    expect(await files).toBeInstanceOf(RequestTimedOut);
    expect(await unread).toBeInstanceOf(RequestTimedOut);
  });

  it("keeps a proxy's 502 a failed request with its status", async () => {
    vi.stubGlobal('fetch', () => Promise.resolve(new Response('<html>Bad gateway</html>', { status: 502 })));
    const error = await api.householdShelf(0).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(RequestFailed);
    expect(whyFailed(error)).toBe('the server answered with an error (502)');
  });

  it('reads turn evidence with a safely encoded turn reference', async () => {
    const payload = { turn_ref: 'n?1', facts: [] };
    const fetch = vi.fn(async () => Response.json(payload));
    vi.stubGlobal('fetch', fetch);
    expect(await api.turnLearning('r1', 'n?1')).toEqual(payload);
    expect(fetch).toHaveBeenCalledWith('/v1/residents/r1/retrieval/turns/n%3F1', expect.objectContaining({ method: 'GET' }));
  });

  it('says an unreachable server plainly', () => {
    expect(whyFailed(new TypeError('Failed to fetch'))).toBe('the server could not be reached');
  });
});

it('only the individual tool-use read sends a resident id', async () => {
  const fetch = vi.fn(async (_path: string) => Response.json({ counts: [] }));
  vi.stubGlobal('fetch', fetch);
  try {
    await api.toolUse({ resident: 'r1' });
    await api.toolUse('household');
    await api.toolUse('platform');
    expect(fetch.mock.calls.map(([path]) => path)).toEqual(['/v1/residents/r1/tool-use', '/v1/household/tool-use', '/v1/ops/tool-use']);
  } finally {
    vi.unstubAllGlobals();
  }
});

// Task #257's calls (client#43, seshat/turns#2), held to the server's own
// routes: each request is matched against lib/oneiroi_web/routes/sunna.ex
// (read from the repository; the suite runs from client/),
// so a path the router has no route for fails here, as the sessions read
// once did (`/v1/households/:household/tasks/:task/sessions`, which no
// route matches) while the screen's tests mocked the api function.
describe("a task's sessions and rounds reach the server's routes", () => {
  afterEach(() => vi.unstubAllGlobals());

  /** The witness's routes in sunna.ex, as verb and a pattern of the full path. */
  const routes = (() => {
    const source = readFileSync(resolve(process.cwd(), '../lib/oneiroi_web/routes/sunna.ex'), 'utf8');
    return [...source.matchAll(/\{:witness,\s*:(get|post|put|delete),\s*"([^"]+)"/g)].map(([, verb, path]) => ({
      verb: verb.toUpperCase(),
      pattern: new RegExp(`^/v1${path.replace(/:[a-z_]+/g, '[^/?]+')}(\\?.*)?$`),
    }));
  })();
  const routed = (method: string, path: string) => routes.some((r) => r.verb === method && r.pattern.test(path));

  it('asks for each on a route the server has', async () => {
    const fetch = vi.fn(async (_path: string, _init?: RequestInit) => Response.json({ residents: [], worker: null, rounds: [], key: 'work-7-r1', ok: true }));
    vi.stubGlobal('fetch', fetch);
    await api.householdTaskSessions(7);
    await api.householdTaskSessionOpen(7, 'r1');
    await api.householdTaskRounds(7);
    await api.householdTaskRoundStop(7, 'threads/work-task-7');
    const asked = fetch.mock.calls.map(([path, init]) => ({ method: init?.method ?? 'GET', path }));
    expect(asked).toEqual([
      { method: 'GET', path: '/v1/household/queue/tasks/7/sessions' },
      { method: 'POST', path: '/v1/household/queue/tasks/7/sessions/r1' },
      { method: 'GET', path: '/v1/household/queue/tasks/7/rounds' },
      { method: 'POST', path: '/v1/household/queue/tasks/7/rounds/stop' },
    ]);
    for (const a of asked) expect(routed(a.method, a.path), `${a.method} ${a.path} has no route in sunna.ex`).toBe(true);
  });

  it('would fail a path the router has no route for', () => {
    expect(routed('GET', '/v1/households/h1/tasks/7/sessions')).toBe(false);
  });
});

// The citation picker's reads (client#46 to client#51), each matched against
// the server's routes: the account (gaia.ex), the reach read, the house read
// and search, a resident's search, versions and follow (seshat.ex).
describe("the citation picker's reads reach the server's routes", () => {
  afterEach(() => vi.unstubAllGlobals());

  const routesOf = (file: string) => {
    const source = readFileSync(resolve(process.cwd(), `../lib/oneiroi_web/routes/${file}`), 'utf8');
    return [...source.matchAll(/\{:witness,\s*:(get|post|put|delete),\s*"([^"]+)"/g)].map(([, verb, path]) => ({
      verb: verb.toUpperCase(),
      pattern: new RegExp(`^/v1${path.replace(/:[a-z_]+/g, '[^/?]+')}(\\?.*)?$`),
    }));
  };
  const routes = [...routesOf('gaia.ex'), ...routesOf('seshat.ex'), ...routesOf('kumbukumbu.ex')];
  const routed = (method: string, path: string) => routes.some((r) => r.verb === method && r.pattern.test(path));

  it('asks for each on a route the server has', async () => {
    const fetch = vi.fn(async (_path: string, _init?: RequestInit) => Response.json({ documents: [], results: [], versions: [] }));
    vi.stubGlobal('fetch', fetch);
    await api.me();
    await api.householdReach('r1', ['design/x.md']);
    await api.householdRead('threads/plans');
    await api.householdSearch('week', 'everything');
    await api.citationFollow('r1', 'lily:letter/3');
    await api.citationFollow('r1', `lily:design/x.md@${'a'.repeat(40)}`, true);
    const asked = fetch.mock.calls.map(([path, init]) => ({ method: init?.method ?? 'GET', path, body: init?.body ?? null }));
    expect(asked.map(({ method, path }) => ({ method, path }))).toEqual([
      { method: 'GET', path: '/v1/me' },
      { method: 'POST', path: '/v1/residents/r1/household/reach' },
      { method: 'GET', path: '/v1/household/read?path=threads%2Fplans' },
      { method: 'GET', path: '/v1/household/search?q=week&scope=everything' },
      { method: 'GET', path: '/v1/residents/r1/library/follow?citation=lily%3Aletter%2F3' },
      { method: 'GET', path: `/v1/residents/r1/library/follow?citation=lily%3Adesign%2Fx.md%40${'a'.repeat(40)}&pinned=true` },
    ]);
    expect(JSON.parse(String(asked[1].body))).toEqual({ paths: ['design/x.md'] });
    for (const a of asked) expect(routed(a.method, a.path), `${a.method} ${a.path} has no route`).toBe(true);
  });
});

// A command recorded with the server's read copy late (conventions §8) is
// answered as an error of its own kind: the client says it was recorded,
// never that it failed.
describe('a command recorded late', () => {
  afterEach(() => vi.unstubAllGlobals());

  const late = { kind: 'seshat_recorded_late', site: 'seshat_router_late', meaning: 'the command was recorded; the read copy had not caught up in time', remedy: "don't send it again; read it in a moment", request_id: 'r' };

  it('is said as recorded, not as a failure', async () => {
    vi.stubGlobal('fetch', () => Promise.resolve(Response.json({ error: late }, { status: 422 })));
    const error = await api.householdShelf(0).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(RequestFailed);
    expect((error as RequestFailed).recorded).toBe(true);
    expect((error as RequestFailed).message).toMatch(/^Recorded: the command was recorded/);
    expect(whyFailed(error)).toMatch(/^Recorded: /);
    expect(whyFailed(error)).not.toMatch(/failed|refused/);
  });

  it('tells only the _recorded_late kinds apart', () => {
    expect(isRecordedLate(late)).toBe(true);
    expect(isRecordedLate({ kind: 'gaia_report_recorded_late' })).toBe(true);
    expect(isRecordedLate({ kind: 'seshat_dispatch_failed' })).toBe(false);
    expect(isRecordedLate(null)).toBe(false);
    const failed = new RequestFailed(422, { ...late, kind: 'seshat_dispatch_failed', meaning: 'the command bus failed' });
    expect(failed.recorded).toBe(false);
    expect(failed.message).toBe('the command bus failed');
  });
});
