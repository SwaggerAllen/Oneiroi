import { style } from '@vanilla-extract/css';
import { font, radius, status, vars } from '../theme/contract.css';

export const row = style({ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: 6 });

const pill = {
  display: 'inline-flex',
  alignItems: 'center',
  gap: 4,
  minHeight: 26,
  padding: '0 9px',
  borderRadius: radius.pill,
  font: `500 12px ${font.ui}`,
} as const;

export const mine = style({ ...pill, background: vars.color.witness.surface, color: vars.color.witness.text, border: `1px solid ${vars.color.witness.border}` });
export const hers = style({ ...pill, background: vars.color.resident.surface, color: vars.color.resident.text, border: `1px solid ${vars.color.resident.border}` });

export const add = style({
  minHeight: 32,
  padding: '0 8px',
  border: 'none',
  background: 'none',
  color: vars.color.textMuted,
  font: `500 12px ${font.ui}`,
  cursor: 'pointer',
  borderRadius: radius.s,
});

export const popover = style({
  background: vars.color.surfaceRaised,
  border: `1px solid ${vars.color.borderStrong}`,
  borderRadius: radius.m,
  boxShadow: '0 16px 40px -10px rgba(0,0,0,0.8)',
  padding: 4,
  minWidth: 200,
});

export const menu = style({ outline: 'none', display: 'flex', flexDirection: 'column' });

export const item = style({
  display: 'flex',
  alignItems: 'center',
  gap: 10,
  minHeight: 40,
  padding: '0 10px',
  borderRadius: radius.s,
  color: vars.color.text,
  fontSize: 14,
  outline: 'none',
  cursor: 'pointer',
  selectors: { '&[data-focused]': { background: vars.color.surface } },
});

export const emoji = style({ fontSize: 18, width: 22, textAlign: 'center' });

// The react control's dialog (kumbukumbu#167, seshat#161): favourites in
// a dyad, the sender's recents, and the free-text field.
export const dialog = style({ outline: 'none', display: 'flex', flexDirection: 'column', gap: 6, maxWidth: 320 });

export const group = style({ display: 'flex', flexDirection: 'column' });

export const choice = style({
  display: 'flex',
  alignItems: 'center',
  gap: 10,
  minHeight: 40,
  padding: '0 10px',
  border: 'none',
  background: 'none',
  borderRadius: radius.s,
  color: vars.color.text,
  font: `14px ${font.ui}`,
  textAlign: 'left',
  cursor: 'pointer',
  selectors: { '&:hover, &:focus-visible': { background: vars.color.surface } },
});

export const recents = style({ display: 'flex', flexWrap: 'wrap', gap: 2, padding: '0 4px' });

export const glyph = style({
  minWidth: 36,
  minHeight: 36,
  border: 'none',
  background: 'none',
  borderRadius: radius.s,
  fontSize: 18,
  cursor: 'pointer',
  selectors: { '&:hover, &:focus-visible': { background: vars.color.surface } },
});

export const free = style({ display: 'flex', alignItems: 'center', gap: 4, padding: 4 });

export const field = style({
  flex: 1,
  minWidth: 0,
  minHeight: 36,
  padding: '0 10px',
  borderRadius: radius.s,
  border: `1px solid ${vars.color.border}`,
  background: vars.color.surface,
  color: vars.color.text,
  font: `15px ${font.ui}`,
  outline: 'none',
  selectors: { '&:focus': { borderColor: vars.color.witness.border } },
});

export const refused = style({
  margin: 4,
  padding: '6px 10px',
  borderRadius: radius.s,
  background: status.warnSurface,
  border: `1px solid ${status.warnBorder}`,
  color: status.warnText,
  fontSize: 13,
  lineHeight: '18px',
});

/** A house react: its glyph and its senders, in no party's colour. */
export const house = style({ ...pill, background: vars.color.surface, color: vars.color.textMuted, border: `1px solid ${vars.color.border}` });
