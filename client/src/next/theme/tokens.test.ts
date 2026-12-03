import { describe, expect, it } from 'vitest';
import tokens from '../../tokens.json';
import { font, radius, space, status } from './contract.css';
import { DEFAULT_SEEDS, derive, type AccentTokens } from './derive';

// tokens.json is the design system's file (Storybook's swatch, the
// design-system artifact copies it): it says what the app draws, so it is
// held here to the theme the app derives, and cannot drift into a look the
// app no longer has (client#17).

const kebab = (s: string) => s.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);

function expected(): Record<string, string> {
  const t = derive(DEFAULT_SEEDS).tokens;
  const out: Record<string, string> = {};
  const accent = (who: string, a: AccentTokens) => {
    for (const [k, v] of Object.entries(a)) out[k === 'accent' ? who : `${who}-${kebab(k)}`] = v;
  };
  for (const [k, v] of Object.entries(t)) if (typeof v === 'string') out[kebab(k)] = v;
  accent('resident', t.resident);
  accent('witness', t.witness);
  for (const [k, v] of Object.entries(status)) out[kebab(k)] = v;
  return out;
}

describe('tokens.json', () => {
  it('names every colour the theme derives, with the value it derives', () => {
    const file = Object.fromEntries(tokens.color.tokens.map((c) => [c.name, c.value.dark.replace(/\s/g, '')]));
    const want = Object.fromEntries(Object.entries(expected()).map(([k, v]) => [k, v.replace(/\s/g, '')]));
    expect(file).toEqual(want);
  });

  it('carries the fonts, spacing and radii of the contract', () => {
    expect(tokens.type.families).toEqual(font);
    const spacing = Object.fromEntries(tokens.spacing.tokens.map((s) => [s.name, s.value]));
    for (const [k, v] of Object.entries(space)) expect(spacing[`space-${k}`]).toBe(v);
    const radii = Object.fromEntries(tokens.radius.tokens.map((r) => [r.name, r.value]));
    for (const [k, v] of Object.entries(radius)) expect(radii[`radius-${k}`]).toBe(v);
  });
});
