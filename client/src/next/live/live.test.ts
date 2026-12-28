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
