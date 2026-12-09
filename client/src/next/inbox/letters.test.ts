import { describe, expect, it } from 'vitest';
import type { HouseLetter } from '../../api/types';
import { isOpen, letterState, stateLine } from './letters';

// A late answer to a work run's key, from the platform (kumbukumbu#140).
const letter = (n: number, extra: Partial<HouseLetter> = {}): HouseLetter => ({
  sealed: false,
  number: n,
  from: 'Oracle',
  to: '#37 a task · 37.8',
  in_reply_to: null,
  text: `letter ${n}`,
  keepsake: null,
  sent_at: '2026-12-07T10:00:00Z',
  read_by: [],
  read_at: null,
  noticed_as: null,
  origin: 'platform',
  origin_words: 'the platform',
  ...extra,
});

const line = (l: HouseLetter, all: HouseLetter[] = [l]) => stateLine(letterState(l, all));

describe('a noticed late answer in the Mail tab (kumbukumbu#144)', () => {
  // Ex 1: noticed, unread: her list's words, and closed.
  it('reads as noticed and is not open', () => {
    const answer = letter(4211, { noticed_as: 4214 });
    const state = letterState(answer, [answer]);
    expect(state).toEqual({ kind: 'noticed', as: 4214, readBy: [] });
    expect(stateLine(state)).toBe('to an ended run, noticed as #4214');
    expect(isOpen(state)).toBe(false);
  });

  // Ex 2: before the notice the line reads as it does today; the tab
  // never decides on its own that a run has ended.
  it('reads as today before its notice', () => {
    const answer = letter(4211);
    expect(line(answer)).toBe('unread, waiting for #37 a task · 37.8');
    expect(isOpen(letterState(answer, [answer]))).toBe(true);
  });

  // Ex 3: read marks, if any, follow the words.
  it('appends who read it', () => {
    const answer = letter(4211, { noticed_as: 4214, read_by: ['Oneiroi chat', 'Free time'] });
    expect(line(answer)).toBe('to an ended run, noticed as #4214; read by Oneiroi chat, Free time');
    expect(isOpen(letterState(answer, [answer]))).toBe(false);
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
