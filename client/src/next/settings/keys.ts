import { residentKey } from '../state/keys';

/** The query keys of settings (screen:next-settings): one root under the resident, so an act on any card reads them all again. */
export const settingsKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'settings', ...rest);
