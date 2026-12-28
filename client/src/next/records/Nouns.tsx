import { useMutation, useQuery } from '@tanstack/react-query';
import { api, type EventPage, type NounDocument } from '../../api/client';
import { ScrollArea } from '../shell/ScrollArea';
import { BackBar } from './BackBar';
import { recordsKey } from './keys';
import * as css from './records.css';

type Props = { residentId: string; target: string; onOpen: (path: string) => void; onBack: () => void };

export function Nouns({ residentId, target, onOpen, onBack }: Props) {
  const query = useQuery({ queryKey: recordsKey(residentId, 'nouns'), queryFn: () => api.nouns(residentId), gcTime: 0 });
  const decide = useMutation({
    mutationFn: ({ kind, agree }: { kind: string; agree: boolean }) => api.decideNounKind(residentId, kind, agree),
    onSuccess: () => query.refetch(),
  });
  const docs = query.data?.documents ?? [];
  const ref = target.split(/[@#]/)[0];
  const doc = docs.find(d => d.sides.includes(ref) || d.history.some(o => o.id === ref || o.portrait === ref || o.portrait === ref + '.md'));
  const open = (id: string) => onOpen('cite/' + id);
  return <ScrollArea label="Noun documents">
    <div className={css.viewer}>
      <BackBar onBack={onBack} />
      {query.isPending ? <p>Reading…</p> : query.isError ? <p>Unable to read these documents.</p> : target ?
        doc ? <NounPage doc={doc} docs={docs} open={open} /> : <p>No such noun.</p> :
        <>
          <h1 className={css.title}>Noun documents</h1>
          {query.data.proposals.map(kind => <section key={kind} className={css.card}>
            <h2 className={css.cardHeading}>Proposed kind · {kind}</h2>
            {[true, false].map(agree => <button key={String(agree)} disabled={decide.isPending} className={css.quiet} onClick={() => decide.mutate({ kind, agree })}>{agree ? 'Approve' : 'Decline'}</button>)}
          </section>)}
          {decide.isError && <p>The decision could not be recorded.</p>}
          {docs.length === 0 && <p>No noun documents yet.</p>}
          {docs.map(d => <button type="button" className={css.folder} key={d.noun} onClick={() => open(d.noun)}>{d.name} · {d.kind}{d.retired && ' · retired'}</button>)}
        </>}
    </div>
  </ScrollArea>;
}

export function NounPage({ doc, docs, open }: { doc: NounDocument; docs: NounDocument[]; open: (id: string) => void }) {
  const link = (id: string) => <button key={id} className={css.quiet} onClick={() => open(id)}>{docs.find(d => d.sides.includes(id))?.name ?? id}</button>;
  return <>
    <div className={css.meta}>{doc.kind} · {doc.retired ? 'retired' : doc.full ? 'full document' : 'placeholder'}</div>
    <h1 className={css.title}>{doc.name}</h1>
    {doc.aliases.map(a => <p key={a.id}>Also known as {a.text} · {a.observed} · {a.source}</p>)}
    {doc.event_page && <EventSection page={doc.event_page} />}
    {doc.summary && <section className={css.card}><h2 className={css.cardHeading}>Her current reading</h2><p>{doc.summary.text}</p>{doc.summary.cites?.map(link)}</section>}
    {doc.observations.map(o => <article className={css.card} key={o.id} id={o.id}>
      <div className={css.meta}>{o.observed} · {o.actor}{o.inference && ' · inference'}{o.superseded_by && ' · superseded'}{(o.disagrees || o.disagreement) && ' · disagreement'}</div>
      <p>{o.text}</p>
      <div className={css.note}>Recorded {o.recorded} · {o.source}</div>
      {o.links?.map(link)}
    </article>)}
    {doc.backlinks.map(b => <div key={b.observation}>Cited by {link(b.noun)}</div>)}
    <h2 className={css.cardHeading}>{doc.history_label}</h2>
    {doc.history.map(e => <p key={e.id}>{e.recorded} · {e.actor} · {e.op.replaceAll('_', ' ')} {e.reason} {e.state}</p>)}
  </>;
}

const FORMS = { one_off: 'one-off', recurring: 'recurring', irregular: 'irregular' } as const;

// An event's time or pattern in plain words with each version's validity,
// and its occurrences with their derived time, status and what was said
// about each in before, during and after order (screen:next-records).
// Read only: no control here writes an event.
export function EventSection({ page }: { page: EventPage }) {
  return <section className={css.card} aria-label="Event">
    <h2 className={css.cardHeading}>{page.form ? FORMS[page.form] : 'event'} · {page.zone}{page.quiet && ' · notice quieted'}</h2>
    {page.versions.map(v => <p key={v.id}>{v.words} · {v.never_in_force ? 'never in force: ended before it took force' : `from ${v.from ?? 'unknown'}${v.to ? ` to ${v.to}` : ''}`}{v.superseded_by && ' · corrected'}{v.proposed && ' · proposed'}{v.inference && ' · inference'}</p>)}
    {page.times.map(t => <p key={t.id}>{t.words}{t.superseded_by && ' · corrected'}{t.proposed && ' · proposed'}{t.inference && ' · inference'}</p>)}
    {page.occurrences.map(o => <article key={o.citation} id={o.citation} className={css.card}>
      <div className={css.meta}>{o.time} · {o.due}{o.moved_from && ` · moved from ${o.moved_from}`}{o.joined && ' · joined'}{o.retired && ' · retired'}</div>
      {o.observations.map(x => <p key={x.id}>{x.position} · {x.text}{x.how === 'placed' && ' · placed'}{x.set && ' · one of several'}</p>)}
    </article>)}
  </section>;
}
