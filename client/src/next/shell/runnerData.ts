import type { ResidentRuntime } from '../../api/types';

// Her runtime as the server answers it (brain#154, #158), for stories and tests.

export function runtime(over: Partial<Omit<ResidentRuntime, 'runner'>> & { runner?: Partial<ResidentRuntime['runner']> } = {}): ResidentRuntime {
  const { runner, ...rest } = over;
  return {
    runtime: 'runner',
    backend: 'claude-code',
    offline: 'dont_accept',
    eligible: { runner: true, reason: null },
    ...rest,
    runner: { online: true, last_seen_at: '2026-12-03T22:10:00Z', held: 0, limited_until: null, backend_version: '2.1.327 (Claude Code)', ...runner },
  };
}

export const onPlatform = runtime({ runtime: 'platform', runner: { online: false, last_seen_at: null, backend_version: null } });
export const runnerOnline = runtime();
export const runnerOffline = runtime({ runner: { online: false, last_seen_at: '2026-12-03T21:40:00Z', held: 2 } });
// Her turns set to the runner, and no runner heard from yet: the empty state.
export const runnerNeverHeard = runtime({ runner: { online: false, last_seen_at: null, backend_version: null } });
export const runnerLimited = runtime({ runner: { limited_until: '2099-01-01T15:00:00Z' } });
export const notAnthropic = runtime({
  runtime: 'platform',
  eligible: { runner: false, reason: "Her model, google/gemini-4-argon, isn't Anthropic's, so a Claude Code runner can't run it." },
  runner: { online: false, last_seen_at: null, backend_version: null },
});
