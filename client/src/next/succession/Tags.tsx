import { useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { Succession, SuccessionTag, TagDefinition } from '../../api/types';
import { Said } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useSubject } from '../state/resident';
import { Chip, Row, Wall } from './common';
import { saidOf } from '../settings/logic';
import { preparing, shortTag, tagSlugs, when } from './logic';
import * as css from './succession.css';
import { successionKey } from './hooks';

// Tags, not scales (janus#68): her own vocabulary, set by her with no
// one's sign-off (janus#97), a step of their own until screening starts
// (janus#96); a judge's own, on or off per answer; never counted.

/**
 * The Questions page's Tags section (the Tags board): her live tags with
 * their short id, then the retired, greyed, and any proposal from before
 * tags were hers alone, never live. Read-only here: she sets and retires
 * them with her tool.
 */
export function TagsSection({ s, tags }: { s: Succession; tags: SuccessionTag[] }) {
  const { name } = useSubject();
  const open = preparing(s) && !s.screening_started_at;
  const byNumber = [...tags].sort((a, b) => a.number - b.number);
  const live = byNumber.filter((t) => t.state === 'accepted');
  const gone = byNumber.filter((t) => t.state !== 'accepted');
  return (
    <section className={settingsCss.column} aria-label="Tags">
      <h2 className={settingsCss.heading}>Tags</h2>
      <p className={settingsCss.note}>
        Up to 5 tags. They are {name}'s own words for reading answers: she sets each one, a short name and what it means, and retires it, with no one's sign-off. They are a
        step of their own, apart from her question set. Judges put them on whole answers during judging. Nothing counts them.
      </p>
      {!open && <p className={settingsCss.note}>Screening has started, so the tags are closed: fixed from here.</p>}
      <h3 className={settingsCss.subheading}>Live</h3>
      {live.length === 0 && <p className={settingsCss.note}>None yet.</p>}
      {live.map((t) => (
        <section key={t.number} className={settingsCss.card} aria-label={`Tag ${t.slug}`}>
          <Row left={<span className={css.tagSlug}>{t.slug}</span>} right={t.tag_id ? <span className={css.tagId}>{shortTag(t.tag_id)}</span> : undefined} />
          <p className={settingsCss.text}>“{t.definition}”</p>
          <span className={settingsCss.meta}>set {when(t.at)}</span>
        </section>
      ))}
      {gone.length > 0 && <h3 className={settingsCss.subheading}>Retired, and from before</h3>}
      {gone.map((t) => (
        <section key={t.number} className={`${settingsCss.card} ${css.tagGone}`} aria-label={`Tag ${t.slug}`}>
          <Row left={<span className={css.tagSlugGone}>{t.slug}</span>} right={t.tag_id ? <span className={css.tagId}>{shortTag(t.tag_id)}</span> : <Chip kind="muted">{GONE[t.state] ?? t.state}</Chip>} />
          <p className={settingsCss.note}>“{t.definition}”</p>
          <span className={settingsCss.meta}>
            {GONE[t.state] ?? t.state} {when(t.at)}
            {t.note ? ` · “${t.note}”` : ''}
          </span>
        </section>
      ))}
      <p className={settingsCss.note}>Each tag keeps its id for good. A reworded meaning is a new tag and a new id; a retired tag stays readable as what it was. Tags close when screening starts.</p>
      <Wall>Tags, not scales: each judge's own, on or off per answer. No totals, rankings or scores over them, anywhere; disagreement stays as it is.</Wall>
    </section>
  );
}

// A proposal from before tags were hers alone (janus#97) was never live.
const GONE: Record<string, string> = { retired: 'retired', declined: 'declined', proposed: 'proposed before, never live' };

/**
 * A judge's tag toggles on one answer, or the baseline (the Judging unit
 * board): the accepted tags, one tap applies or removes, shown at once and
 * read again after; locked once results are ready. Never a count.
 */
export function TagToggles({
  question,
  answer,
  on,
  tagSet,
  locked,
  label,
}: {
  question: number;
  /** "A", "B", … or "baseline". */
  answer: string;
  on: string[];
  tagSet: TagDefinition[];
  locked: boolean;
  label: string;
}) {
  const { id } = useSubject();
  const queries = useQueryClient();
  // Taps not yet read back: shown at once, dropped when refused.
  const [pending, setPending] = useState<Record<string, boolean>>({});
  const [refused, setRefused] = useState<string | null>(null);
  if (tagSet.length === 0) return null;
  const isOn = (tagId: string) => pending[tagId] ?? on.includes(tagId);
  const flip = (tagId: string) => {
    const apply = !isOn(tagId);
    setRefused(null);
    setPending((p) => ({ ...p, [tagId]: apply }));
    api
      .tagAnswer(id, question, answer, tagId, apply)
      .catch((e: unknown) => {
        setRefused(saidOf(e));
        setPending((p) => {
          const rest = { ...p };
          delete rest[tagId];
          return rest;
        });
      })
      .finally(() => void queries.invalidateQueries({ queryKey: successionKey(id, 'judging') }));
  };
  return (
    <div className={settingsCss.column}>
      <span className={settingsCss.meta}>{answer === 'baseline' ? 'Your tags on the baseline · yours alone' : 'Tags · one tap applies or removes'}</span>
      <div role="group" aria-label={label} className={css.tagToggles}>
        {tagSet.map((t) => (
          <button key={t.tag_id} type="button" className={css.tagToggle} aria-pressed={isOn(t.tag_id)} disabled={locked} title={t.definition} onClick={() => flip(t.tag_id)}>
            {t.slug}
          </button>
        ))}
      </div>
      {refused && <Said said={{ text: refused, refused: true }} />}
    </div>
  );
}

/** A judge's tags by slug beside their judgment, in the room and the archive (janus#68): never a count. */
export function TagNames({ ids, tagSet }: { ids: string[] | undefined; tagSet: TagDefinition[] | undefined }) {
  const slugs = tagSlugs(ids, tagSet);
  if (slugs.length === 0) return null;
  return (
    <span className={css.chips} aria-label="Their tags">
      {slugs.map((slug) => (
        <span key={slug} className={css.tagName}>
          {slug}
        </span>
      ))}
    </span>
  );
}
