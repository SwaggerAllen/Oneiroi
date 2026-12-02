import { useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { saidOf } from '../settings/logic';

/** What an action did, or why it was refused, in a line; null before it says anything. */
export type Said = { text: string; refused: boolean } | null;

/**
 * One action at a time on a card (client#15): busy while it runs, then
 * what it did (or the server's refusal) in a line, and every key it
 * names read again, those given here and those given to the run.
 * `run` resolves to whether it went through. Settings' `useAct` and the
 * operator's `useOp` are this with their keys.
 */
export function useAction(...keys: unknown[][]) {
  const queries = useQueryClient();
  const [busy, setBusy] = useState(false);
  const [said, setSaid] = useState<Said>(null);
  const run = (work: () => Promise<string | void>, ...also: unknown[][]) => {
    setBusy(true);
    setSaid(null);
    return work()
      .then((text) => {
        setSaid(text ? { text, refused: false } : null);
        return true;
      })
      .catch((e: unknown) => {
        setSaid({ text: saidOf(e), refused: true });
        return false;
      })
      .finally(() => {
        setBusy(false);
        for (const queryKey of [...keys, ...also]) void queries.invalidateQueries({ queryKey });
      });
  };
  return { busy, said, run, clear: () => setSaid(null) };
}
