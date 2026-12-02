import { residentKey } from '../state/keys';

/** The query keys of mail (screen:next-mail): one root under the resident, so one write reads every part of it again. */
export const mailKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'mail', ...rest);
