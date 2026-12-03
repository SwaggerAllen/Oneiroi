import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { ResidentRuntime } from '../../api/types';
import { residentKey } from '../state/keys';

// Her runner (brain#154, #158; dioscuri#12): where her turns run, and
// whether the runner on the witness's machine is there to run them. One
// read for the header's chip, the chat's composer and her settings.

/** The runtime's read: under her settings, so a settings notice reads it again. */
export const runtimeKey = (id: string | null | undefined) => residentKey(id, 'settings', 'runtime');

/**
 * What the witness may set while the runner is away (brain#158, the
 * witness's ruling of 2026-12-03: two settings, every kind of turn
 * alike). The generated type may still carry a retired value; only
 * these are offered.
 */
export type Offline = 'dont_accept' | 'fall_back';

export const OFFLINE: { value: Offline; label: string; words: (name: string) => string }[] = [
  {
    value: 'dont_accept',
    label: "Don't accept",
    words: (name) => `While the runner is offline, ${name}'s chat takes no messages and her other turns wait until it is back.`,
  },
  {
    value: 'fall_back',
    label: 'Fall back to the platform',
    words: (name) => `While the runner is offline, ${name}'s turns run on the platform's API instead, billed as usual.`,
  },
];

/** The setting as offered: a value outside the two reads as the first. */
export const offlineOf = (rt: Pick<ResidentRuntime, 'offline'>): Offline => (rt.offline === 'fall_back' ? 'fall_back' : 'dont_accept');

/**
 * Her runtime, while the reader is her witness. Runner state is a
 * heartbeat's silence, not an event: no notice says the runner went
 * quiet, so this reads again every minute, and a settings notice (her
 * setting changed) reads it at once. A refusal (anyone not her witness)
 * is no runtime to show.
 */
export function useRuntime(residentId: string | null | undefined) {
  return useQuery({
    queryKey: runtimeKey(residentId),
    queryFn: () => api.runtime(residentId as string),
    enabled: !!residentId,
    retry: false,
    refetchInterval: 60_000,
  });
}

function when(iso: string, now: Date): string {
  const d = new Date(iso);
  const hm = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  if (d.toDateString() === now.toDateString()) return hm;
  return `${d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' })} ${hm}`;
}

export interface RunnerChip {
  /** online, offline or limited: the chip's colour. */
  tone: 'online' | 'offline' | 'limited';
  text: string;
}

/** The header's chip for her runner, or null when her turns run on the platform. */
export function runnerChip(rt: ResidentRuntime | undefined, now: Date = new Date()): RunnerChip | null {
  if (!rt || rt.runtime !== 'runner') return null;
  const held = rt.runner.held > 0 ? ` · holding ${rt.runner.held}` : '';
  const limited = rt.runner.limited_until && new Date(rt.runner.limited_until) > now ? rt.runner.limited_until : null;
  if (rt.runner.online && limited) return { tone: 'limited', text: `Runner limited until ${when(limited, now)}${held}` };
  if (rt.runner.online) return { tone: 'online', text: `Runner online${held}` };
  const since = rt.runner.last_seen_at ? `offline since ${when(rt.runner.last_seen_at, now)}` : 'offline, never seen';
  return { tone: 'offline', text: `Runner ${since}${held}` };
}

/**
 * Why the composer takes nothing now (brain#158): her runner is offline,
 * or rate limited, and her witness chose not to accept messages
 * meanwhile. Null when a message may be sent.
 */
export function composerRefusal(rt: ResidentRuntime | undefined, name: string, now: Date = new Date()): string | null {
  if (!rt || rt.runtime !== 'runner' || offlineOf(rt) !== 'dont_accept') return null;
  if (!rt.runner.online) {
    const since = rt.runner.last_seen_at ? ` since ${when(rt.runner.last_seen_at, now)}` : '';
    return `${name}'s runner is offline${since}, so her chat takes no messages until it is back.`;
  }
  const limited = rt.runner.limited_until && new Date(rt.runner.limited_until) > now ? rt.runner.limited_until : null;
  if (limited) return `${name}'s runner is at its plan's limit until ${when(limited, now)}, so her chat takes no messages until then.`;
  return null;
}
