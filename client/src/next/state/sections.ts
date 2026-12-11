// The sections a tab or page keeps in its address (client#31; Andrew,
// 2026-12-04: "Then we should do step 2"). A section a person goes to,
// links to, or expects Back to return from is a path under its tab or
// page; its default is the tab's root, so the tab tapped again (its root)
// opens it. What only shapes the screen in front of you (a form open, a
// filter, a confirm step) stays in the component, kept by the tab staying
// mounted; Work's tabs are its pages, not kept mounted, so Work's filters
// are its query's (client#33; Backlog's too, the witness, 2026-12-11).

/** Chat (`#/r/<slug>/chat/…`): the conversation at the root (and at `turn/<session>/<turn>`), `sessions`, `mail`. */
export type ChatView = 'conversation' | 'sessions' | 'mail';
export const chatView = (path: string): ChatView => (path === 'sessions' || path.startsWith('sessions/') ? 'sessions' : path === 'mail' || path.startsWith('mail/') ? 'mail' : 'conversation');
export const chatPath = (view: ChatView): string => (view === 'conversation' ? '' : view);

/** Time (`#/r/<slug>/time/…`): the calendar at the root (and its `day/<date>`), `rhythm`. */
export type TimeView = 'calendar' | 'rhythm';
export const timeView = (path: string): TimeView => (path === 'rhythm' || path.startsWith('rhythm/') ? 'rhythm' : 'calendar');
export const timePath = (view: TimeView): string => (view === 'calendar' ? '' : view);

/**
 * The month the calendar shows is in the address too (Andrew,
 * 2026-12-04: "it makes sense to move the month into the address"):
 * `month/YYYY-MM`, and the current month at the root, so Time tapped
 * again shows this month. Null when the path names no month.
 */
export function timeMonth(path: string): { year: number; month: number } | null {
  const m = /^month\/(\d{4})-(\d{2})$/.exec(path);
  if (!m) return null;
  const month = Number(m[2]);
  return month >= 1 && month <= 12 ? { year: Number(m[1]), month } : null;
}
export const monthPath = (shown: { year: number; month: number }, current: { year: number; month: number }): string =>
  shown.year === current.year && shown.month === current.month ? '' : `month/${shown.year}-${String(shown.month).padStart(2, '0')}`;

/** Regression (`#/settings/regression/…`): trials at the root, `runs`, one run at `runs/<ref>`, `catalog`. */
export type RegressionView = 'trials' | 'runs' | 'catalog';
export function regressionPlace(path: string): { view: RegressionView; run: string | null } {
  const [first, ...rest] = path.split('/');
  if (first === 'runs') return { view: 'runs', run: rest.length > 0 && rest.join('/') !== '' ? rest.join('/') : null };
  if (first === 'catalog') return { view: 'catalog', run: null };
  return { view: 'trials', run: null };
}
export const regressionPath = (view: RegressionView, run: string | null = null): string => (run ? `runs/${run}` : view === 'trials' ? '' : view);

/** The operator's shell (`#/operator/…`): the queue at the root, each other section by its name. */
export const OPERATOR_SECTIONS = ['queue', 'status', 'residents', 'spans', 'door', 'roles', 'invites', 'triage'] as const;
export type OperatorSection = (typeof OPERATOR_SECTIONS)[number];
export const operatorSection = (path: string): OperatorSection => OPERATOR_SECTIONS.find((s) => s === path.split('/')[0]) ?? 'queue';
export const operatorPath = (section: OperatorSection): string => (section === 'queue' ? '' : section);
