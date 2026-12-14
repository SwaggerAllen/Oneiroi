import { useEffect, useState } from 'react';
import { RequestFailed } from '../../api/client';
import type { ApiError, TrussAnswer, TrussAnswered } from '../../api/generated';
import { saidOf } from '../settings/logic';
import * as css from './overlays.css';

// Her coder's permission prompt in the bell (truss, screen:next-bell-settings
// "Her coder"): the runtime asked before a tool ran, on the witness's
// machine, primary or secondary; the prompt waits there until it is
// answered here, at the machine, or it times out and is denied. Each entry
// is answered alone; the first answer wins.

/** The truss's bell kinds (contract §8), until the generated types carry them. */
export type TrussKind = 'coder_permission' | 'truss_offline' | 'truss_wrong_target';

/** What a `coder_permission` entry's `about` holds. Hand-typed until `generated.ts` is regenerated. */
export interface CoderPermissionAbout {
  request_id: string;
  step: string | null;
  role: 'primary' | 'secondary';
  runtime: string;
  tool: string;
  summary: string;
  delegation_id: string | null;
  expires_at: string;
}

/** A bell entry as the truss source sends it. */
export interface TrussEntry<A = Record<string, unknown>> {
  kind: string;
  ref: number | string;
  since: string;
  screen: string;
  long?: boolean;
  about: A;
}

/** The answer route's body and outcome, from the server's named schemas (truss#6). */
export type PermissionDecision = TrussAnswer['decision'];
export type PermissionOutcome = TrussAnswered['outcome'];

/**
 * The truss's routes (`/v1/truss/...`), called the way `api/client` calls
 * (the session cookie; a refusal arrives as `RequestFailed`) until the
 * generated client carries them, when this and `permissionApi` give way to it.
 */
export async function trussCall<T>(method: string, path: string, body?: unknown): Promise<T> {
  const response = await fetch(path, {
    method,
    credentials: 'include',
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (response.status === 204) return undefined as T;
  const text = await response.text();
  let json: unknown = null;
  try {
    json = text ? (JSON.parse(text) as unknown) : null;
  } catch {
    if (response.ok) throw new RequestFailed(response.status, null);
  }
  if (!response.ok) throw new RequestFailed(response.status, (json as { error?: ApiError } | null)?.error ?? null);
  return json as T;
}

/** The answer route, typed by the generated shapes; a mutable object so tests and stories can stand in for it. */
export const permissionApi = {
  answer: (requestId: string, decision: PermissionDecision) =>
    trussCall<TrussAnswered>('POST', `/v1/truss/permissions/${encodeURIComponent(requestId)}/answer`, { decision }).then((r) => r.outcome),
};

const RUNTIMES: Record<string, string> = { 'claude-code': 'Claude Code', codex: 'Codex', openclaw: 'OpenClaw' };
export const runtimeName = (runtime: string) => RUNTIMES[runtime] ?? runtime;

/** What an answer came to, in words. */
function outcomeWords(outcome: PermissionOutcome, decision: PermissionDecision | null): string {
  if (outcome === 'sent') return decision === 'deny' ? 'Sent: denied.' : 'Sent: allowed.';
  if (outcome === 'expired') return 'This prompt timed out and was denied.';
  return 'Answered at the machine; this tap did nothing.';
}

/** Time left until `expires_at`, in words. */
function timeLeft(expiresAt: string, now: number): string {
  const ms = Date.parse(expiresAt) - now;
  if (Number.isNaN(ms)) return '';
  if (ms <= 0) return 'timing out now';
  const s = Math.ceil(ms / 1000);
  if (s < 60) return `${s}s left`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${s % 60}s left`;
  return `${Math.floor(m / 60)}h ${m % 60}m left`;
}

/**
 * One permission prompt: who asks to run what, for which step, the
 * runtime's own description (shown as text), the time left, and Allow and
 * Deny. `onAnswer` sends the answer and resolves to its outcome; `outcome`
 * is one the bell already holds (the entry answered earlier, kept in place).
 */
export function PermissionEntry({
  entry,
  onAnswer,
  outcome: held,
}: {
  entry: TrussEntry<CoderPermissionAbout>;
  onAnswer: (decision: PermissionDecision) => Promise<PermissionOutcome>;
  outcome?: { outcome: PermissionOutcome; decision: PermissionDecision };
}) {
  const a = entry.about;
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState<{ outcome: PermissionOutcome; decision: PermissionDecision } | null>(held ?? null);
  const [refused, setRefused] = useState<string | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const answered = held ?? done;
  // The countdown is a clock on this page, not a read of the server.
  useEffect(() => {
    if (answered) return;
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, [answered]);

  const answer = (decision: PermissionDecision) => {
    setBusy(true);
    setRefused(null);
    onAnswer(decision)
      .then((outcome) => setDone({ outcome, decision }))
      .catch((e: unknown) => setRefused(saidOf(e)))
      .finally(() => setBusy(false));
  };
  const secondary = a.role === 'secondary';
  const left = timeLeft(a.expires_at, now);

  return (
    <div className={css.item} role="group" aria-label={`Permission: ${runtimeName(a.runtime)} wants to run ${a.tool}`}>
      <span className={css.itemKind}>
        Her coder asks{secondary ? ' · SECONDARY' : ''}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>
        {runtimeName(a.runtime)} wants to run {a.tool}
        {a.step ? ` · ${a.step}` : ''}
        {secondary ? ' · secondary' : ''}
      </span>
      {a.summary && <span className={css.summary}>{a.summary}</span>}
      {!answered && left && <span className={css.since}>{left}</span>}
      <span className={css.answerRow}>
        <button type="button" className={css.primary} disabled={busy || answered !== null} onClick={() => answer('allow')}>
          Allow
        </button>
        <button type="button" className={css.secondary} disabled={busy || answered !== null} onClick={() => answer('deny')}>
          Deny
        </button>
      </span>
      {answered && (
        <span className={css.note} role="status">
          {outcomeWords(answered.outcome, answered.decision)}
        </span>
      )}
      {refused && (
        <span className={css.note} role="alert">
          {refused}
        </span>
      )}
    </div>
  );
}
