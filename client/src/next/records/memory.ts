// Memory reports' logic, apart from their components (screen:next-records,
// seshat#134 to #141).
import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { MemoryCorrection, MemoryFiling, MemoryNotice, MemoryReports } from '../../api/types';
import { memoryReportsKey } from './keys';

export const annotationsKey = (id: string, subject: string) => memoryReportsKey(id, 'annotations', subject);

/** A record's annotations and the version a correction binds to (seshat#135), read with the record shown. */
export function useAnnotations(residentId: string, subject: string, enabled = true) {
  return useQuery({ queryKey: annotationsKey(residentId, subject), queryFn: () => api.memoryAnnotations(residentId, subject), enabled });
}

/** The closed reason lists (seshat#138), used until the list has been read: the server's own come with it. */
export const REASONS: MemoryReports['reasons'] = {
  correction: ['date', 'name', 'number', 'citation', 'attribution', 'quotation', 'other'],
  not_found: ['found_later', 'never_found', 'other'],
};

export const reasonWord = (r: string) => r.replace(/_/g, ' ');

/** Full instants as on Records' History and document pages. */
export function localInstant(iso: string): string {
  const at = new Date(iso);
  return Number.isNaN(at.getTime()) ? iso : at.toLocaleString();
}

/** The server embeds UTC instants in status lines and at the start of effect moves.
 * Never format a preview, a private body or the report itself. */
export function localReportTimes(text: string): string {
  return text.replace(/(?<=\b(?:[Ss]ince|on|from|to|until) |^)\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z(?=\.(?:\s|$)|$| to | resident | witness )/gm, localInstant);
}

/** A filing's kind in words. */
export const kindWord = (k: MemoryFiling['kind']) => (k === 'correction' ? 'Correction' : k === 'handling' ? 'Noun handling' : 'Not found');

/** Where a correction landed (seshat#135, #136). */
export const howWord = (how: string | null) =>
  how === 'in_place' ? 'in place' : how === 'annotation' ? 'an annotation' : how === 'revision' ? 'a revision' : how === 'proposal' ? 'a proposal to her' : '';

/** A filing's number from a notice's or a bell entry's ref (`filing:3`); null for a write's (`write:2`). */
export function filingOf(ref: string | number | null | undefined): number | null {
  if (typeof ref === 'number') return ref;
  const m = /^filing:(\d+)$/.exec(ref ?? '');
  return m ? Number(m[1]) : null;
}

/** Whose a filing or notice is, to him: "you" or her name (the server names the party `witness` or `resident`). */
export const whose = (party: string, name: string) => (party === 'witness' ? 'you' : name);

/** A notice in a line (seshat#139): what it names, to whom, and its read state, which its two parties alone see. */
export function noticeLine(n: MemoryNotice, name: string): string {
  const what = n.kind === 'write' ? `a write to ${n.path ?? 'a document'}` : `${n.filing === null ? 'a correction' : `correction ${n.filing}`} to ${n.subject ?? 'a record'}`;
  const read = n.read_at ? `opened ${localInstant(n.read_at)}` : 'unread';
  return `To ${whose(n.to, name)} · ${what} · ${read}`;
}

/** Unread first, then newest first: the server's order, kept when a notice is opened in place. */
export const unreadFirst = (ns: MemoryNotice[]) => [...ns].sort((a, b) => Number(!!a.read_at) - Number(!!b.read_at) || b.at.localeCompare(a.at));

export interface CorrectionDraft {
  old: string;
  new: string;
  reason: string;
  other: string;
  account: string;
}

export const emptyDraft: CorrectionDraft = { old: '', new: '', reason: 'date', other: '', account: '' };

/**
 * What a draft sends, or null while it can't be sent: the exact words
 * and the new ones, a reason (and what "other" means), his account, and
 * the version he was shown (seshat#135). The server names whatever else
 * is wrong.
 */
export function correctionOf(subject: string, version: string | null, d: CorrectionDraft, confirm?: string): MemoryCorrection | null {
  if (!version || !d.old || !d.new.trim() || !d.reason || !d.account.trim()) return null;
  if (d.reason === 'other' && !d.other.trim()) return null;
  const body: MemoryCorrection = { subject, version, old: d.old, new: d.new, reason: d.reason, account: d.account.trim() };
  if (d.reason === 'other') body.other = d.other.trim();
  if (confirm) body.confirm = confirm;
  return body;
}

/** His own words, corrected in place or by annotation; anything else of hers is a proposal (seshat#136). */
export const isHis = (subject: string) => subject.startsWith('human/');
