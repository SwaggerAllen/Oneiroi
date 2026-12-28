import type { QueueSpec } from '../../api/types';
import { HOUSE } from './keys';

/** Under the queue's key, so the queue notice a schedule's write sends reads it again (pushed, never polled). */
export const SCHEDULES = [...HOUSE, 'queue', 'schedules'];
export const OVERVIEW = [...HOUSE, 'queue'];

/** The sheet's standing line (sunna/checkins#3): a task lasts until the next occurrence. */
export const ENDS_LINE = 'Each task ends when the next one opens: on a daily schedule, work still unfinished then is dropped with its task.';

/** A template's roles left open, for the schedule to fill (sunna/queue#36): a step with a role and no member named, other than each resident. */
export function openRoles(layers: QueueSpec[][]): string[] {
  return [...new Set(layers.flat().flatMap((s) => (!s.assignee && s.role && s.role !== 'unknown' && s.role !== 'each-resident' ? [s.role] : [])))];
}

/** Whether a template draws an influencer pass, for the advice about midnight (xenia#30). */
export const drawsPass = (layers: QueueSpec[][]) => layers.flat().some((s) => (s.plugin ?? '').startsWith('influencer.pass'));

