import { residentKey } from '../state/keys';

/** The query keys of the records tab (screen:next-records): one root under the resident, so one write reads every part of it again. */
export const recordsKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'records', ...rest);

/** Her memory's reads (bookmarks, the index, a bookmark's span), which the records tab shows. */
export const memoryKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'memory', ...rest);

/** Memory reports (seshat#134 to #141): the list, a filing read back, a record's annotations; the `memory-reports` stream reads them again. */
export const memoryReportsKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'memory-reports', ...rest);
