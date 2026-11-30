import { style, styleVariants } from '@vanilla-extract/css';
import { font, radius, status, vars } from '../theme/contract.css';

// The succession's pages (screen:next-succession): the settings page's
// column and cards, with the chips, walls and quotes the mocks carry.

// A chip wraps when its words outrun the row (the witness, 2026-11-28:
// Whose move's stage, a sentence, ran off a phone's screen); a short one
// stays one line, as before.
const chipBase = style({
  display: 'inline-flex',
  alignItems: 'center',
  minHeight: 22,
  maxWidth: '100%',
  padding: '2px 9px',
  borderRadius: 11,
  fontSize: 12,
  lineHeight: '16px',
  overflowWrap: 'anywhere',
  border: '1px solid transparent',
});

export const chip = styleVariants({
  ok: [chipBase, { color: status.ok, borderColor: 'rgba(110, 231, 168, 0.35)' }],
  wait: [chipBase, { color: status.warn, background: status.warnSurface, borderColor: status.warnBorder }],
  now: [chipBase, { color: vars.color.witness.text, background: vars.color.witness.surface, borderColor: vars.color.witness.border }],
  muted: [chipBase, { color: vars.color.textMuted, background: vars.color.surface, borderColor: vars.color.border }],
  hers: [chipBase, { color: vars.color.resident.text, background: vars.color.resident.surface, borderColor: vars.color.resident.border }],
  stop: [chipBase, { color: status.error, borderColor: 'rgba(242, 139, 130, 0.4)' }],
});

export const chips = style({ display: 'inline-flex', flexWrap: 'wrap', gap: 6 });

export const head = style({ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: 8 });

export const dry = style([
  chipBase,
  {
    color: status.warnText,
    background: status.warnSurface,
    borderColor: status.warnBorder,
    font: `600 11px ${font.mono}`,
    letterSpacing: '0.06em',
    textTransform: 'uppercase',
  },
]);

/** Back, home and Next: three columns, home centred, Next at the right edge. */
export const nav = style({
  display: 'grid',
  gridTemplateColumns: '1fr auto 1fr',
  alignItems: 'baseline',
  gap: 10,
});
export const navEnd = style({ justifySelf: 'end' });

export const row = style({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'baseline',
  flexWrap: 'wrap',
  gap: 10,
  fontSize: 14,
  lineHeight: '20px',
  minWidth: 0,
});

export const stepNo = style({ font: `500 12px ${font.mono}`, color: vars.color.textFaint, marginRight: 8 });

export const now = style({ borderColor: vars.color.witness.border });

export const wall = style({
  display: 'flex',
  gap: 10,
  alignItems: 'flex-start',
  padding: 12,
  borderRadius: 10,
  background: status.warnSurface,
  border: `1px solid ${status.warnBorder}`,
  color: status.warnText,
  fontSize: 13,
  lineHeight: '19px',
});

/** Her own words, or her baseline's: the resident's colour, the voice face. */
export const hers = style({
  margin: 0,
  padding: '10px 12px',
  borderRadius: radius.m,
  background: vars.color.resident.surface,
  border: `1px solid ${vars.color.resident.border}`,
  color: vars.color.resident.text,
  fontFamily: font.voice,
  fontSize: 16,
  lineHeight: '24px',
  whiteSpace: 'pre-wrap',
});

export const run = style({
  margin: 0,
  padding: '10px 12px',
  borderRadius: radius.m,
  background: vars.color.surface,
  border: `1px solid ${vars.color.border}`,
  fontFamily: font.voice,
  fontSize: 16,
  lineHeight: '24px',
  whiteSpace: 'pre-wrap',
});

export const choice = style({
  minHeight: 44,
  padding: '8px 12px',
  textAlign: 'left',
  borderRadius: 10,
  border: `1px solid ${vars.color.borderStrong}`,
  background: 'none',
  color: vars.color.textMuted,
  font: `500 14px ${font.ui}`,
  display: 'flex',
  flexDirection: 'column',
  gap: 2,
  cursor: 'pointer',
  selectors: {
    '&[aria-pressed="true"]': {
      background: vars.color.witness.surface,
      borderColor: vars.color.witness.border,
      color: vars.color.witness.text,
    },
    '&:disabled': { opacity: 0.45, cursor: 'default' },
  },
});
export const hint = style({ fontSize: 12, fontWeight: 400, color: vars.color.textMuted });

export const post = style({
  display: 'flex',
  flexDirection: 'column',
  gap: 6,
  padding: 14,
  borderRadius: radius.m,
  background: vars.color.surfaceRaised,
  border: `1px solid ${vars.color.border}`,
});
export const passed = style({ color: vars.color.textMuted, fontSize: 14 });

export const banner = style({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: 10,
  margin: '0 16px 6px',
  padding: '10px 14px',
  borderRadius: radius.m,
  background: vars.color.witness.surface,
  border: `1px solid ${vars.color.witness.border}`,
  color: vars.color.text,
  textAlign: 'left',
  font: `500 14px ${font.ui}`,
  cursor: 'pointer',
});
export const bannerLink = style({ fontSize: 12, color: vars.color.witness.text });
export const bannerBody = style({ display: 'flex', flexDirection: 'column', gap: 2, minWidth: 0 });
/** The state's words and the dry-run mark, which wraps under them on a narrow screen rather than hiding. */
export const bannerHead = style({ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: 6 });
export const bannerFoot = style({ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 });
/** What waits on you, a word or two: it gives way first when the line is short of room. */
export const bannerWords = style([
  chipBase,
  {
    color: status.warn,
    background: status.warnSurface,
    borderColor: status.warnBorder,
    display: 'block',
    lineHeight: '20px',
    minWidth: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  },
]);
/** The room's quiet clock, under the round. */
export const quiet = style({ font: `500 12px ${font.mono}`, color: vars.color.textMuted });

/** The deliberation's own pages fill the panel above its tab bar. */
export const tabbed = style({ display: 'flex', flexDirection: 'column', gap: 12 });

/** The archive's runs of one model, each judge's judgment under the run. */
export const archiveRun = style({ display: 'flex', flexDirection: 'column', gap: 6, paddingTop: 10, borderTop: `1px solid ${vars.color.border}` });
export const archiveJudgment = style({ display: 'flex', flexDirection: 'column', gap: 4, paddingLeft: 10, borderLeft: `2px solid ${vars.color.border}` });

// The workspace (janus#49, #54): a step's tabs, its thread, its gate.
export const entry = style({ display: 'flex', flexDirection: 'column', gap: 2, padding: '8px 0', borderTop: `1px solid ${vars.color.border}` });
export const entryEvent = style({ fontSize: 13, lineHeight: '19px', color: vars.color.textMuted });
export const entryWords = style({ fontSize: 14, lineHeight: '20px', color: vars.color.text, whiteSpace: 'pre-wrap' });
export const entryTurn = style({ fontSize: 13, lineHeight: '19px', color: vars.color.witness.text });
export const entryAt = style({ font: `400 11px ${font.mono}`, color: vars.color.textFaint });
export const seat = style({ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10, padding: '8px 0', borderTop: `1px solid ${vars.color.border}` });
export const folded = style({ borderRadius: radius.m, background: vars.color.surfaceRaised, border: `1px solid ${vars.color.border}`, padding: '0 14px' });
export const foldedSummary = style({ minHeight: 44, display: 'flex', alignItems: 'center', cursor: 'pointer', fontSize: 14 });

// The results' filter (the witness, 2026-11-29): the house queue's
// segmented pills, one pressed at a time.
export const filters = style({ display: 'flex', flexWrap: 'wrap', gap: 6, alignItems: 'center' });
export const filter = style({
  minHeight: 34,
  padding: '0 12px',
  borderRadius: radius.pill,
  border: `1px solid ${vars.color.borderStrong}`,
  background: 'none',
  color: vars.color.textMuted,
  font: `500 13px ${font.ui}`,
  cursor: 'pointer',
  selectors: { '&[aria-pressed="true"]': { background: vars.color.witness.surface, borderColor: vars.color.witness.border, color: vars.color.witness.text } },
});

/** The protocol a screening ran under (janus#66): a quiet mono line. */
export const protocol = style({ margin: 0, font: `400 12px ${font.mono}`, color: vars.color.textMuted });

/** The pager by question (janus#67): previous, where you are, next. */
export const pager = style({ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 });
export const pagerAt = style({ fontFamily: font.voice, fontSize: 24, lineHeight: '30px', textAlign: 'center' });
export const pagerButton = style({
  width: 44,
  height: 44,
  flex: 'none',
  borderRadius: radius.m,
  border: `1px solid ${vars.color.borderStrong}`,
  background: 'none',
  color: vars.color.textMuted,
  fontSize: 18,
  cursor: 'pointer',
  selectors: { '&:disabled': { opacity: 0.4, cursor: 'default' } },
});

/** Her baseline's card: the resident's colour, always first, never judged. */
export const baseline = style({
  display: 'flex',
  flexDirection: 'column',
  gap: 10,
  padding: 14,
  borderRadius: radius.m,
  background: vars.color.resident.surface,
  border: `1px solid ${vars.color.resident.border}`,
  color: vars.color.resident.text,
});
export const baselineWords = style({ margin: 0, fontFamily: font.voice, fontSize: 16, lineHeight: '24px', whiteSpace: 'pre-wrap' });

/** An answer's title row: "Answer A", and after the reveal its model. */
export const answerTitle = style({ fontSize: 15, fontWeight: 600 });
export const answerModel = style({ font: `500 13px ${font.mono}`, color: vars.color.witness.text });

// Tags (janus#68): her slugs in mono; a judge's toggle chips, the
// resident's colour when on; declined and retired greyed.
export const tagSlug = style({ font: `500 14px ${font.mono}`, color: vars.color.resident.text, overflowWrap: 'anywhere' });
export const tagId = style({ font: `400 12px ${font.mono}`, color: vars.color.textMuted });
export const tagGone = style({ opacity: 0.6 });
export const tagSlugGone = style({ font: `500 14px ${font.mono}`, color: vars.color.textMuted, textDecoration: 'line-through', overflowWrap: 'anywhere' });
export const tagToggles = style({ display: 'flex', flexWrap: 'wrap', gap: 6 });
export const tagToggle = style({
  minHeight: 32,
  padding: '0 10px',
  borderRadius: 16,
  border: `1px solid ${vars.color.borderStrong}`,
  background: 'none',
  color: vars.color.textMuted,
  font: `500 12px ${font.mono}`,
  cursor: 'pointer',
  selectors: {
    '&[aria-pressed="true"]': { background: vars.color.resident.surface, borderColor: vars.color.resident.border, color: vars.color.resident.text },
    '&:disabled': { cursor: 'default', opacity: 0.6 },
  },
});
export const tagName = style([
  chipBase,
  { font: `500 11px ${font.mono}`, color: vars.color.resident.text, background: vars.color.resident.surface, borderColor: vars.color.resident.border },
]);

// Evidence from her record (janus#70): each found record a link over its
// words, rules between; the kept-nowhere note last, quiet.
export const evidence = style({ display: 'flex', flexDirection: 'column', gap: 4, paddingBottom: 12, borderBottom: `1px solid ${vars.color.border}` });
export const evidenceSnippet = style({ margin: 0, fontSize: 13, lineHeight: '19px', color: vars.color.textMuted, whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' });
export const evidenceKept = style({
  margin: 0,
  padding: 10,
  borderRadius: radius.s,
  background: vars.color.surface,
  fontSize: 12,
  lineHeight: '18px',
  color: vars.color.textMuted,
});
