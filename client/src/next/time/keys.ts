import { residentKey } from '../state/keys';

/** The query keys of the time tab (screen:next-time): one root under the resident, so one write reads every part of it again. */
export const timeKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'time', ...rest);
