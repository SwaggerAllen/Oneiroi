import { parsePlace, type Place } from './routes';

// Where a test is, by the window's address (client#30): a screen rendered
// alone sits under a router over the hash (`Routed`, `src/test-setup.tsx`).

/** Starts the test at an address (`#/r/lily/records`), before it renders. */
export const startAt = (hash: string) => window.history.replaceState(null, '', hash);

/** Where the address points now. */
export const here = (): Place | null => parsePlace(window.location.hash.replace(/^#/, ''));

/** Where inside the page or tab the address points now, '' at its top. */
export const pathHere = (): string => {
  const p = here();
  return p && 'path' in p ? p.path : '';
};
