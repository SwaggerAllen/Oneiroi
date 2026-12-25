import { style } from '@vanilla-extract/css';
import { font, vars } from '../theme/contract.css';

// A tool call opened whole (screen:next-chat, "Opening a call"): every
// text untruncated, selectable and copyable as it was.
export const block = style({ display: 'flex', flexDirection: 'column', gap: 4, minWidth: 0 });
export const caption = style({ margin: 0, font: `500 11px ${font.mono}`, color: vars.color.textFaint, overflowWrap: 'anywhere' });
export const pre = style({
  margin: 0,
  padding: '8px 10px',
  borderRadius: 8,
  border: `1px solid ${vars.color.border}`,
  background: vars.color.surfaceRaised,
  font: `12px/18px ${font.mono}`,
  color: vars.color.text,
  whiteSpace: 'pre-wrap',
  overflowWrap: 'anywhere',
  userSelect: 'text',
  minWidth: 0,
});
export const copy = style({
  alignSelf: 'flex-start',
  background: 'none',
  border: 'none',
  padding: 0,
  color: vars.color.witness.accent,
  font: `500 11px ${font.mono}`,
  cursor: 'pointer',
});
// The tool line as a button: the line's look, nothing of a button's.
export const line = style({
  background: 'none',
  border: 'none',
  padding: 0,
  textAlign: 'left',
  cursor: 'pointer',
});
export const list = style({ margin: 0, paddingLeft: 18, display: 'flex', flexDirection: 'column', gap: 4 });
