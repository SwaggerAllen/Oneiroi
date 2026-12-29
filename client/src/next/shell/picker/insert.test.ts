import { describe, expect, it } from 'vitest';
import { insertAt, isPickerKey, mapSelection } from './insert';

// Where the picker inserts (client#47).
describe('the selection recorded on opening, mapped onto the text now', () => {
  const snap = { value: 'see the words here', start: 4, end: 9 };

  it('example 15: a change after it leaves it', () => {
    expect(mapSelection(snap, 'see the words here and more')).toEqual({ start: 4, end: 9 });
  });

  it('a change before it shifts it', () => {
    expect(mapSelection(snap, 'so see the words here')).toEqual({ start: 7, end: 12 });
  });

  it('example 16: a change overlapping it is an overlap, the caret at the end of the changed span', () => {
    expect(mapSelection(snap, 'see THE NEW words here')).toEqual({ overlap: true, caret: 'see THE NEW'.length });
  });

  it('an unchanged text keeps it', () => {
    expect(mapSelection(snap, snap.value)).toEqual({ start: 4, end: 9 });
  });
});

describe('Insert places exactly the string', () => {
  it('example 18: a space before it after a word, none after an opening bracket or at the start', () => {
    expect(insertAt('see', 3, 3, 'house/x@s.example:doc/a.md@abc1234')).toEqual({ value: 'see house/x@s.example:doc/a.md@abc1234', caret: 38 });
    expect(insertAt('(', 1, 1, 'C')).toEqual({ value: '(C', caret: 2 });
    expect(insertAt('', 0, 0, 'C')).toEqual({ value: 'C', caret: 1 });
    expect(insertAt('a b', 2, 2, 'C')).toEqual({ value: 'a Cb', caret: 3 });
  });

  it('replaces the selection', () => {
    expect(insertAt('see the words', 4, 7, 'C')).toEqual({ value: 'see C words', caret: 5 });
  });
});

describe('the shortcut', () => {
  it('is Ctrl/Cmd-Shift-K, and plain Ctrl/Cmd-K is not it', () => {
    expect(isPickerKey({ key: 'K', ctrlKey: true, metaKey: false, shiftKey: true })).toBe(true);
    expect(isPickerKey({ key: 'k', ctrlKey: false, metaKey: true, shiftKey: true })).toBe(true);
    expect(isPickerKey({ key: 'k', ctrlKey: true, metaKey: false, shiftKey: false })).toBe(false);
  });
});
