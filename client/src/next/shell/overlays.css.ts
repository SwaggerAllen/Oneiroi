import { style } from '@vanilla-extract/css';
import { font, radius, status, vars, wide } from '../theme/contract.css';

export const overlay = style({
  position: 'fixed',
  inset: 0,
  zIndex: 45,
  background: 'rgba(0,0,0,0.55)',
  display: 'flex',
  alignItems: 'flex-end',
  justifyContent: 'center',
  '@media': { [wide]: { alignItems: 'center' } },
});

export const modal = style({
  width: '100%',
  maxHeight: '90vh',
  display: 'flex',
  borderRadius: '22px 22px 0 0',
  background: vars.color.surfaceRaised,
  borderTop: `1px solid ${vars.color.borderStrong}`,
  boxShadow: '0 -24px 60px -10px rgba(0,0,0,0.8)',
  '@media': { [wide]: { width: 560, borderRadius: radius.l, border: `1px solid ${vars.color.borderStrong}` } },
});

export const dialog = style({ flex: 1, minHeight: 0, outline: 'none', display: 'flex', flexDirection: 'column', padding: '14px 18px 22px', gap: 10 });
export const top = style({ display: 'flex', justifyContent: 'space-between', alignItems: 'center' });
export const title = style({ margin: 0, font: `600 18px ${font.ui}` });
export const close = style({
  width: 36,
  height: 36,
  borderRadius: 18,
  border: 'none',
  background: vars.color.surface,
  color: vars.color.textMuted,
  fontSize: 20,
  cursor: 'pointer',
});
export const body = style({ flex: 1, minHeight: 0, overflowY: 'auto' });
export const stack = style({ display: 'flex', flexDirection: 'column', gap: 8 });

export const heading = style({ margin: '6px 0 2px', font: `500 11px ${font.mono}`, letterSpacing: '0.04em', color: vars.color.textFaint });
export const note = style({ margin: 0, fontSize: 13, lineHeight: '19px', color: vars.color.textMuted });
export const meta = style({ margin: 0, font: `500 11px ${font.mono}`, color: vars.color.textMuted });

const itemBase = {
  display: 'flex',
  flexDirection: 'column',
  gap: 4,
  padding: 14,
  borderRadius: 14,
  background: vars.color.surface,
  color: vars.color.text,
  textDecoration: 'none',
  textAlign: 'left',
  font: `15px ${font.ui}`,
  cursor: 'pointer',
} as const;
export const item = style({ ...itemBase, border: `1px solid ${vars.color.border}` });
export const itemDashed = style({ ...itemBase, border: `1px dashed ${vars.color.witness.border}` });
// A failure (brain#88): the signal red, unthemed, so it reads as wrong on every theme.
export const itemFailed = style({
  ...itemBase,
  cursor: 'default',
  border: `1px solid ${status.error}`,
  background: `color-mix(in srgb, ${status.error} 10%, ${vars.color.surface})`,
});
export const itemKindFailed = style({ font: `600 11px ${font.mono}`, letterSpacing: '0.04em', textTransform: 'uppercase', color: status.error });
// An item answered here stays, folded and recoloured, until the bell
// closes: the list's refresh can lag the answer, and a card that simply
// vanished (or simply stayed) said nothing about what was done.
const answeredBase = {
  display: 'flex',
  flexDirection: 'column',
  gap: 2,
  padding: '10px 14px',
  borderRadius: 14,
  font: `14px ${font.ui}`,
  color: vars.color.textMuted,
} as const;
export const answeredYes = style({ ...answeredBase, background: `color-mix(in srgb, ${status.ok} 8%, transparent)`, border: `1px solid color-mix(in srgb, ${status.ok} 45%, transparent)` });
export const answeredNo = style({ ...answeredBase, background: vars.color.ground, border: `1px solid ${vars.color.border}` });
export const answeredYesWord = style({ font: `600 11px ${font.mono}`, letterSpacing: '0.04em', color: status.ok });
export const answeredNoWord = style({ font: `600 11px ${font.mono}`, letterSpacing: '0.04em', color: vars.color.textMuted });
export const answeredTitle = style({ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' });
export const answeredNote = style({ fontSize: 13, fontStyle: 'italic' });

export const itemKind = style({ font: `500 11px ${font.mono}`, color: vars.color.witness.accent });
export const since = style({ font: `500 11px ${font.mono}`, color: vars.color.textMuted });

export const voice = style({ margin: 0, fontFamily: font.voice, fontSize: 19, lineHeight: '28px', color: vars.color.resident.text });
export const signoff = style({ margin: 0, fontFamily: font.voice, fontStyle: 'italic', fontSize: 15, color: vars.color.resident.text, opacity: 0.8 });
export const list = style({ margin: 0, paddingLeft: 20, fontSize: 14, lineHeight: '22px', color: vars.color.text });

const button = { minHeight: 48, borderRadius: radius.m, font: `500 15px ${font.ui}`, cursor: 'pointer' } as const;
export const primary = style({
  ...button,
  border: 'none',
  background: vars.color.witness.accent,
  color: vars.color.witness.on,
  fontWeight: 600,
  selectors: { '&:disabled': { opacity: 0.5, cursor: 'default' } },
});
export const secondary = style({ ...button, padding: '0 16px', border: `1px solid ${vars.color.borderStrong}`, background: 'none', color: vars.color.text });

export const group = style({ display: 'flex', flexDirection: 'column', borderRadius: 14, overflow: 'hidden', border: `1px solid ${vars.color.border}` });
export const row = style({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  minHeight: 48,
  padding: '0 14px',
  border: 'none',
  borderBottom: `1px solid ${vars.color.border}`,
  background: vars.color.surface,
  color: vars.color.text,
  textDecoration: 'none',
  font: `15px ${font.ui}`,
  textAlign: 'left',
  cursor: 'pointer',
  selectors: { '&:last-child': { borderBottom: 'none' } },
});
/** A workspace's row with its "Mark read" beside it (the witness, 2026-11-20). */
export const rowWrap = style({
  display: 'flex',
  alignItems: 'stretch',
  borderBottom: `1px solid ${vars.color.border}`,
  background: vars.color.surface,
  selectors: { '&:last-child': { borderBottom: 'none' } },
});
export const rowIn = style([row, { flex: 1, minWidth: 0, borderBottom: 'none', background: 'none' }]);
export const markRead = style({
  flexShrink: 0,
  padding: '0 14px',
  border: 'none',
  borderLeft: `1px solid ${vars.color.border}`,
  background: 'none',
  font: `500 12px ${font.ui}`,
  color: vars.color.witness.text,
  cursor: 'pointer',
  selectors: { '&:disabled': { opacity: 0.5, cursor: 'default' } },
});
export const account = style({ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 });

export const kinds = style({ display: 'flex', gap: 6 });
const kind = { minHeight: 34, padding: '0 12px', borderRadius: radius.pill, font: `500 13px ${font.ui}`, cursor: 'pointer' } as const;
export const kindOn = style({ ...kind, border: `1px solid ${vars.color.witness.border}`, background: vars.color.witness.surface, color: vars.color.witness.text });
export const kindOff = style({ ...kind, border: `1px solid ${vars.color.border}`, background: 'none', color: vars.color.textMuted });
export const textarea = style({
  width: '100%',
  padding: 12,
  borderRadius: radius.m,
  border: `1px solid ${vars.color.witness.border}`,
  background: vars.color.ground,
  color: vars.color.text,
  font: `15px/22px ${font.ui}`,
  outline: 'none',
  resize: 'vertical',
});

// A theme proposal's preview: her ground with both accents on it (seshat#56).
export const swatches = style({ display: 'flex', alignItems: 'center', gap: 8, padding: '10px 12px', borderRadius: 10, border: `1px solid ${vars.color.border}`, fontSize: 14 });
export const swatch = style({ width: 16, height: 16, borderRadius: 8 });
export const answer = style({
  minHeight: 40,
  padding: '0 12px',
  borderRadius: 10,
  border: `1px solid ${vars.color.borderStrong}`,
  background: vars.color.groundDeep,
  color: vars.color.text,
  font: `14px ${font.ui}`,
});
export const answerRow = style({ display: 'flex', gap: 8 });
export const colorRow = style({ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12, minHeight: 44, fontSize: 15 });
export const colorPick = style({ display: 'flex', alignItems: 'center', gap: 8 });
// The theme picker's grid (2026-11-23): 24 by 20 cells, the full width.
export const colorGrid = style({ display: 'grid', gridTemplateColumns: 'repeat(24, minmax(0, 1fr))', gap: 1, borderRadius: 8, overflow: 'hidden', border: `1px solid ${vars.color.border}` });
export const colorCell = style({
  aspectRatio: '1',
  minWidth: 0,
  padding: 0,
  border: 'none',
  cursor: 'pointer',
  selectors: { '&[aria-pressed="true"]': { outline: `2px solid ${vars.color.text}`, outlineOffset: -2, zIndex: 1 } },
});
export const swatchButton = style({ width: 28, height: 28, borderRadius: 8, border: `1px solid ${vars.color.borderStrong}`, padding: 0, cursor: 'pointer' });
/** A runtime's own description of what it asks to do (a permission prompt): its text as sent, wrapped, never markup. */
export const summary = style({ margin: 0, padding: '6px 8px', borderRadius: 8, background: vars.color.ground, font: `400 12px ${font.mono}`, whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', color: vars.color.text });
