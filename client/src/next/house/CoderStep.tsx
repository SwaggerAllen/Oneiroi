import type { QueueActivity } from '../../api/types';
import * as css from '../settings/settings.css';
import { resetWords, runtimeName } from '../shell/CoderNotice';

/** A block's source when her coder's usage limit made it (sunna#219). */
export interface LimitSource {
  kind: 'limit';
  session_key: string | null;
  turn_ref: string | null;
  runtime: string | null;
  reset: string | null;
}

type Delegation = NonNullable<QueueActivity['delegations']>[number];

const str = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);

/** The step's block source, when it is a limit's; anything else the server sends reads as none. */
function limitSource(source: unknown): LimitSource | null {
  if (!source || typeof source !== 'object') return null;
  const s = source as Record<string, unknown>;
  if (s.kind !== 'limit') return null;
  return { kind: 'limit', session_key: str(s.session_key), turn_ref: str(s.turn_ref), runtime: str(s.runtime), reset: str(s.reset) };
}

const STATE_WORDS: Record<NonNullable<QueueActivity['binding']>['state'], string> = {
  live: 'bound to a live conversation',
  ended: 'bound conversation ended',
  pending: 'handed off; no conversation open yet',
};

/** Where the step stands with its bound conversation (sunna#219): the server's words, or its state, then the conversation's title and runtime. */
function bindingLine(a: Pick<QueueActivity, 'binding'>): string | null {
  const b = a.binding;
  if (!b) return null;
  const words = b.words ?? STATE_WORDS[b.state];
  const where = [b.title, b.runtime ? runtimeName(b.runtime) : null].filter(Boolean).join(' · ');
  return where ? `${words} (${where})` : words;
}

/** A block by her coder's limit, its source turn named (sunna#219). */
function limitLine(a: Pick<QueueActivity, 'source'>): string | null {
  const s = limitSource(a.source);
  if (!s) return null;
  return `Blocked by ${runtimeName(s.runtime)}'s usage limit in turn ${s.turn_ref ?? 'unknown'}; ${resetWords(s.reset)}.`;
}

const at = (iso: string | null | undefined) => (iso ? new Date(iso).toLocaleString() : '');

/** A run's outcome in a word: its outcome and reason once ended, running before. */
function outcomeWords(d: Delegation): string {
  if (!d.outcome) return d.ended_at ? 'ended' : 'running';
  return d.reason ? `${d.outcome} (${d.reason})` : d.outcome;
}

/** One delegated run's head line: runtime, reported model, outcome, and when. */
function runLine(d: Delegation): string {
  const when = d.ended_at ? `started ${at(d.started_at)}, ended ${at(d.ended_at)}` : `started ${at(d.started_at)}`;
  return [runtimeName(d.runtime), d.model ?? 'model not reported', outcomeWords(d), when].join(' · ');
}

/**
 * Her secondary's runs for the step (sunna#218), oldest first: each with
 * its runtime, reported model, outcome (or running), its times and
 * worktree, and its brief and final message folded. Several show at once
 * when her primary ran them so.
 */
export function Delegations({ runs }: { runs: Delegation[] }) {
  return (
    <ol className={css.column} aria-label="Delegated runs" style={{ margin: 0, paddingLeft: 18 }}>
      {runs.map((d, i) => (
        <li key={d.delegation_id ?? i} className={css.column}>
          <span className={css.text}>{runLine(d)}</span>
          <span className={css.meta}>
            {d.turn_ref ? `from turn ${d.turn_ref}` : ''}
            {d.turn_ref && d.worktree ? ' · ' : ''}
            {d.worktree ? `worktree ${d.worktree}` : ''}
          </span>
          {d.brief && (
            <details>
              <summary className={css.meta}>Brief</summary>
              <p className={css.pre}>{d.brief}</p>
            </details>
          )}
          {d.final_message && (
            <details>
              <summary className={css.meta}>Final message</summary>
              <p className={css.pre}>{d.final_message}</p>
            </details>
          )}
        </li>
      ))}
    </ol>
  );
}

/** Whether a step has anything of her coder's to show. */
export const hasCoderFacts = (a: Pick<QueueActivity, 'binding' | 'source' | 'delegations'>) => !!a.binding || !!limitSource(a.source) || (a.delegations?.length ?? 0) > 0;

const WAKE_STATUS: Record<string, string> = {
  offline: 'Coder offline. The wake can retry when the daemon reconnects.',
  sent: 'Wake sent. Waiting for the daemon to acknowledge it.',
  acknowledged: 'Daemon acknowledged the wake. Waiting for its result.',
  typed: 'The daemon started the wake turn.',
  started: 'The daemon started a coder conversation.',
  wrong_target: 'The daemon could not reach the bound thread. Waiting for fresh target information.',
  no_session: 'The daemon found no session.',
  busy: 'The coder was busy when the daemon tried the wake.',
  superseded: 'The wake was superseded.',
};

/** A step's coder facts: its binding, a limit's block, and its delegated runs. */
export function CoderStep({ a }: { a: Pick<QueueActivity, 'binding' | 'source' | 'delegations'> }) {
  const binding = bindingLine(a);
  const delivery = a.binding?.delivery;
  const limit = limitLine(a);
  const runs = a.delegations ?? [];
  return (
    <>
      {binding && <p className={css.note}>{binding}</p>}
      {delivery && <p className={css.note}>
        {WAKE_STATUS[delivery.status] ?? `Wake result: ${delivery.status}.`}
        {delivery.at && <> <time dateTime={delivery.at}>{new Date(delivery.at).toLocaleString()}</time></>}
      </p>}
      {limit && <p className={css.refused}>{limit}</p>}
      {runs.length > 0 && <Delegations runs={runs} />}
    </>
  );
}
