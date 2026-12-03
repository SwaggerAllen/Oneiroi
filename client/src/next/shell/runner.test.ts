import { describe, expect, it } from 'vitest';
import { composerRefusal, offlineOf, runnerChip } from './runner';
import { onPlatform, runnerLimited, runnerOffline, runnerOnline, runtime } from './runnerData';

const now = new Date('2026-12-03T22:15:00Z');

describe("her runner's chip (brain#158)", () => {
  it('says nothing while her turns run on the platform', () => {
    expect(runnerChip(onPlatform, now)).toBeNull();
    expect(runnerChip(undefined, now)).toBeNull();
  });

  it('says online, offline since when with what it holds, or limited until when', () => {
    expect(runnerChip(runnerOnline, now)).toEqual({ tone: 'online', text: 'Runner online' });
    const off = runnerChip(runnerOffline, now);
    expect(off?.tone).toBe('offline');
    expect(off?.text).toMatch(/^Runner offline since \d\d:\d\d · holding 2$/);
    expect(runnerChip(runtime({ runner: { online: false, last_seen_at: null } }), now)?.text).toBe('Runner offline, never seen');
    expect(runnerChip(runnerLimited, now)?.tone).toBe('limited');
    expect(runnerChip(runnerLimited, now)?.text).toMatch(/^Runner limited until /);
  });
});

describe('the composer under "don\'t accept" (brain#158)', () => {
  it('refuses while the runner is offline or limited, and only under dont_accept on a runner', () => {
    expect(composerRefusal(runnerOffline, 'Lily', now)).toMatch(/^Lily's runner is offline since \d\d:\d\d, so her chat takes no messages until it is back\.$/);
    expect(composerRefusal(runnerLimited, 'Lily', now)).toMatch(/at its plan's limit until/);
    expect(composerRefusal(runnerOnline, 'Lily', now)).toBeNull();
    expect(composerRefusal({ ...runnerOffline, offline: 'fall_back' }, 'Lily', now)).toBeNull();
    expect(composerRefusal({ ...runnerOffline, runtime: 'platform' }, 'Lily', now)).toBeNull();
    expect(composerRefusal(undefined, 'Lily', now)).toBeNull();
  });

  it('offers only the two offline settings, a retired one read as the first', () => {
    expect(offlineOf({ offline: 'fall_back' })).toBe('fall_back');
    expect(offlineOf({ offline: 'dont_accept' })).toBe('dont_accept');
  });
});
