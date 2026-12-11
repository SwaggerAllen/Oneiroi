// The operator shell's logic, apart from its components (screens/next-operator.md).
import type { CandidateRequest, Invite, InviteDefaults, InviteRequest, PlatformRole } from '../../api/client';
import type { LetterRepair, MemoryReportDescription, SnapshotFound, SnapshotRebuild, SnapshotVerify, TriageCandidate, TriagedReport } from '../../api/types';

export const dollars = (nanos: number) => `$${(nanos / 1_000_000_000).toFixed(2).replace(/\.00$/, '')}`;

/** Where a code stands: revoked, expired, spent, or how many of its uses are taken. */
export function standing(i: Invite, now: Date = new Date()): string {
  if (i.revoked_at) return 'revoked';
  if (i.expires_at && new Date(i.expires_at) <= now) return 'expired';
  if (i.redeemed >= i.uses) return 'spent';
  return `${i.redeemed} of ${i.uses} used`;
}

/** A code's terms in a line: plan, price (and the discount off the list), days. */
export function termsLine(i: Invite): string {
  const off = i.discount_pct > 0 ? ` (${dollars(i.list_price_nanos)} less ${i.discount_pct}%)` : '';
  return `${i.plan}, ${dollars(i.price_nanos)}${off} for ${i.term_days} days`;
}

export interface InviteDraft {
  note: string;
  plan: string;
  price: string;
  discount: string;
  days: string;
  uses: string;
  expires: string;
}

/** The issue form, filled from the server's defaults (the alpha's free code). */
export function draftOf(d: InviteDefaults): InviteDraft {
  return {
    note: '',
    plan: d.plan,
    price: String(d.price_nanos / 1_000_000_000),
    discount: String(d.discount_pct),
    days: String(d.term_days),
    uses: String(d.uses),
    expires: d.expires_at ? d.expires_at.slice(0, 10) : '',
  };
}

/** The request a draft makes, or null while it can't be sent (no note, or a number that isn't one). */
export function skuOf(d: InviteDraft): InviteRequest | null {
  const note = d.note.trim();
  const plan = d.plan.trim();
  const price = Number(d.price);
  const discount = Number(d.discount);
  const days = Number(d.days);
  const uses = Number(d.uses);
  if (!note || !plan) return null;
  if (![price, discount, days, uses].every((n) => Number.isFinite(n) && n >= 0)) return null;
  if (d.price.trim() === '' || d.discount.trim() === '' || d.days.trim() === '' || d.uses.trim() === '') return null;
  const sku: InviteRequest = {
    note,
    plan,
    price_cents: Math.round(price * 100),
    discount_pct: discount,
    term_days: days,
    uses,
  };
  if (d.expires) sku.expires_at = new Date(d.expires).toISOString();
  return sku;
}

export const REPORT_STATUSES = ['new', 'in_work', 'resolved', 'closed'] as const;
export const statusWord = (s: string) => s.replace('_', ' ');

/** A report's kind in a word: a problem, a feature, or a memory report (gaia#67). */
export const reportKindWord = (k: TriagedReport['kind']) => (k === 'bug' ? 'problem' : k === 'feature_request' ? 'feature' : 'memory report');

/**
 * A memory report's entry in a line (gaia#67, #68): correction or
 * not-found, its reason, the record's kind and the day; a restricted
 * subject's is that bare entry, "a restricted record" with no account.
 */
export function memoryLine(m: MemoryReportDescription): string {
  const kind = m.kind === 'correction' ? 'correction' : 'not found';
  const reason = m.other ? `${m.reason.replace(/_/g, ' ')} (${m.other})` : m.reason.replace(/_/g, ' ');
  return `${kind} · ${reason} · ${m.record_kind} · ${m.day}${m.restricted ? ' · restricted' : ''}`;
}

/** What a report's row shows of its words: the memory report's line, else the reporter's words. */
export const reportWords = (r: Pick<TriagedReport, 'body' | 'memory'>) => (r.memory ? memoryLine(r.memory) : (r.body ?? ''));

/** A triage candidate's dispositions (gaia#66), and what each names. */
export const DISPOSITIONS = ['duplicate', 'already_delivered', 'needs_investigation', 'accepted_as_task'] as const;
export const dispositionWord = (d: string) => d.replace(/_/g, ' ');
export const NAMES: Record<TriageCandidate['disposition'], string | null> = {
  duplicate: 'The report it repeats (number)',
  already_delivered: 'The pull request or decision (#187, gaia#20)',
  needs_investigation: null,
  accepted_as_task: 'The house queue task opened for it (number)',
};

/** A candidate in a line: its disposition, what it names, the note, who and when. */
export function candidateLine(c: TriageCandidate): string {
  const named =
    c.disposition === 'duplicate'
      ? ` of #${c.duplicate_of}`
      : c.disposition === 'already_delivered'
        ? ` by ${c.delivered_by}`
        : c.disposition === 'accepted_as_task'
          ? ` as task #${c.task}`
          : '';
  return `${dispositionWord(c.disposition)}${named}: ${c.note} (${c.by}, ${new Date(c.at).toLocaleString()})`;
}

/**
 * The conversion's request from the form, or null while it lacks what the
 * disposition names or a note. A number is a whole number, `#12` read as 12;
 * the server holds every other check and says which.
 */
export function candidateRequest(disposition: TriageCandidate['disposition'], named: string, note: string): CandidateRequest | null {
  if (!note.trim()) return null;
  const text = named.trim();
  const number = /^#?[1-9][0-9]*$/.test(text) ? Number(text.replace('#', '')) : null;
  switch (disposition) {
    case 'needs_investigation':
      return { disposition, note: note.trim() };
    case 'already_delivered':
      return text ? { disposition, delivered_by: text, note: note.trim() } : null;
    case 'duplicate':
      return number ? { disposition, duplicate_of: number, note: note.trim() } : null;
    case 'accepted_as_task':
      return number ? { disposition, task: number, note: note.trim() } : null;
  }
}

export const ROLE_NAMES: Record<PlatformRole, string> = {
  super_admin: 'Super admin',
  admin: 'Admin',
};

// ---- A resident's snapshot (client#25) ----

/** The saved snapshot as a verify or a rebuild found it, in a line. */
export function snapshotLine(f: Pick<SnapshotFound, 'present' | 'version' | 'decodes'> & { error?: string | null }): string {
  if (!f.present) return 'No snapshot saved';
  const at = f.version == null ? 'Snapshot' : `Snapshot at version ${f.version}`;
  if (f.decodes) return `${at}, decodes`;
  return `${at}, does not decode${f.error ? `: ${f.error}` : ''}`;
}

/** Whether the snapshot matches the state folded from the stream, in a line. */
export function matchLine(v: Pick<SnapshotVerify, 'matches' | 'differences' | 'snapshot'>): string {
  if (v.matches === true) return 'Matches the state rebuilt from the stream';
  if (v.matches === false) return `Differs from the state rebuilt from the stream in ${v.differences.length} ${v.differences.length === 1 ? 'field' : 'fields'}`;
  return v.snapshot.present ? 'Not compared: the snapshot does not decode' : 'Not compared: there is no snapshot';
}

/** How much was folded and how long it took. */
export const foldLine = (events: number, ms: number, head?: number) => `${events} ${events === 1 ? 'event' : 'events'} folded${head == null ? '' : ` to head ${head}`} in ${ms} ms`;

/** A rebuild's versions: what was there, and what it recorded. */
export function rebuildLine(r: Pick<SnapshotRebuild, 'previous' | 'recorded_version'>): string {
  const before = r.previous.present ? `version ${r.previous.version ?? '?'}${r.previous.decodes ? '' : ' (did not decode)'}` : 'no snapshot';
  const after = r.recorded_version == null ? 'none recorded (not snapshotted, or an empty stream)' : `version ${r.recorded_version}`;
  return `${before} → ${after}`;
}

// ---- A resident's house letters (apsu#54, kumbukumbu#130) ----

/** Letter numbers as runs: `#4–#6, #9`. */
export function numberRuns(numbers: number[]): string {
  const sorted = [...numbers].sort((a, b) => a - b);
  if (sorted.length === 0) return 'none';
  const runs: string[] = [];
  let start = sorted[0];
  let end = start;
  for (const n of sorted.slice(1)) {
    if (n === end + 1) {
      end = n;
    } else {
      runs.push(start === end ? `#${start}` : `#${start}–#${end}`);
      start = n;
      end = n;
    }
  }
  runs.push(start === end ? `#${start}` : `#${start}–#${end}`);
  return runs.join(', ');
}

/** A letters verify's or rebuild's finding, a line each: her rows before and after, what differs, the fold. */
export function letterLines(r: LetterRepair): string[] {
  const did = r.mode === 'verify' ? 'Verified, nothing written' : 'Rebuilt';
  const lines = [`${did}: ${r.rows_before} ${r.rows_before === 1 ? 'row' : 'rows'} before, ${r.rows_after} from her memory stream`];
  if (r.matches) lines.push('Her rows are her memory stream’s letters');
  if (r.stale.length > 0) lines.push(`Rows with no event: ${numberRuns(r.stale)}`);
  if (r.missing.length > 0) lines.push(`Events with no row: ${numberRuns(r.missing)}`);
  if (r.differing.length > 0) lines.push(`Rows the fold writes otherwise: ${numberRuns(r.differing)}`);
  const left = r.left_to_projector > 0 ? `; ${r.left_to_projector} not yet projected, left to the projector` : '';
  lines.push(`${r.letters} ${r.letters === 1 ? 'letter' : 'letters'} and ${r.reads} ${r.reads === 1 ? 'read' : 'reads'} folded in ${r.ms} ms${left}`);
  return lines;
}
