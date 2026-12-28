import type { GateDrop, GateRow } from '../../api/types';

/** Whether a drop may be saved: a note, and its consequence shown first where its plugin has one (A32, xenia#29). */
export const dropReady = (note: string, consequence: string | null, shown: boolean) => note.trim() !== '' && (consequence === null || shown);

/** A house template's reviews change only by the gate act (sunna/queue#29). */
export const REVIEWS_BY_GATE = 'Its reviews differ from the saved template: add or drop a review with Change gates…, not by saving the template.';

/** Whether two templates' reviews differ in what they guard (artifact, destination, action), counted. */
export function reviewsDiffer(a: { type: string; artifact?: string | null; destination?: string | null; action?: string | null }[][], b: { type: string; artifact?: string | null; destination?: string | null; action?: string | null }[][]): boolean {
  const of = (layers: typeof a) =>
    layers
      .flat()
      .filter((s) => s.type === 'review')
      .map((s) => [s.artifact ?? '', s.destination ?? '', s.action ?? ''].join('|'))
      .sort()
      .join('\n');
  return of(a) !== of(b);
}

const when = (iso: string | null) => (iso ? ` ${new Date(iso).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })}` : '');
const said = (note: string | null) => (note ? `: ${note}` : '');

/** A review's state in words (sunna/queue#29): its state, and the person and note behind it; a reopened one keeps its earlier decision. */
export function gateLine(r: GateRow, name: (who: string) => string): string {
  const by = r.by ? name(r.by) : 'someone';
  switch (r.state) {
    case 'pending':
      return `pending · layer ${r.layer}`;
    case 'active':
      return 'reviewing';
    case 'decided':
      return `${r.outcome ?? 'decided'} by ${by}${said(r.note)}`;
    case 'reopened':
      return `open again; earlier ${r.earlier ?? 'decided'} by ${by}${said(r.note)}`;
    case 'waived':
      return `waived by ${by}${when(r.at)}${said(r.note)}`;
    case 'skipped':
      return `skipped by ${by}${when(r.at)}${said(r.note)}`;
  }
}

/** A recorded drop in words (sunna/queue#30). */
export const dropLine = (d: GateDrop, name: (who: string) => string) => `dropped by ${d.actor ? name(d.actor) : 'someone'}${when(d.at)}${said(d.note)}`;
