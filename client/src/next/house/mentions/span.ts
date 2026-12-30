import { WORD } from './grammar';

/** How old the members' copy may be before the box's focus reads it again (client#67). */
export const STALE_MS = 60_000;

const BEFORE = new RegExp(WORD, 'u');
/** What may follow the `@` while the list is open: what a handle or an `@T` form is made of. */
const CONTINUES = /^[\p{L}\p{N}\p{Mn}\p{Pc}.'-]+$/u;

/**
 * The span a mention is being typed in, if the caret is in one (client#65):
 * an @ at the start or after anything but a word character, @ or -,
 * outside a code span, and at least one character after it.
 */
export function spanAt(value: string, caret: number): { at: number; typed: string } | null {
  const at = value.lastIndexOf('@', caret - 1);
  if (at < 0) return null;
  const typed = value.slice(at + 1, caret);
  if (typed === '' || !CONTINUES.test(typed)) return null;
  const before = value.slice(0, at);
  const prev = before.slice(-1);
  if (prev && (BEFORE.test(prev) || prev === '@' || prev === '-')) return null;
  // Inside a code span: an odd count of backticks before it.
  if ((before.split(String.fromCharCode(96)).length - 1) % 2 === 1) return null;
  return { at, typed };
}

