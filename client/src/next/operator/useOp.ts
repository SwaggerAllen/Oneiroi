import { useAction } from '../state/useAction';

export type { Said } from '../state/useAction';

/**
 * One operator action at a time on a card: `useAction` with no key of
 * its own, each run naming the reads it touches.
 */
export function useOp() {
  return useAction();
}
