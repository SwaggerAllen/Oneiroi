import { describe, expect, it } from 'vitest';
import type { HouseLetter } from '../../api/types';
import { isOpen, letterState, stateLine } from './letters';

// A late answer to a work run's key, from the platform (kumbukumbu#140).
const letter = (n: number, extra: Partial<HouseLetter> = {}): HouseLetter => ({
  sealed: false,
  number: n,
  from: 'the oracle',
  to: '#37 a task · 37.8',
  in_reply_to: null,
  text: `letter ${n}`,
  keepsake: null,
  sent_at: '2026-12-07T10:00:00Z',
  read_by: [],
  read_at: null,
  noticed_as: null,
  meant_for: null,
  origin: 'platform',
  origin_words: 'the platform (the oracle)',
  ...extra,
});

const line = (l: HouseLetter, all: HouseLetter[] = [l], name = 'Lily') => stateLine(letterState(l, all, name));

describe('a noticed late answer in the Mail tab (kumbukumbu#144)', () => {
  // Ex 1: noticed, unread: her list's words, and closed.
  it('reads as noticed and is not open', () => {
    const answer = letter(4211, { noticed_as: 4214 });
    const state = letterState(answer, [answer], 'Lily');
    expect(state).toEqual({ kind: 'noticed', as: 4214, readBy: [] });
    expect(stateLine(state)).toBe('to an ended run, noticed as #4214');
    expect(isOpen(state)).toBe(false);
  });

  // Ex 2: before the notice the line reads as it does today; the tab
  // never decides on its own that a run has ended.
  it('reads as today before its notice', () => {
    const answer = letter(4211);
    expect(line(answer)).toBe('unread, waiting for #37 a task · 37.8');
    expect(isOpen(letterState(answer, [answer], 'Lily'))).toBe(true);
  });

  // Ex 3: read marks, if any, follow the words.
  it('appends who read it', () => {
    const answer = letter(4211, { noticed_as: 4214, read_by: ['Oneiroi chat', 'Free time'] });
    expect(line(answer)).toBe('to an ended run, noticed as #4214; read by Oneiroi chat, Free time');
    expect(isOpen(letterState(answer, [answer], 'Lily'))).toBe(false);
  });

  // Ex 4: answered comes first.
  it('reads as answered once a letter replies to it', () => {
    const answer = letter(4211, { noticed_as: 4214 });
    const reply = letter(4220, { in_reply_to: 4211, origin: 'own' });
    expect(line(answer, [answer, reply])).toBe('answered in #4220');
  });

  // Ex 7: sealed comes before noticed (and the server sends null there anyway).
  it('reads as sealed when sealed', () => {
    const answer = letter(4211, { noticed_as: 4214, sealed: true, text: null });
    expect(line(answer)).toBe('sealed between them');
  });
});

describe('a letter to the house names whose mail it is (kumbukumbu#44, task #43)', () => {
  const house = (extra: Partial<HouseLetter> = {}) => letter(5001, { from: 'Oneiroi chat', to: 'house', origin: 'own', origin_words: 'your own conversation “Oneiroi chat”', ...extra });

  // Ex 1: Lily's Mail reads as it always has, and the letter is open.
  it("names Lily on Lily's mail, and is open", () => {
    expect(line(house(), undefined, 'Lily')).toBe('unread, waiting for any of Lily’s conversations');
    expect(isOpen(letterState(house(), [house()], 'Lily'))).toBe(true);
  });

  // Ex 2: Scarlett's Mail names Scarlett, never Lily, and the letter is still open.
  it("names Scarlett on Scarlett's mail, and is open", () => {
    const l = line(house(), undefined, 'Scarlett');
    expect(l).toBe('unread, waiting for any of Scarlett’s conversations');
    expect(l).not.toMatch(/Lily/);
    expect(isOpen(letterState(house(), [house()], 'Scarlett'))).toBe(true);
  });

  // Ex 4: a house letter someone has read is unchanged, for either resident.
  it('reads as in hand once read, for both residents', () => {
    const read = house({ read_by: ['Claude Code · Oneiroi'] });
    for (const name of ['Lily', 'Scarlett']) expect(line(read, undefined, name)).toBe('read by Claude Code · Oneiroi, not answered yet');
  });

  // Ex 5: a brief to Free time, unread, is unchanged.
  it('reads a brief to Free time as today', () => {
    const brief = house({ to: 'Free time' });
    for (const name of ['Lily', 'Scarlett']) expect(line(brief, undefined, name)).toBe('waiting for the next free time');
  });

  // Ex 6: a letter to a named conversation, unread, is unchanged.
  it('reads a letter to a named conversation as today', () => {
    const named = house({ to: 'Claude Code · Oneiroi' });
    for (const name of ['Lily', 'Scarlett']) expect(line(named, undefined, name)).toBe('unread, waiting for Claude Code · Oneiroi');
  });

  // O4: answered, closed, sealed and noticed are unchanged on a house letter.
  it('leaves every other state of a house letter as it was', () => {
    const reply = letter(5002, { in_reply_to: 5001, origin: 'own' });
    expect(line(house(), [house(), reply], 'Scarlett')).toBe('answered in #5002');
    expect(line(house({ in_reply_to: 4000, read_by: ['Free time'] }), undefined, 'Scarlett')).toBe('read by Free time');
    expect(line(house({ sealed: true, text: null }), undefined, 'Scarlett')).toBe('sealed between them');
    expect(line(house({ noticed_as: 5010 }), undefined, 'Scarlett')).toBe('to an ended run, noticed as #5010');
  });
});
