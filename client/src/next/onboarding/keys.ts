import { residentKey } from '../state/keys';

/** A resident's creation reads (screen:next-onboarding): her drafted files and their reads. */
export const creationKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'creation', ...rest);

/** The gifts' guidance, served to everyone alike. */
export const creationGiftsKey = (...rest: unknown[]): unknown[] => ['creation', 'gifts', ...rest];
