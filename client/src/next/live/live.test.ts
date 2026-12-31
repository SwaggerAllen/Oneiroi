import { QueryClient } from '@tanstack/react-query';
import { afterEach, describe, expect, it, vi } from 'vitest';

// A work session made private after the join (sunna/work#3, item 5 of
// 257.10): the server pushes `locked` on the session's channel and stops
// it. The page is told at once, and the channel is left.

const channels: { topic: string; handlers: Map<string, (p: unknown) => void>; left: number }[] = [];

vi.mock('phoenix', () => {
  class Channel {
    handlers = new Map<string, (p: unknown) => void>();
    left = 0;
    topic: string;
    constructor(topic: string) {
      this.topic = topic;
    }
    on(event: string, fn: (p: unknown) => void) {
      this.handlers.set(event, fn);
      return 0;
    }
    join() {
      const push = { receive: () => push };
      return push;
    }
    leave() {
      this.left += 1;
    }
  }
  class Socket {
    onOpen() {}
    onError() {}
    onClose() {}
    connect() {}
    disconnect() {}
    channel(topic: string) {
      const c = new Channel(topic);
      channels.push(c);
      return c;
    }
  }
  return { Socket };
});

const { api } = await import('../../api/client');
const { Live } = await import('./live');

describe("a work session's channel (sunna/work#3)", () => {
  afterEach(() => {
    channels.length = 0;
    vi.restoreAllMocks();
  });

  it('says locked to the page and leaves the channel', async () => {
    vi.spyOn(api, 'socketToken').mockResolvedValue({ token: 't' } as never);
    const live = new Live({ invalidateQueries: () => Promise.resolve() } as never);
    await live.start();
    const locked = vi.fn();
    const quiet = () => undefined;
    live.session('r1', 'work-1-r1', { joined: quiet, started: quiet, status: quiet, turn: quiet, settled: quiet, failed: quiet, locked });
    await live.ready;
    await Promise.resolve();
    const channel = channels.find((c) => c.topic === 'session:r1:work-1-r1');
    expect(channel).toBeTruthy();
    channel?.handlers.get('locked')?.({ reason: 'private' });
    expect(locked).toHaveBeenCalledWith('private');
    expect(channel?.left).toBe(1);
  });
});

describe("the house's backlog notices (apsu#98)", () => {
  afterEach(() => {
    channels.length = 0;
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  const join = async (queries: QueryClient) => {
    vi.spyOn(api, 'socketToken').mockResolvedValue({ token: 't' } as never);
    const live = new Live(queries);
    await live.start();
    live.house('h1');
    await live.ready;
    await Promise.resolve();
    const channel = channels.find((c) => c.topic === 'house:h1');
    expect(channel).toBeTruthy();
    return (notice: object) => channel?.handlers.get('notice')?.({ kind: 'BacklogArranged', stream: 'queue', ref: null, position: 9, ...notice });
  };

  const invalidated = (spy: { mock: { calls: unknown[][] } }) => spy.mock.calls.map((c) => (c[0] as { queryKey?: unknown[] }).queryKey);

  it('reads nothing for a revision the page already holds, and only the order’s reads for one it does not', async () => {
    const queries = new QueryClient();
    queries.setQueryData(['household', 'queue', 'backlog'], { revision: 'r2', entries: [], finished: [] });
    const spy = vi.spyOn(queries, 'invalidateQueries');
    const notice = await join(queries);
    vi.useFakeTimers();

    notice({ changed: ['backlog'], revision: 'r2' });
    vi.advanceTimersByTime(1_000);
    expect(spy).not.toHaveBeenCalled();

    notice({ changed: ['backlog'], revision: 'r3', position: 10 });
    vi.advanceTimersByTime(1_000);
    const keys = invalidated(spy);
    expect(keys).toContainEqual(['household', 'queue', 'backlog']);
    expect(keys).toContainEqual(['household', 'queue', 'activities']);
    expect(keys).not.toContainEqual(['household', 'queue']);
  });

  it('waits for its own arrangement to answer before deciding: the answer’s revision then reads nothing', async () => {
    const queries = new QueryClient();
    queries.setQueryData(['household', 'queue', 'backlog'], { revision: 'r1', entries: [], finished: [] });
    const spy = vi.spyOn(queries, 'invalidateQueries');
    const notice = await join(queries);
    vi.useFakeTimers();
    let answer!: () => void;
    const answered = new Promise<void>((resolve) => { answer = resolve; });
    const saving = queries.getMutationCache().build(queries, {
      mutationKey: ['household', 'queue', 'arrange-backlog'],
      mutationFn: () => answered,
    });
    const done = saving.execute(undefined);

    // Its notice lands before its answer, as the server sends it once the fold commits.
    notice({ changed: ['backlog'], revision: 'r2' });
    vi.advanceTimersByTime(2_000);
    expect(spy).not.toHaveBeenCalled();

    queries.setQueryData(['household', 'queue', 'backlog'], { revision: 'r2', entries: [], finished: [] });
    answer();
    await vi.runAllTimersAsync();
    await done;
    vi.advanceTimersByTime(2_000);
    expect(spy).not.toHaveBeenCalled();
  });

  it('still reads the whole queue for a notice that names nothing', async () => {
    const queries = new QueryClient();
    const spy = vi.spyOn(queries, 'invalidateQueries');
    const notice = await join(queries);
    vi.useFakeTimers();
    notice({ kind: 'TaskLabelsChanged' });
    vi.advanceTimersByTime(1_000);
    expect(invalidated(spy)).toContainEqual(['household', 'queue']);
  });
});
