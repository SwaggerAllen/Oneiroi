import { style } from '@vanilla-extract/css';
import { vars, font, radius, wide } from '../theme/contract.css';

export const button = style({
  display: 'inline-flex',
  width: 'max-content',
  alignItems: 'center',
  justifyContent: 'center',
  gap: 6,
  flexShrink: 0,
  minHeight: 44,
  minWidth: 44,
  padding: 4,
  border: 0,
  borderRadius: radius.s,
  font: 'inherit',
  fontSize: 13,
  cursor: 'pointer',
  color: vars.color.textMuted,
  background: 'transparent',
  ':hover': { background: vars.color.surfaceRaised, color: vars.color.text },
  selectors: { '&[aria-disabled="true"]': { cursor: 'help', color: vars.color.textFaint } },
  '@media': { [wide + ' and (hover: hover) and (pointer: fine)']: { minHeight: 32, minWidth: 32 } },
});
export const row = style({
  '@media': {
    '(hover: hover) and (pointer: fine) and (not (any-pointer: coarse))': {
      selectors: { '*:not(:hover):not(:focus-within) > &': { opacity: 0 } },
    },
  },
});
export const visuallyHidden = style({ position: 'absolute', width: 1, height: 1, overflow: 'hidden', clip: 'rect(0 0 0 0)', whiteSpace: 'nowrap' });
export const notice = style({
  position: 'fixed',
  bottom: 'max(80px, env(safe-area-inset-bottom))',
  left: '50%',
  transform: 'translateX(-50%)',
  zIndex: 2000,
  width: 'max-content',
  maxWidth: '90vw',
  padding: 12,
  borderRadius: radius.m,
  border: '1px solid ' + vars.color.borderStrong,
  color: vars.color.text,
  background: vars.color.surfaceRaised,
  fontFamily: font.ui,
  fontSize: 14,
  overflowX: 'auto',
  textAlign: 'left',
  ':empty': { display: 'none' },
});
