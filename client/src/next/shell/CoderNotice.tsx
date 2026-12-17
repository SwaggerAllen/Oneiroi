import * as css from './overlays.css';

/**
 * Her coder's queue notices (sunna#217 to #219, #224, #227).
 */
export const CODER_KINDS = ['coder_limit', 'secondary_limited', 'secondary_reset', 'limit_reset_due', 'binding_ended', 'delegation_orphaned', 'work_check_disagreed', 'coder_superseded'] as const;

export type CoderKind = (typeof CODER_KINDS)[number];

/** One of her coder's bell entries; `about` holds its kind's keys (contract §8). */
export interface CoderEntry {
  kind: CoderKind;
  ref: string | number;
  since: string;
  screen: string;
  about: Record<string, unknown>;
  long?: boolean;
}

/** Each kind's label, the bell's small capitals line. */
export const CODER_WORDS: Record<CoderKind, string> = {
  coder_limit: 'Her coder · usage limit',
  secondary_limited: 'Her coder · secondary limited',
  secondary_reset: 'Her coder · secondary usable again',
  limit_reset_due: 'Her coder · reset time passed',
  binding_ended: 'Her coder · conversation ended',
  delegation_orphaned: 'Her coder · delegation orphaned',
  work_check_disagreed: 'Her line · passed over a step',
  coder_superseded: 'Her coder · conversation superseded',
};

export const isCoderKind = (kind: string): kind is CoderKind => (CODER_KINDS as readonly string[]).includes(kind);

const RUNTIME_NAMES: Record<string, string> = { 'claude-code': 'Claude Code', codex: 'Codex', openclaw: 'OpenClaw' };

/** A runtime's display name (contract §2.1): `claude-code` is Claude Code, `codex` Codex; an unknown one as it is. */
export const runtimeName = (runtime: string | null | undefined): string => (runtime ? (RUNTIME_NAMES[runtime] ?? runtime) : 'her coder');

/** A reset time in words, or that none was given. */
export const resetWords = (reset: string | null | undefined): string => (reset ? `resets ${new Date(reset).toLocaleString()}` : 'no reset given');

const text = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null);

const refusals = (v: unknown): { step: string; reason: string }[] =>
  Array.isArray(v) ? v.flatMap((r) => (r && typeof r === 'object' && typeof (r as { step?: unknown }).step === 'string' ? [{ step: (r as { step: string }).step, reason: text((r as { reason?: unknown }).reason) ?? 'refused' }] : [])) : [];

/** An entry's sentence, from its `about`. */
export function coderSentence(entry: CoderEntry): string {
  const a = entry.about;
  const runtime = runtimeName(text(a.runtime));
  const step = text(a.step) ?? 'a step';
  switch (entry.kind) {
    case 'coder_limit': {
      const blocked = Array.isArray(a.blocked) ? a.blocked.filter((s): s is string => typeof s === 'string') : [];
      const refused = refusals(a.refused);
      const line = `${runtime} usage limit: ${blocked.length > 0 ? `blocked ${blocked.join(', ')}` : 'blocked no step'}; ${resetWords(text(a.reset))}`;
      return refused.length > 0 ? `${line}. Not blocked: ${refused.map((r) => `${r.step} (${r.reason})`).join('; ')}` : line;
    }
    case 'secondary_limited': {
      // The primary is the other runtime; named only when `about` says which.
      const primary = text(a.primary) ? runtimeName(text(a.primary)) : 'her primary coder';
      return `${runtime} limit reached; ${primary} is doing ${text(a.step) ?? 'the work'} itself; ${resetWords(text(a.reset))}`;
    }
    case 'secondary_reset':
      return `${runtime} is usable again`;
    case 'limit_reset_due':
      return `${step}: ${runtime}'s reset time has passed; the step stays blocked until reopened`;
    case 'binding_ended':
      return text(a.title) ? `${step}: its bound conversation ${text(a.title)} ended` : `${step}: its bound conversation ended`;
    case 'delegation_orphaned':
      return `${step}: delegation ${text(a.delegation_id) ?? String(entry.ref)} ended ${text(a.outcome) ?? 'without an outcome'} after its step's binding was cleared`;
    case 'work_check_disagreed':
      return `Her line passed over ${step}, a step the house shows as waiting on her${text(a.rest) ? `; it rested: ${text(a.rest)}` : ''}`;
    case 'coder_superseded': {
      const oldTitles = Array.isArray(a.old_titles) ? a.old_titles.map((title) => `“${title}”`).join(', ') : '';
      const newTitle = text(a.new_title);
      const steps = Array.isArray(a.steps) ? a.steps.join(', ') : '';
      return `${newTitle ? `“${newTitle}”` : 'A new conversation'} took over from ${oldTitles || 'the previous conversation'}. ${steps ? `Moved ${steps}.` : 'No steps moved.'}`;
    }
  }
}

/**
 * One of her coder's bell entries in words: its label, its sentence and
 * since when. A link when the bell gives it one (the bell owns where each
 * screen opens), otherwise a plain item.
 */
export function CoderNoticeItem({ entry, href, onOpen }: { entry: CoderEntry; href?: string; onOpen?: () => void }) {
  const body = (
    <>
      <span className={css.itemKind}>
        {CODER_WORDS[entry.kind]}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>{coderSentence(entry)}</span>
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
    </>
  );
  return href ? (
    <a className={css.item} href={href} onClick={onOpen} aria-label={CODER_WORDS[entry.kind]}>
      {body}
    </a>
  ) : (
    <div className={css.item} role="group" aria-label={CODER_WORDS[entry.kind]}>
      {body}
    </div>
  );
}
