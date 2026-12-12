import { useQuery } from '@tanstack/react-query';
import { api, type ReactRow } from '../../api/client';
import type { React } from './Reacts';
import { chatKey } from './keys';

/** Every react in a session, by the message it is on (kumbukumbu#56). */
export function useReacts(residentId: string, key: string | null) {
  const list = useQuery({
    queryKey: chatKey(residentId, 'reacts', key),
    queryFn: () => api.reacts(residentId, key as string),
    enabled: key !== null,
  });
  const byTurn = new Map<string, React[]>();
  for (const r of list.data ?? []) {
    if (!r.turn_ref) continue;
    byTurn.set(r.turn_ref, [...(byTurn.get(r.turn_ref) ?? []), r]);
  }
  return byTurn;
}

/**
 * A gloss, labelled as the vocabulary between the two of them
 * (brain#189): it is what this glyph means between this witness and this
 * resident, never what the glyph means.
 */
export const gloss = (meaning: string) => `between you two: ${meaning}`;

/** How many of the sender's own recent glyphs the React menu offers. */
export const RECENTS = 8;

/**
 * The sender's own recent distinct glyphs (brain#189): his reacts alone,
 * newest first by number, each glyph once, at most eight.
 */
export function recentGlyphs(rows: Pick<ReactRow, 'number' | 'emoji' | 'by'>[]): string[] {
  const seen = new Set<string>();
  for (const r of [...rows].filter((r) => r.by === 'witness').sort((a, b) => b.number - a.number)) {
    if (seen.size >= RECENTS) break;
    seen.add(r.emoji);
  }
  return [...seen];
}

/** The recents' query key: read again with a react's, under the chat's. */
export const recentsKey = (residentId: string) => chatKey(residentId, 'reacts-recent');

/** The witness's recent distinct glyphs with her, read when the menu is to show. */
export function useRecentGlyphs(residentId: string, enabled: boolean) {
  const all = useQuery({ queryKey: recentsKey(residentId), queryFn: () => api.allReacts(residentId), enabled });
  return recentGlyphs(all.data ?? []);
}
