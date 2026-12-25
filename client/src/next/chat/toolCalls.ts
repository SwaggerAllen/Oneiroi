import type { CSSProperties } from 'react';
import type { Message } from '../../api/types';

// The tool-call view's pieces that are not components (screen:next-chat,
// "Opening a call"; kumbukumbu#258).

/**
 * The two argument panels: side by side while there is room for two of
 * at least 280px, stacked on a phone. A grid that fits as many columns
 * as fit, so no media query is needed and no width can push it wide.
 */
export const PANELS_STYLE: CSSProperties = {
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(min(280px, 100%), 1fr))',
  gap: 10,
  minWidth: 0,
};

/**
 * Each role "tool" message's call number: its place among the tool
 * messages of its turn, in transcript order, from 1. Keyed by the
 * message's index in the list.
 */
export function callNumbers(messages: Pick<Message, 'role' | 'turn_ref'>[]): Map<number, number> {
  const seen = new Map<string, number>();
  const numbers = new Map<number, number>();
  messages.forEach((m, i) => {
    if (m.role !== 'tool') return;
    const n = (seen.get(m.turn_ref) ?? 0) + 1;
    seen.set(m.turn_ref, n);
    numbers.set(i, n);
  });
  return numbers;
}
