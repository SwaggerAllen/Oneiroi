import { style } from '@vanilla-extract/css';
import { font, radius, vars } from '../../theme/contract.css';

// The mention list (client#69): a list on the box itself, just above the
// caret's line, six rows at once and scrolling past them, each row at
// least 44px tall so a tap lands on a phone.

export const list = style({
  position: 'fixed',
  zIndex: 120,
  transform: 'translateY(calc(-100% - 4px))',
  maxWidth: 'calc(100vw - 16px)',
  borderRadius: radius.m,
  border: `1px solid ${vars.color.borderStrong}`,
  background: vars.color.surfaceRaised,
  boxShadow: '0 12px 40px -10px rgba(0,0,0,0.6)',
  font: `14px ${font.ui}`,
  color: vars.color.text,
  selectors: { '&[hidden]': { display: 'none' } },
});

export const rows = style({ listStyle: 'none', margin: 0, padding: 4, maxHeight: 6 * 48, overflowY: 'auto', selectors: { '&:empty': { display: 'none' } } });

export const row = style({
  minHeight: 44,
  padding: '6px 10px',
  borderRadius: radius.s,
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'baseline',
  columnGap: 8,
  cursor: 'pointer',
});

export const rowActive = style([row, { background: vars.color.witness.glow }]);

export const insert = style({ font: `600 14px ${font.mono}` });

export const who = style({ color: vars.color.text });

export const does = style({ color: vars.color.textMuted, fontSize: 13 });

export const lines = style({
  color: vars.color.textMuted,
  fontSize: 13,
  selectors: { '&:not(:empty)': { padding: '8px 10px' } },
});
