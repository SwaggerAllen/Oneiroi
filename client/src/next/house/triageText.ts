import type { QueueActivity, QueueTaskWait } from '../../api/types';
import type { TriageEntry } from '../../api/client';
import { nameOf, type Names } from './queueText';

// Triage's words (client#44, sunna/queue#13): what a card says, and what
// a decision says before it is made. The server decides; these only say.

/** The step types that take work, the fold's owing step among them (sunna/queue#9). */
export const WORK_TYPES = ['draft', 'implement', 'decision-transfer', 'resolve-conflicts'];

const whose = (names: Names, who: string | null) => {
  if (!who) return "nobody's";
  const name = nameOf(names, who);
  return name === 'you' ? 'your' : `${name}'s`;
};

/** What it holds: `holds 196.1, Lily's draft · closing: waits for triage`, or `holds nothing`. */
export function holdsLine(e: TriageEntry, names: Names): string {
  if (!e.holds) return 'holds nothing';
  const closing = e.holds.close_waiting ? ' · closing: waits for triage' : '';
  return `holds ${e.holds.act}, ${whose(names, e.holds.holder)} ${e.holds.type}${closing}`;
}

/** The task it was found in: the step it is attached to, else the source it named. */
export const sourceOf = (e: TriageEntry, sourceTask: number | null | undefined): number | null => e.attached?.task ?? sourceTask ?? null;

/** Its waits, each with its title. */
export function waitsLine(e: TriageEntry): string | null {
  if (e.waits_on.length === 0) return null;
  return `waits on ${e.waits_on.map((w) => `#${w.number} ${w.title}`).join(', ')}`;
}

/** Whether its source waits on it (sunna/queue#11). */
export function sourceLine(e: TriageEntry, source: number | null): string | null {
  if (source === null) return null;
  return e.source_waits ? `#${source} waits on it` : `#${source} does not wait on it`;
}

/** The three requirements of an accept (sunna/backlog#3), each filled, proposed or missing. */
export function requirementsLine(e: TriageEntry): string {
  const r = e.requirements;
  const layers = e.template ? `layers (${e.template}): ${r.layers}` : `layers (by hand): ${r.layers}`;
  return `batch: ${r.batch} · labels: ${r.labels} · ${layers}`;
}

/** Where it was filed from. */
export function filedLine(e: TriageEntry, names: Names): string {
  const by = e.filer ? nameOf(names, e.filer) : 'someone';
  const when = e.filed_at ? e.filed_at.slice(0, 10) : '';
  const where = e.conversation ? ` · from ${e.surface ? `${e.surface.replace(/_/g, ' ')} ` : ''}${e.conversation}` : '';
  return `filed by ${by}${when ? ` on ${when}` : ''}${where}`;
}

type Batch = { number: number; name: string | null; open: boolean; top: boolean };

/**
 * What an accept does with its batch, said before it is made: an open
 * batch schedules it at once; a closed one leaves a waiting source paused.
 */
export function acceptWarning(batch: Batch | null, many: boolean, n: number | null, source: number | null, sourceWaits: boolean): string {
  const it = many ? 'each one' : n !== null ? `#${n}` : 'it';
  if (!batch) return `With no batch, a rule batch its labels match takes ${many ? 'each' : 'it'}; with none matching, the accept is refused.`;
  if (batch.open || batch.top) return `Batch ${batch.number} is open: ${it}'s first step becomes ready at once, last in the batch.`;
  if (source !== null && sourceWaits) return `Batch ${batch.number} is closed: #${source} stays paused until ${it} is done or someone removes the wait.`;
  return `Batch ${batch.number} is closed: ${it} waits there until the batch opens.`;
}

/** The earlier work steps a review's fold may go to (sunna/queue#9), in layer order. */
export function earlierWorkSteps(layers: QueueActivity[][], act: string): QueueActivity[] {
  const at = layers.findIndex((layer) => layer.some((a) => a.act_id === act));
  if (at < 0) return [];
  return layers.slice(0, at).flat().filter((a) => WORK_TYPES.includes(a.type));
}

/** Each wait a fold moves (sunna/queue#8): its own waits become the source's, and what already waits on it waits on the source. */
export function foldMoves(e: TriageEntry, source: number, sourceWaits: QueueTaskWait[], waiting: QueueTaskWait[]): string[] {
  const step = e.attached?.act ?? `#${source}'s step`;
  const own = e.waits_on.map((w) =>
    sourceWaits.some((s) => s.number === w.number)
      ? `#${source} already waits on #${w.number}; ${step} won't be able to finish until that clears.`
      : `#${source} will wait on #${w.number} ${w.title}.`,
  );
  const theirs = waiting.filter((w) => w.number !== source).map((w) => `#${w.number} ${w.title} will wait on #${source} instead.`);
  return [...own, ...theirs];
}

/** A decided filing, in a line: what, by whom, when, and where it went. */
export function decidedLine(d: { what: string; by: string | null; at: string | null; batch: number | null; labels: string[] | null; source: number | null; note: string | null }, names: Names): string {
  const by = d.by ? ` by ${nameOf(names, d.by)}` : '';
  const at = d.at ? ` on ${d.at.slice(0, 10)}` : '';
  const into = d.what === 'accepted' && d.batch ? ` into batch ${d.batch}` : d.what === 'folded' && d.source ? ` into #${d.source}` : '';
  const labels = d.what === 'accepted' && d.labels?.length ? ` · ${d.labels.join(', ')}` : '';
  return `${d.what}${into}${by}${at}${labels}${d.note ? ` · ${d.note}` : ''}`;
}
