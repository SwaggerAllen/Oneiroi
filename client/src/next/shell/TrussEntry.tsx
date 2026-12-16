import { useEffect, useState } from 'react';
import { RequestFailed } from '../../api/client';
import type { ApiError } from '../../api/generated';
import { saidOf } from '../settings/logic';
import * as css from './overlays.css';

/** The truss's bell kinds (contract §8), until the generated types carry them. */
export type TrussKind = 'truss_offline' | 'truss_wrong_target' | 'truss_start_needed';

/** What a `truss_start_needed` entry's `about` holds (truss#10). Hand-typed until the bell's generated shape carries it. */
export interface StartNeededAbout {
  resident_id?: string;
  machine: string | null;
  slug: string;
  runtime: string;
  command: string;
  reason: 'parked' | 'no_daemon';
  held_letters: number;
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

/**
 * The truss's routes (`/v1/truss/...`), called the way `api/client` calls
 * (the session cookie; a refusal arrives as `RequestFailed`) until the
 * generated client carries them, when this gives way to it.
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

const RUNTIMES: Record<string, string> = { 'claude-code': 'Claude Code', codex: 'Codex', openclaw: 'OpenClaw' };
export const runtimeName = (runtime: string) => RUNTIMES[runtime] ?? runtime;

/** What Try again came to (truss#10), in words; a result this client doesn't know is shown as the server gave it. */
export function retriedWords(result: string): string {
  const words: Record<string, string> = {
    sent: 'Sent: the daemon was asked to start it.',
    parked: 'Still parked: the start failed again.',
    no_daemon: 'No daemon is registered for her primary.',
    offline: "Her primary's daemon is offline.",
    standing: 'A start is already on its way.',
    nothing_pending: 'Nothing waits on a start any more.',
    no_primary: 'She has no primary.',
  };
  return words[result] ?? result.replace(/_/g, ' ');
}

/** How long Try again's answer shows before it goes. */
export const RETRIED_SHOWN_MS = 8000;

/**
 * Her coder's start needed (truss#10): a start for a step handed off with
 * no conversation open failed and is parked, or her primary has no daemon
 * registered at all. It names the machine and the command that starts the
 * coder, and Try again asks for one more start. Never the wrong target's
 * entry; it goes from the bell by itself once a conversation of her
 * primary opens (the list is pushed, never read again here).
 */
export function StartNeededEntry({ entry, onRetry }: { entry: TrussEntry<StartNeededAbout>; onRetry: () => Promise<string> }) {
  const a = entry.about;
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<string | null>(null);
  const [refused, setRefused] = useState<string | null>(null);
  // The answer shows briefly; the entry itself stays until the server's list drops it.
  useEffect(() => {
    if (result === null) return;
    const t = setTimeout(() => setResult(null), RETRIED_SHOWN_MS);
    return () => clearTimeout(t);
  }, [result]);
  const retry = () => {
    setBusy(true);
    setRefused(null);
    onRetry()
      .then(setResult)
      .catch((e: unknown) => setRefused(saidOf(e)))
      .finally(() => setBusy(false));
  };
  const held = Number(a.held_letters ?? 0);
  const name = runtimeName(a.runtime);
  return (
    <div className={css.item} role="group" aria-label={`Start her coder: ${name}`}>
      <span className={css.itemKind}>
        Her coder needs starting{a.machine ? ` · ${a.machine}` : ''}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>
        {a.reason === 'no_daemon'
          ? `No truss daemon is registered for her primary, so nothing on any machine can start ${name} for her.`
          : `A start of ${name}${a.machine ? ` on ${a.machine}` : ''} for a step waiting on her failed, and it waits for you.`}
        {held > 0 ? ` ${held} ${held === 1 ? 'letter' : 'letters'} held.` : ''}
      </span>
      <span>
        Start your {name} coder: <code>{a.command}</code>
      </span>
      <span className={css.answerRow}>
        <button type="button" className={css.primary} disabled={busy} onClick={retry}>
          Try again
        </button>
      </span>
      {result !== null && (
        <span className={css.note} role="status">
          {retriedWords(result)}
        </span>
      )}
      {refused && (
        <span className={css.note} role="alert">
          {refused}
        </span>
      )}
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
    </div>
  );
}
