import { RequestFailed } from '../../api/client';
import type { PasteError, PasteRequest, PasteAnswer } from '../../api/types';

const pad = (n: number) => String(n).padStart(2, '0');

export function nowWritten() {
  const now = new Date();
  const offset = -now.getTimezoneOffset();
  const local = new Date(now.getTime() + offset * 60_000).toISOString().slice(0, 16);
  return local + (offset < 0 ? '-' : '+') + pad(Math.floor(Math.abs(offset) / 60)) + ':' + pad(Math.abs(offset) % 60);
}

function shown(stored: string) {
  return stored.slice(0, 16).replace('T', ' ') + ' ' + stored.slice(-6);
}

// client#190: a hint only. Count name headers only if the speaker changes.
export function batchCount(text: string) {
  const names: string[] = [];
  let headers = 0;
  for (const line of text.split('\n')) {
    if (/^(?:On .+ wrote:|Reply\b)/i.test(line)) {
      headers++;
    } else {
      const name = /^([\p{L}][\p{L}\p{M}\p{N} .’'_-]{0,79}):(?=\s|$)/u.exec(line);
      if (name) names.push(name[1].trim().toLowerCase());
    }
  }
  if (new Set(names).size >= 2) headers += names.length;
  const stamps = text.match(/\b(?:\d{4}[-/]\d\d?[-/]\d\d?|\d\d?[-/]\d\d?[-/]\d{2,4})[, T]+\d\d?:[0-5]\d(?!\d)/g);
  return Math.max(headers, stamps?.length ?? 0);
}

export function announcement({ section, placement }: PasteAnswer) {
  if (placement.reason === 'unparseable') return `Added at the end: this conversation was edited by hand at line ${placement.line}, so it couldn't be placed in order.`;
  const where = placement.at === 'between' ? ` (placed before ${placement.later} later message${placement.later === 1 ? '' : 's'})` : '';
  return `Added ${section.from}, ${shown(section.written)}${where}.`;
}

export type Refusal = { message: string; duplicate?: PasteRequest; taken?: string };

export function refusal(e: unknown, request: PasteRequest): Refusal {
  const error = e instanceof RequestFailed && e.error;
  if (!error || error.kind === 'seshat_write_unknown' || error.kind === 'seshat_write_may_land') {
    return { message: "No answer came, so this may already be added. Try again: it won't be added twice." };
  }
  const { earlier, path } = (error.details ?? {}) as NonNullable<PasteError['error']['details']>;
  if (error.kind === 'seshat_paste_duplicate' && earlier) {
    return { message: `Already in this conversation (${earlier.from}, ${shown(earlier.written)}). Add anyway?`, duplicate: request };
  }
  if (error.site === 'seshat_pastes_taken' && path) return { message: `A conversation at ${path} already exists. Add this message to it?`, taken: path };
  if (error.kind === 'seshat_paste_busy') return { message: 'This conversation changed while adding. Nothing was written. Try again.' };
  return { message: error.meaning };
}
