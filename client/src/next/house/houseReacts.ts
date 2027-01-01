import type { HousePost, HouseReact } from '../../api/client';
import { HOUSE } from './keys';

// A house thread's reacts (seshat#160, #161), as its posts show them.

/** Your own recent distinct glyphs in the house (seshat#161). */
export const HOUSE_RECENTS = [...HOUSE, 'reacts', 'recent'];

/** Which post a react is on: the trunk, or a reply by its number. */
export type PostRef = 'trunk' | number;

/** A reply's number in its thread, the `<n>` of `thread/<id>/<n>`; null when its entry holds none. */
export function replyNumber(r: HousePost): number | null {
  const n = Number(r.meta.reply);
  return Number.isInteger(n) && n > 0 ? n : null;
}

/** A house thread's reacts on one post, oldest first. */
export const reactsOn = (reacts: HouseReact[] | undefined, post: PostRef) => (reacts ?? []).filter((r) => r.post === post);

/** One pill a glyph, its senders' names in the order they reacted. */
export function byGlyph(reacts: HouseReact[]): { glyph: string; names: string[] }[] {
  const groups = new Map<string, string[]>();
  for (const r of [...reacts].sort((a, b) => a.number - b.number)) {
    const names = groups.get(r.glyph) ?? [];
    if (!names.includes(r.by)) names.push(r.by);
    groups.set(r.glyph, names);
  }
  return [...groups].map(([glyph, names]) => ({ glyph, names }));
}
