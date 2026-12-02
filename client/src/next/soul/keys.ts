import { residentKey } from '../state/keys';

/** The query keys of the soul tab (screen:next-soul): one root under the resident, so one write reads every part of it again. */
export const soulKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'soul', ...rest);
