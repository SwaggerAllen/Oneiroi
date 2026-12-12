import { describe, expect, it } from 'vitest';
import type { MemoryNotice } from '../../api/types';
import { correctionOf, emptyDraft, filingOf, isHis, noticeLine, unreadFirst } from './memory';

const notice = (n: Partial<MemoryNotice> & { id: string }): MemoryNotice => ({
  kind: 'correction',
  to: 'witness',
  filing: 3,
  subject: 'notes/the-lake.md',
  record_kind: 'notes',
  reason: 'date',
  path: null,
  hash: null,
  at: '2026-12-11T10:00:00Z',
  read_at: null,
  ...n,
});

describe('memory reports', () => {
  it("reads a filing's number from a notice's ref, and none from a write's", () => {
    expect(filingOf('filing:3')).toBe(3);
    expect(filingOf(3)).toBe(3);
    expect(filingOf('write:2')).toBeNull();
    expect(filingOf(null)).toBeNull();
  });

  // seshat#135: a correction binds to the version shown; nothing is sent without one.
  it('sends a correction only with the version shown, the words, a reason and an account', () => {
    const d = { ...emptyDraft, old: 'a Monday', new: 'a Tuesday', account: ' It was Tuesday. ' };
    expect(correctionOf('notes/the-lake.md', null, d)).toBeNull();
    expect(correctionOf('notes/the-lake.md', 'v1', { ...d, account: '  ' })).toBeNull();
    expect(correctionOf('notes/the-lake.md', 'v1', d)).toEqual({ subject: 'notes/the-lake.md', version: 'v1', old: 'a Monday', new: 'a Tuesday', reason: 'date', account: 'It was Tuesday.' });
    // "other" names what it means; the confirm is the preview's.
    expect(correctionOf('notes/the-lake.md', 'v1', { ...d, reason: 'other' })).toBeNull();
    expect(correctionOf('notes/the-lake.md', 'v1', { ...d, reason: 'other', other: 'a colour' }, 'c0ffee')).toMatchObject({ reason: 'other', other: 'a colour', confirm: 'c0ffee' });
  });

  it('keeps the exact words as typed: the old words are matched exactly once by the server', () => {
    const d = { ...emptyDraft, old: '  a Monday ', new: 'a Tuesday', account: 'x' };
    expect(correctionOf('s', 'v', d)?.old).toBe('  a Monday ');
  });

  it('lands on his own human/ document, and is a proposal on hers (seshat#136)', () => {
    expect(isHis('human/andrew/trip.md')).toBe(true);
    expect(isHis('notes/the-lake.md')).toBe(false);
    expect(isHis('bookmark/12')).toBe(false);
  });

  // seshat#139: each notice shows its read state to its two parties.
  it('names a notice, to whom, and whether it was opened; unread first, then newest', () => {
    expect(noticeLine(notice({ id: 'filing:3' }), 'Mira')).toBe('To you · correction 3 to notes/the-lake.md · unread');
    expect(noticeLine(notice({ id: 'write:2', kind: 'write', to: 'resident', filing: null, path: 'essays/a.md', read_at: '2026-12-11T11:00:00Z' }), 'Mira')).toMatch(/^To Mira · a write to essays\/a\.md · opened /);
    const ns = [notice({ id: 'a', read_at: '2026-12-11T11:00:00Z', at: '2026-12-11T12:00:00Z' }), notice({ id: 'b', at: '2026-12-09T00:00:00Z' }), notice({ id: 'c', at: '2026-12-10T00:00:00Z' })];
    expect(unreadFirst(ns).map((n) => n.id)).toEqual(['c', 'b', 'a']);
  });
});
