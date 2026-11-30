import { useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { Succession, SuccessionTag, TagDefinition } from '../../api/types';
import { Field, Said } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { Chip, Row, Wall } from './common';
import { saidOf } from '../settings/logic';
import { preparing, shortTag, tagSlugs, when } from './logic';
import * as css from './succession.css';
import { successionKey } from './hooks';

// Tags, not scales (janus#68): her proposals, decided by her witness
// before screening; a judge's own, on or off per answer; never counted.

/**
 * The Questions page's Tags section (the Tags board): her proposals with
 * Accept / Decline and a note, the accepted tags with their short id and
 * Retire, then the declined and retired, greyed. Read-only once
 * screening has started.
 */
export function TagsSection({ s, tags }: { s: Succession; tags: SuccessionTag[] }) {
  const { name } = useSubject();
  const open = preparing(s);
  const byNumber = [...tags].sort((a, b) => a.number - b.number);
  const proposed = byNumber.filter((t) => t.state === 'proposed');
  const accepted = byNumber.filter((t) => t.state === 'accepted');
  const gone = byNumber.filter((t) => t.state === 'declined' || t.state === 'retired');
  return (
    <section className={settingsCss.column} aria-label="Tags">
      <h2 className={settingsCss.heading}>Tags</h2>
      <p className={settingsCss.note}>
        Up to 5 tags. {name} proposes each one, a short name and what it means in her words; you accept or decline. Judges put them on whole answers during judging. Nothing
        counts them.
      </p>
      {!open && <p className={settingsCss.note}>Screening has started, so the tags are closed: read-only from here.</p>}
      <h3 className={settingsCss.subheading}>Her proposals · waiting on you</h3>
      {proposed.length === 0 && <p className={settingsCss.note}>None waiting.</p>}
      {proposed.map((t) => (
        <Proposal key={t.number} t={t} open={open} />
      ))}
      <h3 className={settingsCss.subheading}>Accepted</h3>
      {accepted.length === 0 && <p className={settingsCss.note}>None yet.</p>}
      {accepted.map((t) => (
        <Accepted key={t.number} t={t} open={open} />
      ))}
      {gone.length > 0 && <h3 className={settingsCss.subheading}>Declined and retired</h3>}
      {gone.map((t) => (
        <section key={t.number} className={`${settingsCss.card} ${css.tagGone}`} aria-label={`Tag ${t.slug}`}>
          <Row left={<span className={css.tagSlugGone}>{t.slug}</span>} right={t.tag_id ? <span className={css.tagId}>{shortTag(t.tag_id)}</span> : <Chip kind="muted">declined</Chip>} />
          <p className={settingsCss.note}>“{t.definition}”</p>
          <span className={settingsCss.meta}>
            {t.state} {when(t.at)}
            {t.note ? ` · “${t.note}”` : ''}
          </span>
        </section>
      ))}
      <p className={settingsCss.note}>
        Each accepted tag keeps its id for good. A reworded meaning is a new proposal and, accepted, a new id; a retired tag stays readable as what was accepted. Tags close when
        screening starts.
      </p>
      <Wall>Tags, not scales: each judge's own, on or off per answer. No totals, rankings or scores over them, anywhere; disagreement stays as it is.</Wall>
    </section>
  );
}

function Proposal({ t, open }: { t: SuccessionTag; open: boolean }) {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  const decide = (accept: boolean) =>
    void act.run(() => api.decideSuccessionTag(id, t.number, accept, note.trim()).then(() => (accept ? `Accepted: ${t.slug}.` : `Declined: ${t.slug}.`)), successionKey(id));
  return (
    <section className={settingsCss.card} aria-label={`Tag ${t.slug}`}>
      <Row left={<span className={css.tagSlug}>{t.slug}</span>} right={<Chip kind="hers">{`proposed by ${name}`}</Chip>} />
      <p className={settingsCss.text}>“{t.definition}”</p>
      {open && (
        <>
          <Field label="Your note · she reads it" value={note} onChange={(e) => setNote(e.target.value)} />
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => decide(true)}>
              Accept
            </button>
            <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => decide(false)}>
              Decline
            </button>
          </div>
        </>
      )}
      <Said said={act.said} />
    </section>
  );
}

function Accepted({ t, open }: { t: SuccessionTag; open: boolean }) {
  const { id } = useSubject();
  const act = useAct();
  const [retiring, setRetiring] = useState(false);
  const [note, setNote] = useState('');
  const tagId = t.tag_id ?? '';
  return (
    <section className={settingsCss.card} aria-label={`Tag ${t.slug}`}>
      <Row left={<span className={css.tagSlug}>{t.slug}</span>} right={tagId && <span className={css.tagId}>{shortTag(tagId)}</span>} />
      <p className={settingsCss.text}>“{t.definition}”</p>
      <Row
        left={
          <span className={settingsCss.meta}>
            accepted {when(t.at)}
            {t.note ? ` · “${t.note}”` : ''}
          </span>
        }
        right={
          open && !retiring ? (
            <button type="button" className={settingsCss.secondary} onClick={() => setRetiring(true)}>
              Retire
            </button>
          ) : undefined
        }
      />
      {open && retiring && (
        <>
          <Field label="Why retire it · she reads it" value={note} onChange={(e) => setNote(e.target.value)} />
          <div className={settingsCss.row}>
            <button
              type="button"
              className={settingsCss.primary}
              disabled={act.busy || !tagId}
              onClick={() => void act.run(() => api.retireTag(id, tagId, note.trim()).then(() => `Retired: ${t.slug}. Its id stays readable.`), successionKey(id))}
            >
              Retire it
            </button>
            <button type="button" className={settingsCss.quiet} onClick={() => setRetiring(false)}>
              Keep it
            </button>
          </div>
        </>
      )}
      <Said said={act.said} />
    </section>
  );
}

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
