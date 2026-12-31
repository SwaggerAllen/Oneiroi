import { describe, expect, it } from 'vitest';
import { splitPin } from './citation';
import { pinOf, unpinned } from '../house/queueText';

// One pin rule for a stored citation (apsu#101), held to the
// table the server's Oneiroi.Ref.split_pin/1 is held to
// (test/oneiroi/kernel/ref_pin_test.exs).
interface Pins {
  cases: { text: string; unpinned: string; pin: string | null; why: string }[];
}
const PINS = Object.values(import.meta.glob<Pins>('../../../../test/fixtures/ref/pins.json', { eager: true, import: 'default' }))[0];

/** A seeded generator, so a failing case is the same case again (mulberry32). */
function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
  };
}
type R = () => number;
const string = (r: R, chars: string, lo: number, hi: number) =>
  Array.from({ length: lo + Math.floor(r() * (hi - lo + 1)) }, () => chars[Math.floor(r() * chars.length)]).join('');
const TEXT = 'abcxyzABC0189@:/.#?=&%-_ ';
const commit = (r: R) => string(r, '0123456789abcdef', 7, 40);
const TAIL = /^[0-9a-f]{7,40}(?:#[A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?)?\s*$/;
const SEEDS = Array.from({ length: 500 }, (_, i) => i + 1);

describe('one pin rule (apsu#101)', () => {
  it('reads every case of the shared table as the server does', () => {
    expect(PINS.cases.length).toBeGreaterThan(10);
    for (const { text, unpinned: u, pin, why } of PINS.cases) {
      expect({ why, got: splitPin(text) }).toEqual({ why, got: { unpinned: u, pin } });
      expect({ why, pin: pinOf(text), unpinned: unpinned(text) }).toEqual({ why, pin, unpinned: u });
    }
  });

  it("the screen's case: an address with an @ in its path is pinned at its last @", () => {
    expect(pinOf('https://example.com/notes/@lily/today@fed4321')).toBe('fed4321');
    expect(unpinned('https://example.com/notes/@lily/today@fed4321')).toBe('https://example.com/notes/@lily/today');
  });

  it('a commit written after any text reads back as its pin, the text before it as the citation', () => {
    for (const seed of SEEDS) {
      const r = rng(seed);
      const base = string(r, TEXT, 0, 30);
      const pin = commit(r);
      expect({ seed, got: splitPin(`${base}@${pin}`) }).toEqual({ seed, got: { unpinned: base, pin } });
      const anchor = string(r, 'abcXYZ019', 1, 10);
      expect({ seed, got: splitPin(`${base}@${pin}#${anchor}`) }).toEqual({ seed, got: { unpinned: `${base}#${anchor}`, pin } });
    }
  });

  it('a text whose last @ is not followed by a commit has no pin and is its own citation', () => {
    let checked = 0;
    for (const seed of SEEDS) {
      const r = rng(seed);
      const tail = r() < 0.5 ? string(r, 'abcdefg0123456789', 0, 45) : string(r, 'abcXYZ0189:/.?=&%-_', 0, 45);
      if (TAIL.test(tail)) continue;
      checked++;
      const text = `${string(r, TEXT, 0, 30)}@${tail}`;
      expect({ seed, got: splitPin(text) }).toEqual({ seed, got: { unpinned: text, pin: null } });
    }
    expect(checked).toBeGreaterThan(300);
  });

  it("only the last @ decides: an earlier @, a server's or a path's, never changes the pin", () => {
    for (const seed of SEEDS) {
      const r = rng(seed);
      const cited = `${string(r, TEXT, 0, 20)}@${string(r, TEXT.replace('@', ''), 0, 20)}`;
      const pin = commit(r);
      expect({ seed, got: splitPin(`${cited}@${pin}`) }).toEqual({ seed, got: { unpinned: cited, pin } });
    }
  });
});
