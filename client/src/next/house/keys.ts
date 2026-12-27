/** The query keys of the house (screen:next-house): one root, so one write reads every tab again. */
export const HOUSE = ['household'] as const;
export const SHELF = [...HOUSE, 'shelf'];
export const CONTRACT = [...HOUSE, 'contract'];
/** The sign-up sheet and the rounds (`/v1/household/turns`). */
export const TURNS = [...HOUSE, 'turns'];
export const CHECKINS = [...HOUSE, 'checkins'];
export const WORKING = [...HOUSE, 'working'];
export const ACTIVITY = [...HOUSE, 'activity'];
export const thread = (path: string) => [...HOUSE, 'thread', path];
/** Work's Chat's reads, under the house's root, so a thread written (ThreadWritten) reads them again. */
export const WORK_THREADS = [...HOUSE, 'work', 'threads'];
/** A task's sessions (client#43), under the house's root too. */
export const taskSessions = (task: number) => [...HOUSE, 'work', 'sessions', task];
/** The rounds running in a task's threads (seshat/turns#2): a thread written reads them again. */
export const taskRounds = (task: number) => [...HOUSE, 'work', 'rounds', task];


export function when(iso: string | null | undefined): string {
  if (!iso) return '';
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}
