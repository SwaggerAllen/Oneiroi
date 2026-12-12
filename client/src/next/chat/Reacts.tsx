import type { ReactNode } from 'react';
import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import * as css from './reacts.css';
import { chatKey } from './keys';
import { soulKey } from '../soul/keys';
import { useAction } from '../state/useAction';
import { GlyphPicker } from './GlyphPicker';
import { gloss, recentsKey, useRecentGlyphs } from './useReacts';

export type React = { turn_ref: string | null; emoji: string; by: 'witness' | 'resident' };

/**
 * The reacts on one message, and on hers the menu to add his
 * (kumbukumbu#56, #167): a free-text field beside his own recent distinct
 * glyphs, with the vocabulary the two of them keep (REACTIONS.md) as
 * favourites. A gloss is labelled as theirs ("between you two"); a glyph
 * the vocabulary lacks shows bare. A react wakes nobody.
 */
export function Reacts({
  residentId,
  sessionKey,
  turnRef,
  reacts,
  canReact,
  residentName,
  extra,
}: {
  residentId: string;
  sessionKey: string;
  turnRef: string;
  reacts: React[];
  canReact: boolean;
  residentName: string;
  /** More of the message's own actions, beside the react button. */
  extra?: ReactNode;
}) {
  const vocabulary = useQuery({
    queryKey: soulKey(residentId, 'reacts-vocabulary'),
    queryFn: () => api.reactVocabulary(residentId),
    staleTime: 10 * 60_000,
  });
  const recents = useRecentGlyphs(residentId, canReact);
  const add = useAction(chatKey(residentId, 'reacts', sessionKey), recentsKey(residentId));
  const meaning = new Map((vocabulary.data ?? []).map((v) => [v.emoji, v.meaning]));

  return (
    <div className={css.row}>
      {reacts.map((r, i) => {
        const m = meaning.get(r.emoji);
        return (
          <span key={`${r.emoji}-${i}`} className={r.by === 'witness' ? css.mine : css.hers} title={m ? gloss(m) : undefined}>
            {r.emoji} {r.by === 'witness' ? 'you' : residentName}
            {m ? ` · ${gloss(m)}` : ''}
          </span>
        );
      })}
      {canReact && (
        <GlyphPicker
          label="React"
          recents={recents}
          favourites={vocabulary.data ?? []}
          busy={add.busy}
          said={add.said}
          onOpen={add.clear}
          send={(emoji) => add.run(() => api.react(residentId, { kind: 'message', session_key: sessionKey, turn_ref: turnRef }, emoji).then(() => undefined))}
        />
      )}
      {extra}
    </div>
  );
}
