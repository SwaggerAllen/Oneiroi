import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import { api, RequestFailed } from '../../api/client';
import type { MemoryFiling } from '../../api/types';
import { ScrollArea } from '../shell/ScrollArea';
import { residentKey } from '../state/keys';
import { useSubject } from '../state/resident';
import { useAction } from '../state/useAction';
import { BackBar } from './BackBar';
import { memoryReportsKey, recordsKey } from './keys';
import { REASONS, annotationsKey, correctionOf, emptyDraft, filingOf, howWord, isHis, kindWord, localInstant, localReportTimes, noticeLine, reasonWord, unreadFirst, useAnnotations, whose, type CorrectionDraft } from './memory';
import * as css from './records.css';

const listKey = (id: string) => memoryReportsKey(id, 'list');

/**
 * Memory reports (`reports`, screen:next-records, seshat#134 to #141):
 * the filings, hers and his, each opening whole; his corrections of hers
 * and where each stands; the notices both ways with their read state,
 * which its two parties alone see.
 * Listing marks no notice read.
 */
export function MemoryReportsPage({ residentId, onOpen, onBack }: { residentId: string; onOpen: (path: string) => void; onBack: () => void }) {
  const { name } = useSubject();
  const reports = useQuery({ queryKey: listKey(residentId), queryFn: () => api.memoryReports(residentId) });
  const queries = useQueryClient();
  const open = useAction(residentKey(residentId, 'bell'));
  const r = reports.data;
  const noticeOf = (n: number) => r?.notices.find((x) => x.kind === 'correction' && x.filing === n) ?? null;
  const openNotice = (id: string) =>
    void open.run(() =>
      api.openMemoryNotice(residentId, id).then((next) => {
        queries.setQueryData(listKey(residentId), next);
        return 'Opened.';
      }),
    );

  return (
    <ScrollArea label="Memory reports">
      <div className={css.viewer}>
        <BackBar onBack={onBack} />
        <h1 className={css.title}>Memory reports</h1>
        <p className={css.note}>
          What went wrong with memory, {name}'s and yours: corrections and what could not be found, each with the report the platform got. Open a filing to see its effect on {name}'s memory.
        </p>
        {reports.isPending && <p className={css.note}>Reading…</p>}
        {reports.isError && <p className={css.note}>The memory reports couldn't be read.</p>}
        {r && (
          <>
            <section className={css.card} aria-label="Filings">
              <h2 className={css.cardHeading}>FILINGS · {r.filings.length}</h2>
              {r.filings.length === 0 && <p className={css.note}>None yet.</p>}
              {r.filings.map((f) => {
                const notice = noticeOf(f.number);
                return (
                  <button key={f.number} type="button" className={css.file} onClick={() => onOpen(`reports/${f.number}`)}>
                    <span className={css.fileName}>
                      {kindWord(f.kind)} {f.number} · {f.subject ?? f.what ?? 'a record'} · {reasonWord(f.reason)} · by {whose(f.filed_by, name)}
                      {notice ? ` · notice ${notice.read_at ? 'opened' : 'unread'}` : ''}
                      {f.consent && <span className={css.consentLine}>Consent · {localReportTimes(f.consent.text)}</span>}
                    </span>
                    <span className={css.fileDate}>{f.filed_at.slice(0, 10)}</span>
                  </button>
                );
              })}
            </section>

            <section className={css.card} aria-label="Your corrections of hers">
              <h2 className={css.cardHeading}>YOUR CORRECTIONS OF {name.toUpperCase()}'S · {r.proposals.length}</h2>
              {r.proposals.length === 0 && <p className={css.note}>None.</p>}
              {r.proposals.map((p) => (
                <div key={p.number} className={css.note}>
                  <strong>#{p.number}</strong> {p.subject}: “{p.old}” should read “{p.new}” · {reasonWord(p.reason)}
                  {p.other ? ` (${p.other})` : ''} · {p.state === 'open' ? `waiting on ${name}` : p.state}
                  {p.answer_note ? `: “${p.answer_note}”` : ''}{' '}
                  {p.filing !== null && (
                    <button type="button" className={css.quiet} onClick={() => onOpen(`reports/${p.filing}`)}>
                      Read correction {p.filing}
                    </button>
                  )}
                </div>
              ))}
            </section>

            <section className={css.card} aria-label="Notices">
              <h2 className={css.cardHeading}>NOTICES · {r.notices.filter((n) => !n.read_at).length} UNREAD</h2>
              {r.notices.length === 0 && <p className={css.note}>None.</p>}
              {unreadFirst(r.notices).map((n) => {
                const filing = filingOf(n.id);
                const mine = n.to === 'witness' && !n.read_at;
                return (
                  <div key={n.id} className={css.restore}>
                    <span className={css.note}>{noticeLine(n, name)}</span>
                    {filing !== null && (
                      <button type="button" className={css.quiet} onClick={() => onOpen(`reports/${filing}`)}>
                        Read it
                      </button>
                    )}
                    {mine && (
                      <button type="button" className={css.quiet} disabled={open.busy} onClick={() => openNotice(n.id)}>
                        Mark opened
                      </button>
                    )}
                  </div>
                );
              })}
              {open.said && <p className={css.note}>{open.said.text}</p>}
            </section>
          </>
        )}
      </div>
    </ScrollArea>
  );
}

/**
 * A filing read whole (`reports/<n>`, seshat#134, #139): both parts,
 * the platform report as sent, its status, and for a correction whether
 * its notice has been read. His reading of one whose notice is to him
 * opens that notice, so the bell is read again.
 */
export function Readback({ residentId, n, onOpen, onBack }: { residentId: string; n: number; onOpen: (path: string) => void; onBack: () => void }) {
  const { name } = useSubject();
  const queries = useQueryClient();
  const read = useQuery({ queryKey: memoryReportsKey(residentId, 'filing', n), queryFn: () => api.memoryReport(residentId, n) });
  const d = read.data;
  const opened = d?.notice?.to === 'witness' ? d.notice.id : null;
  useEffect(() => {
    if (!opened) return;
    void queries.invalidateQueries({ queryKey: residentKey(residentId, 'bell') });
    void queries.invalidateQueries({ queryKey: listKey(residentId) });
  }, [opened, residentId, queries]);

  return (
    <ScrollArea label={`Memory report ${n}`}>
      <div className={css.viewer}>
        <BackBar onBack={onBack} />
        {read.isPending && <p className={css.note}>Reading…</p>}
        {read.error && (
          <p className={css.note}>{read.error instanceof RequestFailed && read.error.error ? read.error.error.meaning : 'This report couldn\'t be read.'}</p>
        )}
        {d && (
          <>
            <div className={css.meta}>
              {kindWord(d.filing.kind)} {d.filing.number} · by {whose(d.filing.filed_by, name)} · {localInstant(d.filing.filed_at)}
            </div>
            <h1 className={css.title}>{d.filing.subject ?? d.filing.what ?? `${kindWord(d.filing.kind)} ${d.filing.number}`}</h1>
            <FilingParts filing={d.filing} name={name} onOpen={onOpen} />
            <Effect key={n} id={residentId} number={n} own={d.filing.filed_by === 'witness'} effect={d.effect} />
            {d.filing.consent && <Consent key={`${residentId}:${n}`} id={residentId} number={n} consent={d.filing.consent} />}
            <section className={css.card} aria-label="The platform report">
              <h2 className={css.cardHeading}>
                THE PLATFORM REPORT{d.report_number !== null ? ` · #${d.report_number}` : ''} · {d.report_status.toUpperCase()}
              </h2>
              <pre className={css.diff} style={{ whiteSpace: 'pre-wrap' }}>
                {d.report_text}
              </pre>
              {d.report_note && <p className={css.note}>The operator: “{d.report_note}”</p>}
            </section>
            {d.notice && (
              <p className={css.note} aria-label="Its notice">
                Its notice to {whose(d.notice.to, name)}: {d.notice.read_at ? `opened ${localInstant(d.notice.read_at)}` : 'not yet opened'}.
              </p>
            )}
          </>
        )}
      </div>
    </ScrollArea>
  );
}

/** Consent is a separate decision. The server binds the confirmation to the exact text previewed. */
function Consent({ id, number, consent }: { id: string; number: number; consent: NonNullable<MemoryFiling['consent']> }) {
  const { name } = useSubject();
  const act = useAction();
  const [preview, setPreview] = useState<{ text: string; body: string; confirm: string } | null>(null);
  const decide = (decision: Parameters<typeof api.memoryConsent>[2], confirm?: string) => {
    const previewing = decision === 'give' && !confirm;
    const refresh = previewing ? [] : [memoryReportsKey(id), residentKey(id, 'bell')];
    void act.run(async () => {
      setPreview(null);
      const result = await api.memoryConsent(id, number, decision, confirm);
      if (result.confirm && result.body && result.text) {
        setPreview({ text: result.text, body: result.body, confirm: result.confirm });
        return;
      }
      return result.text;
    }, ...refresh);
  };

  return (
    <section className={css.card} aria-label="Consent">
      <h2 className={css.cardHeading}>CONSENT</h2>
      <p className={css.note}>The platform team can see this filing’s private part beside the report when all owners consent.</p>
      <p className={css.consentLine}>{localReportTimes(consent.text)}</p>
      {preview && consent.can_give ? (
        <>
          <h3 className={css.cardHeading}>WHAT THE OPERATOR WOULD SEE</h3>
          <pre className={css.diff} style={{ whiteSpace: 'pre-wrap' }} aria-label="Private part preview">{preview.body}</pre>
          <p className={css.note}>{preview.text}</p>
          <div className={css.tools}>
            <button className={css.action} type="button" disabled={act.busy} onClick={() => decide('give', preview.confirm)}>Confirm consent</button>
            <button className={css.quiet} type="button" disabled={act.busy} onClick={() => setPreview(null)}>Cancel</button>
          </div>
        </>
      ) : (
        <div className={css.tools}>
          {consent.can_give && <button className={css.action} type="button" disabled={act.busy} onClick={() => decide('give')}>Preview private part</button>}
          {consent.can_revoke && <button className={css.quiet} type="button" disabled={act.busy} onClick={() => decide('revoke')}>Revoke consent</button>}
          {consent.can_decline && <button className={css.quiet} type="button" disabled={act.busy} onClick={() => decide('decline')}>Say no</button>}
          {consent.can_ask && <button className={css.quiet} type="button" disabled={act.busy} onClick={() => decide('ask')}>Ask {name} for consent</button>}
        </div>
      )}
      {act.said && act.said.text !== consent.text && <p className={css.consentLine} role="status">{localReportTimes(act.said.text)}</p>}
    </section>
  );
}

function Effect({ id, number, own, effect }: { id: string; number: number; own: boolean; effect: { state: string; text: string } }) {
  const act = useAction(memoryReportsKey(id, 'filing', number));
  const [preview, setPreview] = useState<{ text: string; confirm?: string } | null>(null);
  const move = new Map([['inactive', 'Activate'], ['active', 'Withdraw'], ['withdrawn', 'Restore']]).get(effect.state);
  const apply = () => {
    if (!move) return;
    void act.run(async () => {
      const result = await api.moveMemoryEffect(id, number, move.toLowerCase(), preview?.confirm);
      setPreview(result.confirm ? result : null);
      return result.confirm ? undefined : result.text;
    });
  };
  return (
    <section className={css.card} aria-label="Effect">
      <h2 className={css.cardHeading}>EFFECT</h2>
      <pre className={css.diff} style={{ whiteSpace: 'pre-wrap' }}>{localReportTimes(effect.text)}</pre>
      {preview && <p className={css.note}>{preview.text}</p>}
      {own && move && <button className={css.action} type="button" disabled={act.busy} onClick={apply}>{preview ? 'Confirm activation' : move}</button>}
      {preview && <button type="button" className={css.quiet} onClick={() => setPreview(null)}>Cancel</button>}
      {act.said && <p className={css.note} role="status">{localReportTimes(act.said.text)}</p>}
    </section>
  );
}

/** A filing's own part: what was corrected and how, or what was looked for and where. */
function FilingParts({ filing: f, name, onOpen }: { filing: MemoryFiling; name: string; onOpen: (path: string) => void }) {
  return (
    <div className={css.grid}>
      {f.record_kind && (
        <>
          <span className={css.label}>Record</span>
          <span>{f.record_kind}</span>
        </>
      )}
      {f.kind === 'correction' && (
        <>
          <span className={css.label}>Words</span>
          <span>
            “{f.old}” should read “{f.new}”
          </span>
          {f.how && (
            <>
              <span className={css.label}>Landed as</span>
              <span>{howWord(f.how)}</span>
            </>
          )}
        </>
      )}
      <span className={css.label}>Reason</span>
      <span>
        {reasonWord(f.reason)}
        {f.other ? `: ${f.other}` : ''}
      </span>
      <span className={css.label}>{f.filed_by === 'witness' ? 'Your account' : `${name}'s account`}</span>
      <span style={{ whiteSpace: 'pre-wrap' }}>{f.account}</span>
      {f.kind === 'not_found' && (
        <>
          <span className={css.label}>Looked for</span>
          <span>{f.what ?? '—'}</span>
          <span className={css.label}>Where</span>
          <span>{f.looked.map((l) => l.cited ?? l.named).filter(Boolean).join(' · ') || '—'}</span>
          <span className={css.label}>Found</span>
          <span>{f.found ?? 'not yet'}</span>
        </>
      )}
      {f.proposal !== null && (
        <>
          <span className={css.label}>From</span>
          <span>
            your proposal #{f.proposal}, which {name} accepted{' '}
            <button type="button" className={css.quiet} onClick={() => onOpen('reports')}>
              All memory reports
            </button>
          </span>
        </>
      )}
    </div>
  );
}

/** A record of a moment's annotations beside its words (seshat#135): its original stays word for word. */
export function Annotations({ residentId, subject }: { residentId: string; subject: string }) {
  const { name } = useSubject();
  const a = useAnnotations(residentId, subject).data?.annotations ?? [];
  if (a.length === 0) return null;
  return (
    <div className={css.card} aria-label="Annotations">
      <h2 className={css.cardHeading}>ANNOTATED · {a.length}</h2>
      {a.map((f) => (
        <p key={f.number} className={css.note}>
          Correction {f.number} ({f.filed_at.slice(0, 10)}, {reasonWord(f.reason)}, by {whose(f.filed_by, name)}): “{f.old}” should read “{f.new}”.
        </p>
      ))}
    </div>
  );
}

/**
 * A correction (seshat#135, #136, screen:next-records): the exact words
 * from the version shown, the new words, a reason from the closed list
 * and his account; the platform report shown exactly as it will be sent
 * before it goes. On his own `human/` document it lands ("Correct"); on
 * hers it is a proposal that waits on her answer. A refusal is the
 * server's line by its check, and what was typed is kept; a record that
 * moved is read again.
 */
export function Correct({ residentId, subject, onOpen }: { residentId: string; subject: string; onOpen?: (path: string) => void }) {
  const { name } = useSubject();
  const queries = useQueryClient();
  const [open, setOpen] = useState(false);
  const [draft, setDraft] = useState<CorrectionDraft>(emptyDraft);
  const [preview, setPreview] = useState<{ text: string; effect: string; confirm: string } | null>(null);
  const [done, setDone] = useState<{ text: string; filing: number | null } | null>(null);
  const annotations = useAnnotations(residentId, subject);
  const reasons = useQuery({ queryKey: listKey(residentId), queryFn: () => api.memoryReports(residentId), enabled: open, select: (r) => r.reasons.correction });
  const act = useAction();
  const his = isHis(subject);
  const version = annotations.data?.version ?? null;
  const edit = (part: Partial<CorrectionDraft>) => {
    setDraft((d) => ({ ...d, ...part }));
    setPreview(null);
  };

  const send = (confirm?: string) => {
    const body = correctionOf(subject, version, draft, confirm);
    if (!body) return;
    void act.run(() =>
      api.correctMemory(residentId, body).then(
        (a) => {
          if (a.state === 'preview' && a.preview) {
            // A first preview, or a confirm gone stale: show what would go now.
            setPreview({ effect: a.preview.effect, text: a.preview.text, confirm: a.preview.confirm });
            return confirm ? 'The report changed: here it is as it will be sent now.' : undefined;
          }
          setPreview(null);
          setDraft(emptyDraft);
          setOpen(false);
          void queries.invalidateQueries({ queryKey: memoryReportsKey(residentId) });
          void queries.invalidateQueries({ queryKey: residentKey(residentId, 'bell', 'hers') });
          if (a.state === 'filed') {
            void queries.invalidateQueries({ queryKey: recordsKey(residentId) });
            const n = a.filing?.filing.number ?? null;
            setDone({ text: n === null ? `Corrected ${howWord(a.how)}.` : `Corrected ${howWord(a.how)}: correction ${n}.` + ' ' + localReportTimes(a.filing?.effect.text ?? ''), filing: n });
          } else {
            setDone({ text: `Proposed to ${name} as proposal #${a.proposal}: it waits on her answer.`, filing: null });
          }
        },
        (e: unknown) => {
          // The record moved past the version shown (409): show it again.
          if (e instanceof RequestFailed && e.status === 409) {
            setPreview(null);
            void queries.invalidateQueries({ queryKey: recordsKey(residentId) });
            void queries.invalidateQueries({ queryKey: annotationsKey(residentId, subject) });
          }
          throw e;
        },
      ),
    );
  };

  const ready = correctionOf(subject, version, draft) !== null;
  const list = reasons.data ?? REASONS.correction;

  return (
    <>
      <button
        type="button"
        className={css.quiet}
        aria-expanded={open}
        onClick={() => {
          setOpen(!open);
          setDone(null);
        }}
      >
        {his ? 'Correct' : 'Propose a correction'}
      </button>
      {done && !open && (
        <span className={css.note} role="status">
          {done.text}{' '}
          {done.filing !== null && onOpen && (
            <button type="button" className={css.quiet} onClick={() => onOpen(`reports/${done.filing}`)}>
              Read it
            </button>
          )}
        </span>
      )}
      {open && (
        <div className={css.card} style={{ flexBasis: '100%' }} aria-label={his ? 'Correct' : 'Propose a correction'}>
          <p className={css.note}>
            {his
              ? 'Your own words: the correction lands in place, and History keeps the words it replaced.'
              : `${name}'s record: your correction is a proposal, and waits on her answer. Nothing is erased.`}
          </p>
          {annotations.isPending ? (
            <p className={css.note}>Reading…</p>
          ) : version === null ? (
            <p className={css.note}>This record can't be corrected here.</p>
          ) : (
            <>
              <textarea className={css.input} aria-label="The exact words, as shown" placeholder="The exact words, as shown" value={draft.old} onChange={(e) => edit({ old: e.target.value })} />
              <textarea className={css.input} aria-label="What they should read" placeholder="What they should read" value={draft.new} onChange={(e) => edit({ new: e.target.value })} />
              <select className={css.input} aria-label="Reason" value={draft.reason} onChange={(e) => edit({ reason: e.target.value })}>
                {list.map((r) => (
                  <option key={r} value={r}>
                    {reasonWord(r)}
                  </option>
                ))}
              </select>
              {draft.reason === 'other' && <input className={css.input} aria-label="What other means" placeholder="What kind of error" value={draft.other} onChange={(e) => edit({ other: e.target.value })} />}
              <textarea
                className={css.input}
                aria-label="Your account"
                placeholder="What happened, for the platform: no private words, paths or citations"
                value={draft.account}
                onChange={(e) => edit({ account: e.target.value })}
              />
              {preview ? (
                <>
                  <p className={css.note}>{preview.effect}</p>
                  <h3 className={css.cardHeading}>THE PLATFORM REPORT, EXACTLY AS IT WILL BE SENT</h3>
                  <pre className={css.diff} style={{ whiteSpace: 'pre-wrap' }} aria-label="The report as it will be sent">
                    {preview.text}
                  </pre>
                  <div className={css.restore}>
                    <button type="button" className={css.action} disabled={act.busy} onClick={() => send(preview.confirm)}>
                      {his ? 'Correct it' : 'Propose it'}
                    </button>
                    <button type="button" className={css.quiet} disabled={act.busy} onClick={() => setPreview(null)}>
                      Change it
                    </button>
                  </div>
                </>
              ) : (
                <div className={css.restore}>
                  <button type="button" className={css.action} disabled={!ready || act.busy} onClick={() => send()}>
                    Preview the report
                  </button>
                </div>
              )}
            </>
          )}
          {act.said && <p className={css.note}>{act.said.text}</p>}
        </div>
      )}
    </>
  );
}
