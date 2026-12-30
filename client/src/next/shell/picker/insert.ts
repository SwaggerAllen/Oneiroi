// Where the picker inserts (client#47): the input's value and selection
// recorded on opening, mapped onto its value now by the common prefix and
// suffix, and the one string placed there.

/** The input as it stood when the picker opened. */
export interface Snapshot {
  value: string;
  start: number;
  end: number;
}

/** The selection mapped onto the value now, or the overlap that disables Insert, with where Cancel puts the caret. */
export type Mapped = { start: number; end: number } | { overlap: true; caret: number };

/**
 * The recorded selection on the value now: a change after it leaves it,
 * one before it shifts it, one overlapping it is an overlap, its caret
 * the end of the changed span.
 */
export function mapSelection(snap: Snapshot, now: string): Mapped {
  const old = snap.value;
  if (old === now) return { start: snap.start, end: snap.end };
  let p = 0;
  const most = Math.min(old.length, now.length);
  while (p < most && old[p] === now[p]) p += 1;
  let s = 0;
  while (s < most - p && old[old.length - 1 - s] === now[now.length - 1 - s]) s += 1;
  const oldEnd = old.length - s;
  const newEnd = now.length - s;
  // The changed span is [p, oldEnd) of the old text, [p, newEnd) of the new.
  if (p >= snap.end) return { start: snap.start, end: snap.end };
  if (oldEnd <= snap.start) {
    const shift = newEnd - oldEnd;
    return { start: snap.start + shift, end: snap.end + shift };
  }
  return { overlap: true, caret: newEnd };
}

/** Whether a key is the picker's shortcut: Ctrl/Cmd-Shift-K (plain Ctrl/Cmd-K stays the global search). */
export const isPickerKey = (e: Pick<KeyboardEvent, 'key' | 'ctrlKey' | 'metaKey' | 'shiftKey'>) => (e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === 'k';

export const OVERLAP_WORDS = 'Your text changed where the cursor was — cancel and place it again';

/** What precedes needs no space: the start, whitespace, or an opening bracket. */
const OPENS = /[\s([{<]/;

/** The text with `citation` placed over [start, end), a space before it unless the start, whitespace or an opening bracket precedes, and the caret after it. */
export function insertAt(value: string, start: number, end: number, citation: string): { value: string; caret: number } {
  const before = value.slice(0, start);
  const space = start === 0 || OPENS.test(before[before.length - 1]) ? '' : ' ';
  const placed = `${space}${citation}`;
  return { value: `${before}${placed}${value.slice(end)}`, caret: start + placed.length };
}
