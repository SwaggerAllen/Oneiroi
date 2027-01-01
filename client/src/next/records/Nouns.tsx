import { CopyCitation } from '../shell/CopyCitation';
import { useState } from 'react';
import { WithCite } from '../shell/picker/CitePlus';
import { useMutation, useQuery } from '@tanstack/react-query';
import { api, type EventPage, type GoalsEntry, type GoalsState, type NounDocument, type NounPart, type NounStatementAct } from '../../api/client';
import { ScrollArea } from '../shell/ScrollArea';
import { declaredDomains } from '../chat/domains';
import { soulKey } from '../soul/keys';
import { BackBar } from './BackBar';
import { recordsKey } from './keys';
import * as css from './records.css';

// The noun book's keys include the part kind. A merged name can be
// the other noun's first observation, even in the list of aliases.
function CopyPart({ id, header }: { id: string; header?: boolean }) {
  const [kind, target, extra] = id.split('/');
  if (!['noun', 'alias', 'observation', 'statement', 'candidate'].includes(kind)) return null;
  return <CopyCitation kind={kind} target={extra === undefined ? target : null} header={header} />;
}

// A placement's reason is its record (the words, the source time, the
// version, kumbukumbu/memory#16): the history shows its words.
const reasonText = (r: NounPart['reason']) => (typeof r === 'string' ? r : r?.words);
// An attachment naming no occurrence is her detach: the event as a whole
// (kumbukumbu/memory#16).
const opText = (e: NounPart) => (e.op === 'attach' && e.occurrences?.length === 0 ? 'detach' : e.op.replaceAll('_', ' '));

type Props = { residentId: string; target: string; onOpen: (path: string) => void; onBack: () => void };
// An act; a form keeps his words until what it returns settles without a refusal.
type Act = (act: NounStatementAct) => Promise<unknown> | void;
// Runs the act, then clears the form only when it succeeded: a refusal leaves his words in place.
const keep = (sent: Promise<unknown> | void, clear: () => void) => { Promise.resolve(sent).then(clear, () => undefined); };

const PARTS: Record<string, string> = { what: 'What it is', why: 'Why it matters', done: 'Done looks like', status: 'Status' };
const STATUSES = ['open', 'met', 'set_aside', 'replaced'];
const COMMON = 'common_room';
const his = (kind: string) => kind === 'goal' || kind === 'project';
// Each part's domain, as its labels carry it (kumbukumbu/memory#9).
const domainOf = (p: NounPart) => {
  const names = (p.labels ?? []).map(l => l.domain ?? (l.kind === 'common_room' ? 'common room' : l.kind ?? '')).filter(Boolean);
  return names.length ? names.join(', ') : 'common room';
};

/** The declared domains that are his, the viewing witness's own life: another person's the server refuses him. */
function hisDomains(agreement: { persons?: { witness: string | null }; domains?: { person: string; domain: string }[] } | undefined): string[] {
  const witness = agreement?.persons?.witness;
  return witness ? declaredDomains(agreement.domains?.filter(d => d.person === witness), null) : [];
}

export function Nouns({ residentId, target, onOpen, onBack }: Props) {
  const query = useQuery({ queryKey: recordsKey(residentId, 'nouns'), queryFn: () => api.nouns(residentId), gcTime: 0 });
  const decide = useMutation({
    mutationFn: ({ kind, agree }: { kind: string; agree: boolean }) => api.decideNounKind(residentId, kind, agree),
    onSuccess: () => query.refetch(),
  });
  const write = useMutation({ mutationFn: (act: NounStatementAct) => api.nounStatement(residentId, act), onSuccess: () => query.refetch() });
  // His declared domains, the only ones a domain choice offers beside the common room (agathos-daimon#53):
  // the server checks a domain against his own life unless a person is sent.
  const agreement = useQuery({ queryKey: soulKey(residentId, 'agreement'), queryFn: () => api.agreement(residentId) });
  const domains = hisDomains(agreement.data);
  // The refusal shows above the page; a button that drops the promise leaves no unhandled rejection.
  const act: Act = a => { const sent = write.mutateAsync(a); sent.catch(() => undefined); return sent; };
  const docs = query.data?.documents ?? [];
  const ref = target.split(/[@#]/)[0];
  const doc = docs.find(d => d.sides.includes(ref) || d.history.some(o => o.id === ref || o.portrait === ref || o.portrait === ref + '.md'));
  const open = (id: string) => onOpen('cite/' + id);
  const refused = write.isError && <p role="alert">{write.error instanceof Error ? write.error.message : 'That was refused.'}</p>;
  return <ScrollArea label="Noun documents">
    <div className={css.viewer}>
      <BackBar onBack={onBack} />
      {query.isPending ? <p>Reading…</p> : query.isError ? <p>Unable to read these documents.</p> : target ?
        doc ? <>{refused}<NounPage doc={doc} docs={docs} open={open} act={act} busy={write.isPending} domains={domains} /></> : <p>No such noun.</p> :
        <>
          <h1 className={css.title}>Noun documents</h1>
          {query.data.proposals.map(kind => <section key={kind} className={css.card}>
            <h2 className={css.cardHeading}>Proposed kind · {kind}</h2>
            {[true, false].map(agree => <button key={String(agree)} disabled={decide.isPending} className={css.quiet} onClick={() => decide.mutate({ kind, agree })}>{agree ? 'Approve' : 'Decline'}</button>)}
          </section>)}
          {decide.isError && <p>The decision could not be recorded.</p>}
          {refused}
          {query.data.goals && <GoalsList goals={query.data.goals} docs={docs} act={act} busy={write.isPending} domains={domains} />}
          {docs.length === 0 && <p>No noun documents yet.</p>}
          {docs.map(d => <div key={d.noun} className={css.tools}>
            <button type="button" className={css.folder} onClick={() => open(d.noun)}>{d.name} · {d.kind}{d.retired && ' · retired'}</button>
            <CopyPart id={d.noun} />
          </div>)}
        </>}
    </div>
  </ScrollArea>;
}

// His GOALS.md list and framing (agathos-daimon#78): the order he keeps, the
// goals and projects on it, and the lines a migration offered him.
export function GoalsList({ goals, docs, act, busy, domains = [] }: { goals: GoalsState; docs: NounDocument[]; act: Act; busy: boolean; domains?: string[] }) {
  const entries = goals.list;
  const name = (e: GoalsEntry) => e.noun ? docs.find(d => d.sides.includes(e.noun ?? ''))?.name ?? e.name ?? e.noun : 'Framing';
  const move = (i: number, by: number) => {
    const next = [...entries];
    const [e] = next.splice(i, 1);
    next.splice(i + by, 0, e);
    act({ op: 'list', entries: next });
  };
  const listed = new Set(entries.map(e => e.noun));
  // Every line of hers waiting for him, framing and goal or project alike.
  const offered: { part: NounPart; noun?: string; on?: string }[] = [
    ...goals.framing.filter(f => f.offer && f.state === 'offered').map(part => ({ part })),
    ...docs.flatMap(d => (d.offers ?? []).filter(o => o.state === 'offered').map(part => ({ part, noun: d.noun, on: d.name }))),
  ];
  const current = (e: GoalsEntry) => goals.framing.find(f => f.statement === e.framing && f.state === 'current');
  // A framing part he withdrew: no version current, none on offer.
  const withdrawn = (e: GoalsEntry) => !!e.framing && !goals.framing.some(f => f.statement === e.framing && (f.state === 'current' || f.state === 'offered'));
  return <section className={css.card}>
    <h2 className={css.cardHeading}>Your GOALS.md list{goals.cut_over ? '' : ' · not cut over yet'}</h2>
    {entries.map((e, i) => <div key={(e.noun ?? e.framing ?? '') + i}>
      {name(e)}{withdrawn(e) && ' · withdrawn'}
      {e.noun && <CopyPart id={e.noun} />}
      <button className={css.quiet} disabled={busy || i === 0} onClick={() => move(i, -1)}>Up</button>
      <button className={css.quiet} disabled={busy || i === entries.length - 1} onClick={() => move(i, 1)}>Down</button>
      {(e.noun || withdrawn(e)) && <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'list', entries: entries.filter((_, j) => j !== i) })}>Take off the list</button>}
      {e.framing && (() => { const f = current(e); return f && <Framing part={f} act={act} busy={busy} />; })()}
    </div>)}
    <Words cite label="Write framing" busy={busy} onSave={text => act({ op: 'framing', text })} />
    {docs.filter(d => his(d.kind) && (d.statement ?? []).length > 0 && !d.sides.some(s => listed.has(s))).map(d =>
      <button key={d.noun} className={css.quiet} disabled={busy} onClick={() => act({ op: 'list', entries: [...entries, { noun: d.noun }] })}>Add {d.name}</button>)}
    <Start act={act} busy={busy} domains={domains} />
    {offered.length > 0 && <h3 className={css.cardHeading}>Lines she wrote, offered to you</h3>}
    {offered.map(o => <Offer key={o.part.id} part={o.part} noun={o.noun} on={o.on} act={act} busy={busy} />)}
  </section>;
}

// His framing text (agathos-daimon#78): his to change, withdraw and set the domain of,
// its domain shown from the labels his narrowing left it (kumbukumbu/memory#9).
function Framing({ part, act, busy }: { part: NounPart; act: Act; busy: boolean }) {
  return <article id={part.id}>
    <div className={css.meta}>Framing · his · {domainOf(part)}</div>
    <p>{part.text}</p>
    <Words cite label="Change" initial={part.text} busy={busy} onSave={text => act({ op: 'framing', text, revises: part.statement ?? part.id })} />
    <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'withdraw', part: part.id })}>Withdraw</button>
    <Words label="Set its domain" busy={busy} onSave={domain => act({ op: 'domain', part: part.id, domain: domain.trim() })} />
  </article>;
}

// A goal or project he starts himself (kumbukumbu/memory#7): a name, its kind, a first part,
// and the domain both go to, shown and preset to the common room (kumbukumbu/memory#9).
function Start({ act, busy, domains }: { act: Act; busy: boolean; domains: string[] }) {
  const [name, setName] = useState<string | null>(null);
  const [domain, setDomain] = useState(COMMON);
  const [kind, setKind] = useState('goal');
  const [part, setPart] = useState('what');
  const [text, setText] = useState('');
  if (name === null) return <button className={css.quiet} disabled={busy} onClick={() => setName('')}>Start a goal or project</button>;
  return <form onSubmit={e => { e.preventDefault(); keep(act({ op: 'create', name: name.trim(), kind, part, text, domain }), () => { setName(null); setText(''); setDomain(COMMON); }); }}>
    <input aria-label="Name" value={name} onChange={e => setName(e.target.value)} />
    <select aria-label="Kind" value={kind} onChange={e => setKind(e.target.value)}><option value="goal">goal</option><option value="project">project</option></select>
    <select aria-label="First part" value={part} onChange={e => setPart(e.target.value)}>{Object.entries(PARTS).filter(([k]) => k !== 'status').map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>
    <WithCite value={text} onChange={setText}><textarea aria-label="Its words" value={text} onChange={e => setText(e.target.value)} /></WithCite>
    <DomainChoice label="Its domain, name and first part" value={domain} onChange={setDomain} domains={domains} />
    <button type="submit" className={css.quiet} disabled={busy || name.trim() === '' || text.trim() === ''}>Start</button>
    <button type="button" className={css.quiet} onClick={() => setName(null)}>Cancel</button>
  </form>;
}

function Offer({ part, noun, on, act, busy }: { part: NounPart; noun?: string; on?: string; act: Act; busy: boolean }) {
  return <article className={css.card} id={part.id}>
    <div className={css.meta}>Written by her · offered to you{on && ` · on ${on}`} · {part.state} · {domainOf(part)}</div>
    <p>{part.text}</p>
    {part.state === 'offered' && <>
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'adopt', noun, part: part.id })}>Adopt as yours</button>
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'decline_offer', noun, part: part.id })}>Decline</button>
    </>}
  </article>;
}

// A rewrite of a quoted candidate starts preset to the candidate's own domain, with its
// person where the label has one, and he sees it before he saves (kumbukumbu/memory#9).
function Rewrite({ candidate, noun, act, busy, domains }: { candidate: NounPart; noun: string; act: Act; busy: boolean; domains: string[] }) {
  const own = (candidate.labels ?? []).find(l => l.domain);
  const [text, setText] = useState<string | null>(null);
  const [domain, setDomain] = useState(own?.domain ?? COMMON);
  if (text === null) return <button className={css.quiet} disabled={busy} onClick={() => setText(candidate.text ?? '')}>Rewrite</button>;
  const send = () => act({ op: 'rewrite', noun, part: candidate.id, text, statement_part: 'what', domain, ...(own?.person && domain === own.domain ? { person: own.person } : {}) });
  return <form onSubmit={e => { e.preventDefault(); keep(send(), () => setText(null)); }}>
    <WithCite value={text} onChange={setText}><textarea aria-label="Rewrite" value={text} onChange={e => setText(e.target.value)} /></WithCite>
    <DomainChoice label="Its domain" value={domain} onChange={setDomain} domains={own?.domain && !domains.includes(own.domain) ? [own.domain, ...domains] : domains} />
    <button type="submit" className={css.quiet} disabled={busy || text.trim() === ''}>Save</button>
    <button type="button" className={css.quiet} onClick={() => setText(null)}>Cancel</button>
  </form>;
}

// Where new words of his go: the common room or one of his declared domains, shown before he saves.
function DomainChoice({ label, value, onChange, domains }: { label: string; value: string; onChange: (domain: string) => void; domains: string[] }) {
  return <label>{label} <select aria-label={label} value={value} onChange={e => onChange(e.target.value)}>
    <option value={COMMON}>the common room</option>
    {domains.filter(d => d !== COMMON).map(d => <option key={d} value={d}>{d}</option>)}
  </select></label>;
}

// His words stay in the box until the act succeeds; a refusal leaves them to correct.
// `cite` puts the citation picker's "+" beside his prose (client#47); a domain's value never asks for it.
function Words({ label, onSave, busy, initial = '', cite = false }: { label: string; onSave: (text: string) => Promise<unknown> | void; busy: boolean; initial?: string; cite?: boolean }) {
  const [text, setText] = useState<string | null>(null);
  if (text === null) return <button className={css.quiet} disabled={busy} onClick={() => setText(initial)}>{label}</button>;
  return <form onSubmit={e => { e.preventDefault(); keep(onSave(text), () => setText(null)); }}>
    {cite ? <WithCite value={text} onChange={setText}><textarea aria-label={label} value={text} onChange={e => setText(e.target.value)} /></WithCite> : <textarea aria-label={label} value={text} onChange={e => setText(e.target.value)} />}
    <button type="submit" className={css.quiet} disabled={busy || text.trim() === ''}>Save</button>
    <button type="button" className={css.quiet} onClick={() => setText(null)}>Cancel</button>
  </form>;
}

// His statement and what is offered to him (kumbukumbu/memory#5 to #8):
// his controls on a goal or project, and nothing else.
function Statement({ doc, docs, act, busy }: { doc: NounDocument; docs: NounDocument[]; act: Act; busy: boolean }) {
  const [part, setPart] = useState('what');
  const [status, setStatus] = useState('open');
  const [replacedBy, setReplacedBy] = useState('');
  const noun = doc.noun;
  const parts = doc.statement ?? [];
  const others = docs.filter(d => d.noun !== noun && his(d.kind) && (d.statement ?? []).length > 0);
  return <section className={css.card}>
    <h2 className={css.cardHeading}>Your statement</h2>
    {parts.length === 0 && <p className={css.note}>No current statement.</p>}
    {parts.map(p => <article key={p.id} id={p.id}>
      <CopyPart id={p.id} />
      <div className={css.meta}>{PARTS[p.part ?? ''] ?? p.part} · his · {p.written_at ?? p.recorded}{p.status && ` · ${p.status.replaceAll('_', ' ')}`} · {domainOf(p)}</div>
      <p>{p.text}</p>
      {p.part !== 'status' && <Words cite label="Change" initial={p.text} busy={busy} onSave={text => act({ op: 'state', noun, part: p.part, text, revises: p.statement ?? p.id })} />}
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'withdraw', noun, part: p.id })}>Withdraw</button>
      <Words label="Set its domain" busy={busy} onSave={domain => act({ op: 'domain', noun, part: p.id, domain: domain.trim() })} />
    </article>)}
    <label>Part <select value={part} onChange={e => setPart(e.target.value)}>{Object.entries(PARTS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
    {part === 'status' ? <>
      <select aria-label="Status" value={status} onChange={e => setStatus(e.target.value)}>{STATUSES.map(s => <option key={s} value={s}>{s.replaceAll('_', ' ')}</option>)}</select>
      {status === 'replaced' && <select aria-label="Replaced by" value={replacedBy} onChange={e => setReplacedBy(e.target.value)}>
        <option value="">Choose what replaces it</option>
        {others.map(d => <option key={d.noun} value={d.noun}>{d.name}</option>)}
      </select>}
      <button className={css.quiet} disabled={busy || (status === 'replaced' && replacedBy === '')} onClick={() => {
        const current = parts.find(p => p.part === 'status');
        act({ op: 'state', noun, part: 'status', status, replaced_by: status === 'replaced' ? replacedBy : undefined, revises: current ? current.statement ?? current.id : undefined });
      }}>Set status</button>
    </> : <Words cite label="Write this part" busy={busy} onSave={text => act({ op: 'state', noun, part, text })} />}
    {(doc.wordings ?? []).filter(w => w.state === 'open').map(w => <article key={w.id} className={css.card}>
      <div className={css.meta}>Her proposed wording · {w.recorded}</div>
      <p>{w.text}</p>
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'answer_wording', noun, part: w.id, accept: true })}>Accept</button>
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'answer_wording', noun, part: w.id, accept: false })}>Decline</button>
    </article>)}
    {(doc.placements ?? []).filter(s => s.state === 'open').map(s => <article key={s.id} className={css.card}>
      <div className={css.meta}>Where a part of yours goes on a split · she proposes {docs.find(d => d.sides.includes(s.side ?? ''))?.name ?? s.side}</div>
      {doc.sides.map(side => <button key={side} className={css.quiet} disabled={busy} onClick={() => act({ op: 'sign_side', noun, part: s.statement, side })}>Sign off: {side}</button>)}
    </article>)}
    {(doc.offers ?? []).map(o => <Offer key={o.id} part={o} noun={noun} act={act} busy={busy} />)}
    {doc.sides.length > 1 && <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'split', noun })}>Split this merge</button>}
    {parts.length > 0 && others.map(d => <button key={d.noun} className={css.quiet} disabled={busy} onClick={() => act({ op: 'merge', noun, other: d.noun })}>Merge with {d.name}</button>)}
  </section>;
}

function Candidates({ doc, act, busy, domains }: { doc: NounDocument; act?: Act; busy: boolean; domains: string[] }) {
  return <>{(doc.candidates ?? []).map(c => <article className={css.card} key={c.id} id={c.id}>
    <div className={css.meta}>{c.label} · {c.recorded} · {domainOf(c)}</div>
    <CopyPart id={c.id} />
    <p>“{c.text}”</p>
    <div className={css.note}>{c.source}</div>
    {act && c.state === 'live' && <>
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'confirm', noun: doc.noun, part: c.id })}>Confirm</button>
      <Rewrite candidate={c} noun={doc.noun} act={act} busy={busy} domains={domains} />
      <button className={css.quiet} disabled={busy} onClick={() => act({ op: 'dismiss', noun: doc.noun, part: c.id })}>Dismiss</button>
    </>}
  </article>)}</>;
}

export function NounPage({ doc, docs, open, act, busy = false, domains = [] }: { doc: NounDocument; docs: NounDocument[]; open: (id: string) => void; act?: Act; busy?: boolean; domains?: string[] }) {
  const link = (id: string) => <button key={id} className={css.quiet} onClick={() => open(id)}>{docs.find(d => d.sides.includes(id))?.name ?? id}</button>;
  const goal = his(doc.kind);
  return <>
    <div className={css.meta}>{doc.kind} · {doc.retired ? 'retired' : doc.full ? 'full document' : 'placeholder'}</div>
    <div className={css.tools}><h1 className={css.title}>{doc.name}</h1><CopyPart id={doc.noun} header /></div>
    {doc.aliases.map(a => <p key={a.id}>Also known as {a.text} · {a.observed} · {a.source} <CopyPart id={a.id} /></p>)}
    {doc.event_page && <EventSection page={doc.event_page} />}
    {goal && (act ? <Statement doc={doc} docs={docs} act={act} busy={busy} /> : (doc.statement ?? []).map(p => <article className={css.card} key={p.id}>
      <CopyPart id={p.id} />
      <div className={css.meta}>{PARTS[p.part ?? ''] ?? p.part} · his statement · {p.written_at ?? p.recorded} · {domainOf(p)}</div><p>{p.text}</p>
    </article>))}
    {goal && <Candidates doc={doc} act={act} busy={busy} domains={domains} />}
    {doc.summary && <section className={css.card}><h2 className={css.cardHeading}>Her current reading</h2><p>{doc.summary.text}</p>{doc.summary.cites?.map(link)}</section>}
    {goal && doc.observations.length > 0 && <h2 className={css.cardHeading}>Her observations</h2>}
    {doc.observations.map(o => <article className={css.card} key={o.id} id={o.id}>
      <CopyPart id={o.id} />
      <div className={css.meta}>{o.observed} · {o.actor}{o.inference && ' · inference'}{o.superseded_by && ' · superseded'}{(o.disagrees || o.disagreement) && ' · disagreement'} · {domainOf(o)}</div>
      <p>{o.text}</p>
      <div className={css.note}>Recorded {o.recorded} · {o.source}</div>
      {o.links?.map(link)}
    </article>)}
    {doc.backlinks.map(b => <div key={b.observation}>Cited by {link(b.noun)}</div>)}
    <h2 className={css.cardHeading}>{doc.history_label}</h2>
    {doc.history.map(e => <p key={e.id}>{e.recorded} · {e.actor} · {opText(e)} {reasonText(e.reason)} {e.state}</p>)}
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
      {o.observations.map(x => <p key={x.id}>{x.position} · {x.text}{x.how === 'placed' && ' · placed'}{x.set && ' · one of several'}<CopyPart id={x.id} /></p>)}
    </article>)}
  </section>;
}
