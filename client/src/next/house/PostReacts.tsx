import { useQuery } from '@tanstack/react-query';
import { api, type HouseReact } from '../../api/client';
import { GlyphPicker } from '../chat/GlyphPicker';
import * as css from '../chat/reacts.css';
import { useAction } from '../state/useAction';
import { HOUSE } from './keys';
import { byGlyph, HOUSE_RECENTS, type PostRef } from './houseReacts';

/**
 * The reacts on a house thread's post (seshat#160), each by its glyph and
 * its senders, with no gloss: the house keeps no vocabulary. On a post
 * not your own in a house thread, a react control: a free-text field
 * beside your own recent distinct glyphs (seshat#161), and nothing else.
 * A react reads the thread again and nothing more: it moves no unread
 * count, adds no reply and never brings its thread down the list.
 */
export function PostReacts({ thread, post, reacts, canReact }: { thread: string; post: PostRef; reacts: HouseReact[]; canReact: boolean }) {
  const recents = useQuery({ queryKey: HOUSE_RECENTS, queryFn: api.householdReactsRecent, enabled: canReact });
  const add = useAction([...HOUSE, 'thread', thread], HOUSE_RECENTS);
  const groups = byGlyph(reacts);
  if (groups.length === 0 && !canReact) return null;
  return (
    <div className={css.row}>
      {groups.map((g) => (
        <span key={g.glyph} className={css.house}>
          {g.glyph} {g.names.join(', ')}
        </span>
      ))}
      {canReact && (
        <GlyphPicker
          label="React to this post"
          recents={recents.data?.glyphs ?? []}
          busy={add.busy}
          said={add.said}
          onOpen={add.clear}
          send={(glyph) => add.run(() => api.householdReact(thread, post, glyph).then(() => undefined))}
        />
      )}
    </div>
  );
}
