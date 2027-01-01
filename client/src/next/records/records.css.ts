import { style } from '@vanilla-extract/css';
import { font, radius, status, vars, wide } from '../theme/contract.css';

export const tab = style({ flex: 1, minHeight: 0, display: 'flex' });

export const treeColumn = style({
  display: 'none',
  '@media': {
    [wide]: {
      display: 'flex',
      flexDirection: 'column',
      width: 300,
      flex: 'none',
      minHeight: 0,
      borderRight: `1px solid ${vars.color.border}`,
    },
  },
});

export const page = style({ flex: 1, minWidth: 0, minHeight: 0, display: 'flex', flexDirection: 'column' });

export const pad = style({ display: 'flex', flexDirection: 'column', gap: 4, padding: '8px 12px 24px' });

export const heading = style({ margin: '10px 4px 4px', font: `500 11px ${font.mono}`, letterSpacing: '0.04em', color: vars.color.textFaint });

export const folder = style({
  display: 'flex',
  alignItems: 'center',
  gap: 10,
  minHeight: 44,
  padding: '0 10px',
  borderRadius: 10,
  border: '1px solid transparent',
  background: 'none',
  color: vars.color.text,
  font: `15px ${font.ui}`,
  textAlign: 'left',
  width: '100%',
  cursor: 'pointer',
  selectors: {
    '&[data-hers="true"]': { background: vars.color.resident.surface, borderColor: vars.color.resident.border },
    '&[aria-current="page"]': { borderColor: vars.color.witness.border },
  },
});

export const folderName = style({ flex: 1, minWidth: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' });
export const badge = style({ flex: 'none', font: `500 10px ${font.mono}`, color: vars.color.textMuted });
export const badgeHers = style([badge, { color: vars.color.resident.text }]);
export const badgeWaits = style([badge, { color: vars.color.witness.accent }]);

export const file = style({
  display: 'flex',
  alignItems: 'center',
  gap: 8,
  minHeight: 38,
  padding: '0 10px 0 40px',
  border: 'none',
  borderRadius: 8,
  background: 'none',
  color: vars.color.text,
  font: `13px ${font.mono}`,
  textAlign: 'left',
  width: '100%',
  cursor: 'pointer',
  selectors: { '&[aria-current="page"]': { background: vars.color.surface, color: vars.color.witness.text } },
});

// A subfolder inside a kind (a research pass, a thread): a quieter row than a kind.
export const subfolder = style({
  display: 'flex',
  alignItems: 'center',
  gap: 8,
  minHeight: 38,
  paddingRight: 10,
  border: 'none',
  borderRadius: 8,
  background: 'none',
  color: vars.color.textMuted,
  font: `500 13px ${font.mono}`,
  textAlign: 'left',
  width: '100%',
  cursor: 'pointer',
  selectors: { '&:hover, &:focus-visible': { color: vars.color.text } },
});

export const fileName = style({ flex: 1, minWidth: 0, overflowWrap: 'anywhere' });
export const fileDate = style({ flex: 'none', font: `500 11px ${font.mono}`, color: vars.color.textFaint });
export const orderRow = style({ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, margin: '6px 4px 2px' });
export const order = style({
  minHeight: 32,
  padding: '0 8px',
  borderRadius: 8,
  border: `1px solid ${vars.color.border}`,
  background: vars.color.ground,
  color: vars.color.text,
  font: `13px ${font.ui}`,
});

export const settings = style({
  width: 36,
  height: 36,
  flex: 'none',
  border: 'none',
  borderRadius: 8,
  background: 'none',
  color: vars.color.textMuted,
  cursor: 'pointer',
});

export const back = style({
  alignSelf: 'flex-start',
  minHeight: 40,
  padding: '0 10px',
  border: 'none',
  background: 'none',
  color: vars.color.witness.accent,
  font: `500 14px ${font.ui}`,
  cursor: 'pointer',
  '@media': { [wide]: { display: 'none' } },
});

// Back, kept at the top of a long record as it scrolls (2026-11-17).
export const backBar = style({
  position: 'sticky',
  top: 0,
  zIndex: 2,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: 8,
  margin: '0 -20px',
  padding: '0 10px',
  background: vars.color.ground,
  borderBottom: `1px solid ${vars.color.border}`,
});

const backButton = {
  minHeight: 40,
  padding: '0 10px',
  border: 'none',
  background: 'none',
  font: `500 14px ${font.ui}`,
  cursor: 'pointer',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
} as const;

export const backStep = style({ ...backButton, minWidth: 0, color: vars.color.witness.accent, textAlign: 'left' });
export const backRoot = style({ ...backButton, flex: 'none', color: vars.color.textMuted });

export const viewer = style({ display: 'flex', flexDirection: 'column', gap: 12, padding: '4px 20px 32px', maxWidth: 720, width: '100%', margin: '0 auto' });
export const meta = style({ font: `500 11px ${font.mono}`, color: vars.color.textMuted, textTransform: 'uppercase', overflowWrap: 'anywhere' });
export const title = style({ margin: 0, fontFamily: font.voice, fontWeight: 500, fontSize: 32, lineHeight: '38px', color: vars.color.text });

export const bar = style({
  display: 'flex',
  alignItems: 'center',
  gap: 8,
  padding: '9px 12px',
  borderRadius: 10,
  background: vars.color.surface,
  border: `1px solid ${vars.color.border}`,
  fontSize: 13,
  color: vars.color.textMuted,
});

export const links = style({ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: 6 });
export const linksLabel = style({ font: `500 11px ${font.mono}`, color: vars.color.textFaint, marginRight: 4 });
export const chip = style({
  padding: '3px 8px',
  borderRadius: 6,
  border: `1px solid ${vars.color.resident.border}`,
  background: vars.color.resident.surfaceStrong,
  color: vars.color.resident.text,
  font: `500 12px ${font.mono}`,
  cursor: 'pointer',
  selectors: { '&[data-broken="true"]': { opacity: 0.55, textDecoration: 'line-through' } },
});

export const card = style({
  display: 'flex',
  flexDirection: 'column',
  gap: 10,
  padding: 14,
  borderRadius: radius.l,
  background: vars.color.surfaceRaised,
  border: `1px solid ${vars.color.border}`,
});

export const cardHeading = style({ margin: 0, font: `500 11px ${font.mono}`, letterSpacing: '0.04em', color: vars.color.textFaint });

export const grid = style({ display: 'grid', gridTemplateColumns: '120px 1fr', gap: '8px 10px', fontSize: 14 });
export const label = style({ color: vars.color.textMuted });

export const note = style({ margin: 0, fontSize: 13, lineHeight: '19px', color: vars.color.textMuted });

export const emptyPage = style({ margin: 'auto', color: vars.color.textMuted, fontSize: 14 });

// History, diff, restore (seshat#54) and the editor under a lease (seshat#55).
export const tools = style({ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' });
const control = { minHeight: 38, padding: '0 12px', borderRadius: 10, font: `500 13px ${font.ui}`, cursor: 'pointer' } as const;
export const action = style({
  ...control,
  border: 'none',
  background: vars.color.witness.accent,
  color: vars.color.witness.on,
  fontWeight: 600,
  selectors: { '&:disabled': { opacity: 0.45, cursor: 'default' } },
});
export const quiet = style({ ...control, border: `1px solid ${vars.color.borderStrong}`, background: 'none', color: vars.color.text });
export const leaseNote = style({ font: `500 11px ${font.mono}`, color: vars.color.witness.accent });
export const input = style({
  minHeight: 40,
  padding: '0 12px',
  borderRadius: 10,
  border: `1px solid ${vars.color.borderStrong}`,
  background: vars.color.groundDeep,
  color: vars.color.text,
  font: `14px ${font.ui}`,
  flex: '1 1 200px',
});
// The same field in a stacked form: in a column, the row's 200px basis
// would become each field's height.
export const inputStacked = style([input, { flex: 'none', minHeight: 44 }]);

export const editor = style({
  minHeight: '50vh',
  padding: 14,
  borderRadius: radius.m,
  border: `1px solid ${vars.color.borderStrong}`,
  background: vars.color.groundDeep,
  color: vars.color.text,
  font: `14px/22px ${font.mono}`,
  resize: 'vertical',
});
export const restore = style({ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' });
export const versions = style({ listStyle: 'none', margin: 0, padding: 0, display: 'flex', flexDirection: 'column', gap: 8 });
export const version = style({
  display: 'flex',
  flexDirection: 'column',
  gap: 6,
  padding: '10px 12px',
  borderRadius: radius.m,
  background: vars.color.surface,
  border: `1px solid ${vars.color.border}`,
  selectors: { '&[data-open="true"]': { borderColor: vars.color.witness.border } },
});
export const versionHead = style({
  display: 'flex',
  justifyContent: 'space-between',
  gap: 10,
  flexWrap: 'wrap',
  padding: 0,
  border: 'none',
  background: 'none',
  color: vars.color.text,
  font: `500 14px ${font.ui}`,
  textAlign: 'left',
  cursor: 'pointer',
});
export const versionBody = style({ display: 'flex', flexDirection: 'column', gap: 8 });
export const diff = style({ margin: 0, padding: 10, borderRadius: 8, background: vars.color.groundDeep, font: `12px/19px ${font.mono}`, overflowX: 'auto', maxHeight: 420 });
export const diffLine = style({
  display: 'block',
  whiteSpace: 'pre-wrap',
  color: vars.color.textMuted,
  selectors: {
    '&[data-op="ins"]': { color: status.ok, background: 'rgba(80, 200, 120, 0.08)' },
    '&[data-op="del"]': { color: status.error, background: 'rgba(240, 90, 90, 0.08)' },
  },
});

export const addMessage = style({
  position: 'sticky',
  top: 0,
  bottom: 0,
  zIndex: 1,
  padding: '12px 0',
  display: 'flex',
  flexDirection: 'column',
  gap: 8,
  background: vars.color.ground,
  overflowWrap: 'anywhere',
});

export const messageField = style({
  display: 'flex',
  flexDirection: 'column',
  gap: 4,
  minWidth: 0,
  color: vars.color.text,
  font: `500 14px ${font.ui}`,
});
