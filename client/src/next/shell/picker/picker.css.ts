import { style } from '@vanilla-extract/css';
import { font, radius, status, vars } from '../../theme/contract.css';

// The citation picker (client#47): a bottom sheet on a phone, a popover
// anchored to its input on a wide screen.

export const overlay = style({ position: 'fixed', inset: 0, zIndex: 60, background: 'rgba(0,0,0,0.45)', display: 'flex', alignItems: 'flex-end', justifyContent: 'center' });

export const overlayWide = style({ position: 'fixed', inset: 0, zIndex: 60, background: 'rgba(0,0,0,0.2)' });

export const sheet = style({
  width: '100%',
  maxHeight: '85vh',
  overflowY: 'auto',
  borderRadius: '22px 22px 0 0',
  background: vars.color.surfaceRaised,
  borderTop: `1px solid ${vars.color.borderStrong}`,
  boxShadow: '0 -24px 60px -10px rgba(0,0,0,0.8)',
});

export const popover = style({
  position: 'fixed',
  width: 520,
  maxWidth: 'calc(100vw - 24px)',
  maxHeight: '70vh',
  overflowY: 'auto',
  borderRadius: radius.l,
  border: `1px solid ${vars.color.borderStrong}`,
  background: vars.color.surfaceRaised,
  boxShadow: '0 24px 60px -10px rgba(0,0,0,0.7)',
});

export const dialogFrame = style({ outline: 'none' });

export const dialog = style({ outline: 'none', padding: 14, display: 'flex', flexDirection: 'column', gap: 10, font: `14px ${font.ui}`, color: vars.color.text });

export const visuallyHidden = style({ position: 'absolute', width: 1, height: 1, overflow: 'hidden', clip: 'rect(0 0 0 0)', whiteSpace: 'nowrap' });

export const search = style({
  minHeight: 42,
  padding: '0 12px',
  borderRadius: radius.m,
  border: `1px solid ${vars.color.witness.border}`,
  background: vars.color.ground,
  color: vars.color.text,
  font: `15px ${font.ui}`,
  outline: 'none',
  selectors: { '&:focus': { boxShadow: `0 0 0 3px ${vars.color.witness.glow}` } },
});

export const row = style({ display: 'flex', flexWrap: 'wrap', gap: 6, alignItems: 'center' });

export const chip = style({
  minHeight: 30,
  padding: '0 11px',
  borderRadius: radius.pill,
  border: `1px solid ${vars.color.border}`,
  background: 'none',
  color: vars.color.textMuted,
  font: `500 12px ${font.ui}`,
  cursor: 'pointer',
  selectors: {
    '&[aria-pressed="true"]': { background: vars.color.resident.surfaceStrong, borderColor: vars.color.resident.borderStrong, color: vars.color.resident.text },
    '&:disabled': { opacity: 0.5, cursor: 'default' },
  },
});

export const list = style({ listStyle: 'none', margin: 0, padding: 0, display: 'flex', flexDirection: 'column', gap: 6, maxHeight: '34vh', overflowY: 'auto' });

export const option = style({
  display: 'flex',
  gap: 8,
  alignItems: 'flex-start',
  padding: 9,
  borderRadius: 10,
  background: vars.color.surface,
  border: `1px solid ${vars.color.border}`,
  cursor: 'pointer',
  selectors: {
    '&[aria-selected="true"]': { borderColor: vars.color.witness.borderStrong },
    '&[data-active="true"]': { boxShadow: `0 0 0 2px ${vars.color.witness.glow}` },
    '&[aria-disabled="true"]': { opacity: 0.55, cursor: 'default' },
  },
});

export const optionBody = style({ display: 'flex', flexDirection: 'column', gap: 3, flex: 1, minWidth: 0 });
export const optionTitle = style({ fontWeight: 500, overflowWrap: 'anywhere' });
export const optionText = style({ fontSize: 12, lineHeight: '17px', color: vars.color.textMuted, overflowWrap: 'anywhere' });
export const reach = style({ fontSize: 12, color: vars.color.witness.text });

export const repliesButton = style({ border: 'none', background: 'none', color: vars.color.witness.text, font: `500 12px ${font.ui}`, cursor: 'pointer', whiteSpace: 'nowrap' });

export const note = style({ margin: 0, fontSize: 12, color: vars.color.textMuted });
export const warn = style({ margin: 0, fontSize: 12, color: status.warn });

export const preview = style({ display: 'flex', flexDirection: 'column', gap: 6, padding: 10, borderRadius: 10, border: `1px solid ${vars.color.borderStrong}`, background: vars.color.ground });
export const string = style({ font: `12px ${font.mono}`, overflowWrap: 'anywhere', color: vars.color.resident.text });
export const reason = style({ margin: 0, fontSize: 13, color: status.error });
export const excerpt = style({ margin: 0, fontSize: 12, lineHeight: '18px', color: vars.color.textMuted, whiteSpace: 'pre-wrap' });

export const actions = style({ display: 'flex', justifyContent: 'flex-end', gap: 8, flexWrap: 'wrap' });

export const button = style({
  minHeight: 34,
  padding: '0 14px',
  borderRadius: radius.pill,
  border: `1px solid ${vars.color.border}`,
  background: 'none',
  color: vars.color.text,
  font: `500 13px ${font.ui}`,
  cursor: 'pointer',
  selectors: { '&:disabled': { opacity: 0.45, cursor: 'default' } },
});

export const primary = style([button, { background: vars.color.witness.accent, borderColor: vars.color.witness.accent, color: vars.color.witness.on }]);

export const plus = style({
  flex: 'none',
  width: 32,
  height: 32,
  borderRadius: radius.pill,
  border: `1px solid ${vars.color.border}`,
  background: 'none',
  color: vars.color.textMuted,
  font: `600 18px ${font.ui}`,
  lineHeight: '28px',
  cursor: 'pointer',
  alignSelf: 'flex-end',
  selectors: { '&:hover': { color: vars.color.text, borderColor: vars.color.borderStrong } },
});

/** A field with its "+" beside it. */
export const withPlus = style({ display: 'flex', gap: 6, alignItems: 'flex-end' });
export const grow = style({ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column' });

export const letter = style({ display: 'flex', flexDirection: 'column', gap: 6 });
export const letterBox = style({
  minHeight: 90,
  padding: 8,
  borderRadius: radius.s,
  border: `1px solid ${vars.color.border}`,
  background: vars.color.ground,
  color: vars.color.text,
  font: `13px ${font.ui}`,
});
export const select = style({ minHeight: 32, borderRadius: radius.s, border: `1px solid ${vars.color.border}`, background: vars.color.ground, color: vars.color.text });

