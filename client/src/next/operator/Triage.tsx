import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { TriageCandidate, TriagedReport } from '../../api/types';
import { DISPOSITIONS, NAMES, REPORT_STATUSES, candidateLine, candidateRequest, dispositionWord, memoryLine, reportKindWord, reportWords, statusWord } from './logic';
import { Card, Field, SaidLine } from './parts';
import { useOp } from './useOp';
import * as css from './operator.css';
import { localReportTimes } from '../records/memory';
import { PatternCounts } from '../records/RetrievalPatterns';
import { operatorKey } from './keys';

const PLATFORM = operatorKey('platform');
const FEEDBACK = operatorKey('feedback');

/** Triage: who holds the desk (gaia#23), then the platform's reports (gaia#20) and their triage candidates (gaia#66). */
export function Triage() {
  return (
    <>
      <Desk />
      <Reports />
      <RetrievalPatterns />
    </>
  );
}

function RetrievalPatterns() {
  const [open, setOpen] = useState(false);
  const [residentId, setResidentId] = useState('');
  const residents = useQuery({
    queryKey: operatorKey('residents'),
    queryFn: api.opsResidents,
    enabled: open,
    retry: false,
  });

  return (
    <Card title="RETRIEVAL PATTERNS" label="Retrieval patterns">
      <button className={css.button} type="button" aria-expanded={open} onClick={() => setOpen(!open)}>
        {open ? 'Close counts' : 'View counts by resident'}
      </button>
      {open && (
        <>
          {residents.isPending && <p className={css.note} role="status">Reading residents…</p>}
          {residents.isError && <p className={css.refused} role="status">The residents could not be read.</p>}
          {residents.data && (
            <label>
              Resident
              <select className={css.filter} value={residentId} onChange={(event) => setResidentId(event.target.value)}>
                <option value="">Choose a resident</option>
                {residents.data.residents.map((resident) => <option key={resident.id} value={resident.id}>{resident.name}</option>)}
              </select>
            </label>
          )}
          {residentId && <PatternCounts residentId={residentId} operator />}
        </>
      )}
    </Card>
  );
}

/**
 * The triage desk: the resident who receives every platform report as a
 * letter and can move a report's status, or nobody. Each change carries
 * a note.
 */
function Desk() {
  const platform = useQuery({ queryKey: PLATFORM, queryFn: api.platform });
  const op = useOp();
  const [slug, setSlug] = useState('');
  const [note, setNote] = useState('');
  const t = platform.data?.triage;
  const set = (to: string | null) =>
    void op
      .run(() => api.setTriage(to, note.trim()).then(() => (to ? `${to} holds the triage desk.` : 'Nobody holds the triage desk.')), PLATFORM)
      .then((ok) => {
        if (!ok) return;
        setSlug('');
        setNote('');
      });
  return (
    <section className={css.card} aria-label="Triage desk">
      <h2 className={css.heading}>TRIAGE DESK</h2>
      <p>
        {t?.slug ? (
          <>
            <strong>{t.slug}</strong> receives every platform report as a letter and can move a report's status
            {t.from === 'environment' ? ', from GAIA_TRIAGE_RESIDENT on the server until it is set here' : t.note ? ` · ${t.note}` : ''}.
          </>
        ) : (
          'Nobody: reports wait here for the operator alone.'
        )}
      </p>
      <form
        className={css.form}
        onSubmit={(e) => {
          e.preventDefault();
          if (slug.trim() && note.trim()) set(slug.trim());
        }}
      >
        <div className={css.grid}>
          <Field label="Resident (slug)" value={slug} onChange={(e) => setSlug(e.target.value)} />
          <Field label="Why (recorded with the change)" value={note} onChange={(e) => setNote(e.target.value)} />
        </div>
        <div className={css.buttons}>
          <button type="submit" className={css.primary} disabled={op.busy || !slug.trim() || !note.trim()}>
            Set
          </button>
          <button type="button" className={css.button} disabled={op.busy || !note.trim() || !t?.slug} onClick={() => set(null)}>
            Nobody
          </button>
        </div>
      </form>
      <SaidLine said={op.said} />
    </section>
  );
}

/**
 * Every platform report, narrowed by status; one open with the failure
 * ring's entries for its trace id beside the reporter's words, a move
 * with a note the reporter reads, and its conversion into a triage
 * candidate (gaia#66).
 */
function Reports() {
  const reports = useQuery({ queryKey: FEEDBACK, queryFn: api.allFeedback, staleTime: 0, gcTime: 0 });
  const [status, setStatus] = useState<string>('new');
  const [open, setOpen] = useState<number | null>(null);
  const toggle = (number: number) => {
    // On returning to a row the owner might have withdrawn since the list was read.
    if (open !== null) void reports.refetch();
    setOpen(open === number ? null : number);
  };
  const all = reports.data ?? [];
  // The open report stays in view after a move takes it out of the filter.
  const shown = status === 'all' ? all : all.filter((r) => r.status === status || r.number === open);
  return (
    <Card title={`REPORTS · ${all.length}`} label="Reports">
      <div role="group" aria-label="Status" className={css.buttons}>
        {[...REPORT_STATUSES, 'all'].map((s) => (
          <button key={s} type="button" className={css.filter} aria-pressed={status === s} onClick={() => setStatus(s)}>
            {statusWord(s)} {s === 'all' ? all.length : all.filter((r) => r.status === s).length}
          </button>
        ))}
      </div>
      {reports.isError && <p className={css.refused}>The reports didn't load.</p>}
      {reports.data && shown.length === 0 && <p className={css.note}>None.</p>}
      {shown.map((r) => (
        <div key={r.number} className={css.failure}>
          <button type="button" className={css.link} aria-expanded={open === r.number} onClick={() => toggle(r.number)}>
            #{r.number} {reportKindWord(r.kind)}
            {r.surface ? ` · ${r.surface}` : ''} · {r.author_kind} · {statusWord(r.status)}
            {r.candidate ? ` · ${dispositionWord(r.candidate.disposition)}` : ''}
          </button>
          <span className={css.mono}>{new Date(r.filed_at).toLocaleString()}</span>
          {open === r.number ? <Report key={r.number} n={r.number} /> : (
            <>
              <span className={css.clip}>{reportWords(r)}</span>
              {reports.isSuccess && !reports.isFetching && r.consent && <Consent consent={r.consent} />}
            </>
          )}
        </div>
      ))}
    </Card>
  );
}

/** Only the operator receives this separate field (gaia#91). Render citations as plain text. */
function Consent({ consent }: { consent: NonNullable<TriagedReport['consent']> }) {
  return (
    <section className={css.stack} aria-label="Private part consent">
      <strong>{consent.body ? 'Consented private part' : 'Private part consent'}</strong>
      <p className={css.note} style={{ whiteSpace: 'pre-wrap' }}>{localReportTimes(consent.text)}</p>
      {consent.body && <p className={css.reportBody}>{consent.body}</p>}
    </section>
  );
}

function Report({ n }: { n: number }) {
  const key = [...FEEDBACK, n];
  const detail = useQuery({
    queryKey: key,
    queryFn: () => api.feedbackReport(n),
    gcTime: 0,
    staleTime: 0,
  });
  const op = useOp();
  const [note, setNote] = useState('');
  const d = detail.data;
  if (detail.isError) return <p className={css.refused}>The report didn't load.</p>;
  if (!d) return <p className={css.note}>…</p>;
  return (
    <div className={css.detail} aria-label={`Report ${n}`}>
      {/* A memory report (gaia#67, #90) keeps its own text even when consent is given. */}
      {d.memory && (
        <p className={css.note} aria-label="Memory report">
          Memory report: {memoryLine(d.memory)}
        </p>
      )}
      {d.memory ? <p className={css.reportBody}>{d.memory.text}</p> : <p className={css.reportBody}>{d.body}</p>}
      {!detail.isFetching && d.consent && <Consent consent={d.consent} />}
      <p className={css.note}>
        {statusWord(d.status)}
        {d.note ? `: ${d.note}` : ''}
        {d.trace_id ? ` · trace ${d.trace_id}` : ''}
      </p>
      {d.trace_id &&
        (d.failures.length ? (
          <ul aria-label="What the platform logged" className={css.logged}>
            {d.failures.map((f, i) => (
              <li key={i} className={css.mono}>
                {f.at} {f.level} {f.component ?? ''} {f.error_kind ?? ''} {f.error_site ?? ''}: {f.message}
              </li>
            ))}
          </ul>
        ) : (
          <p className={css.note}>The failure ring holds nothing for this trace id (it keeps the last 200, and empties on a restart).</p>
        ))}
      <Field label="A note the reporter reads (required)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.buttons}>
        {REPORT_STATUSES.filter((s) => s !== d.status).map((s) => (
          <button
            key={s}
            type="button"
            className={css.button}
            disabled={op.busy || !note.trim()}
            onClick={() => void op.run(() => api.moveFeedback(n, s, note.trim()).then(() => `#${n} is ${statusWord(s)}.`), FEEDBACK).then((ok) => ok && setNote(''))}
          >
            Mark {statusWord(s)}
          </button>
        ))}
      </div>
      <SaidLine said={op.said} />
      <Convert n={n} candidate={d.candidate} />
    </div>
  );
}

/**
 * The report's triage candidate (gaia#66), if converted, and the
 * conversion: one disposition, what it names, a note. It opens no task
 * and leaves the report's status; converting again replaces it.
 */
function Convert({ n, candidate }: { n: number; candidate: TriageCandidate | null }) {
  const op = useOp();
  const [disposition, setDisposition] = useState<TriageCandidate['disposition']>('needs_investigation');
  const [named, setNamed] = useState('');
  const [note, setNote] = useState('');
  const request = candidateRequest(disposition, named, note);
  const names = NAMES[disposition];
  return (
    <form
      className={css.form}
      aria-label={`Triage candidate for report ${n}`}
      onSubmit={(e) => {
        e.preventDefault();
        if (!request) return;
        void op
          .run(() => api.convertFeedback(n, request).then(() => `#${n} is a triage candidate: ${dispositionWord(disposition)}.`), FEEDBACK)
          .then((ok) => {
            if (!ok) return;
            setNamed('');
            setNote('');
          });
      }}
    >
      <p className={css.note}>
        {candidate ? `Triage candidate from #${candidate.source}: ${candidateLine(candidate)}` : 'Not converted into a triage candidate.'}
      </p>
      <div className={css.grid}>
        <label className={css.field}>
          <span>Disposition</span>
          <select className={css.input} value={disposition} onChange={(e) => setDisposition(e.target.value as TriageCandidate['disposition'])}>
            {DISPOSITIONS.map((d) => (
              <option key={d} value={d}>
                {dispositionWord(d)}
              </option>
            ))}
          </select>
        </label>
        {names && <Field label={names} value={named} onChange={(e) => setNamed(e.target.value)} />}
        <Field label="Why this disposition (required)" value={note} onChange={(e) => setNote(e.target.value)} />
      </div>
      <div className={css.buttons}>
        <button type="submit" className={css.button} disabled={op.busy || !request}>
          {candidate ? 'Convert again' : 'Convert'}
        </button>
      </div>
      <SaidLine said={op.said} />
    </form>
  );
}
