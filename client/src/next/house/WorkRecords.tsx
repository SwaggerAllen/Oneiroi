import { SlotCopy } from './SpaceCopy';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { useSearchParams } from 'react-router';
import type { QueueRecord, RecordGroup } from '../../api/client';
import type { QueueRecords } from '../../api/types';
import type { QueueActivity, QueueDocument, QueueOverview } from '../../api/types';
import { Field, Said, Select } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { citationHref } from '../shell/paths';
import { documentRows, pinOf, replacedDocument, roleChoices, unpinned, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { WhoseFilter } from './WorkChat';

/** The slot groups in their order (client#35). */
const GROUPS: { group: RecordGroup; label: string }[] = [
  { group: 'proposal', label: 'Proposal under review' },
  { group: 'review_evidence', label: 'Review evidence' },
  { group: 'pr', label: 'PR / implementation' },
  { group: 'supporting', label: 'Other supporting records' },
];

const short = (pin: string | null | undefined) => (pin ? pin.slice(0, 7) : '');

/**
 * Work's Records (client#35): each task's records grouped by slot, what
 * is operative first and its earlier pins collapsed beneath, each marked
 * superseded by the pin after it. Two filters, both in the query, that
 * combine: whose (Everyone, Mine, each member: what their ready or active
 * steps in the open layer are on) and a task picker. Scoped to one task,
 * by the picker or by a task page's Records link, it carries the task's
 * document moves, Add a document, Change and Detach, for the viewer the
 * server says may move them (the owner, a witness or an activity's
 * holder, sunna#91); across tasks, none.
 */
export function WorkRecords({ overview: q, names }: { overview: QueueOverview; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const [params, setParams] = useSearchParams();
  const task = Number(params.get('task')) || null;
  const who = params.get('who') || null;
  const set = (k: string, v: string | null) => {
    const next = new URLSearchParams(params);
    if (v) next.set(k, v);
    else next.delete(k);
    setParams(next, { replace: true });
  };
  const records = useQuery({ queryKey: [...QUEUE, 'records', task, who], queryFn: () => qa.queueRecords({ task, who }) });
  const tasks = q.tasks.filter((t) => !t.archived_at);
  return (
    <>
      <div className={w.top}>
        <h1 className={w.pageTitle}>Records</h1>
      </div>
      <WhoseFilter overview={q} value={who} onChange={(v) => set('who', v)} />
      <div className={w.segmented} role="group" aria-label="Filters">
        <select className={w.select} aria-label="Task" value={task ?? ''} onChange={(e) => set('task', e.target.value || null)}>
          <option value="">Task: all</option>
          {tasks.map((t) => (
            <option key={t.number} value={t.number}>
              #{t.number} {t.title}
            </option>
          ))}
        </select>
      </div>
      {records.isPending && <p className={css.note}>Reading…</p>}
      {records.isError && <p className={css.refused}>The records could not be read.</p>}
      {records.data && records.data.tasks.length === 0 && <p className={css.note}>No records here{who ? ` for ${names[who] ?? who}` : ''}.</p>}
      {records.data?.tasks.map((t) => <TaskRecords key={t.number} t={t} scoped={task === t.number} />)}
    </>
  );
}

type TaskRecordsT = QueueRecords['tasks'][number];

function TaskRecords({ t, scoped }: { t: TaskRecordsT; scoped: boolean }) {
  // The moves are Records' scoped to one task alone (client#35), and the server's word on who may make them.
  const moves = scoped && t.may_move;
  const { key: QUEUE, api: qa } = useQueueSpace();
  const page = useQuery({ queryKey: [...QUEUE, 'task', t.number], queryFn: () => qa.queueTask(t.number), enabled: moves });
  const documents = page.data?.task.documents ?? [];
  const layers = page.data?.layers ?? [];
  const open = page.data ? page.data.task.status === 'open' : true;
  return (
    <section className={css.card} aria-label={`Task #${t.number} records`}>
      <a className={w.taskLink} href={citationHref({ kind: 'work' }, { task: t.number }) ?? undefined}>
        #{t.number} · {t.title} ›
      </a>
      {!!t.earlier?.length && (
        <details>
          <summary>Earlier outcomes</summary>
          <ul className={w.docs}>
            {t.earlier.map((line, i) => (
              <li key={i} className={w.meta}>
                {[line.at, line.actor_id ?? line.actor_kind, line.act_id, line.what, line.outcome, line.pin, line.note].filter(Boolean).join(' · ')}
              </li>
            ))}
          </ul>
        </details>
      )}
      {t.groups.every((g) => g.records.length === 0) && <p className={css.note}>No records yet.</p>}
      {GROUPS.map(({ group, label }) => {
        const records = t.groups.find((g) => g.group === group)?.records ?? [];
        if (records.length === 0) return null;
        return (
          <div key={group} aria-label={label}>
            <p className={css.subheading}>{label}</p>
            <ul className={w.docs}>
              {records.map((r) => (
                // A review's evidence is what a decision was made on, no document of the task's to change or detach.
                <RecordRow key={r.key} task={t.number} r={r} moves={moves && open && group !== 'review_evidence'} documents={documents} layers={layers} />
              ))}
            </ul>
          </div>
        );
      })}
      {moves && open && page.data && <AddDocument task={t.number} documents={documents} />}
    </section>
  );
}

/** A record: its operative pin and why, its superseded pins behind a tap; scoped and allowed, its Change and Detach. */
function RecordRow({ task, r, moves, documents, layers }: { task: number; r: QueueRecord; moves: boolean; documents: QueueDocument[]; layers: QueueActivity[][] }) {
  const [earlier, setEarlier] = useState(false);
  const pin = r.operative.pin ?? pinOf(r.operative.citation);
  const doc = documentRows(documents).find((d) => d.key === r.key) ?? { key: r.key, role: r.role ?? r.slot ?? 'source', citation: unpinned(r.operative.citation), attached: r.attached };
  return (
    <li className={w.docRow} style={{ flexWrap: 'wrap' }}>
      <div className={w.docMain}>
        <a className={css.linkButton} href={citationHref({ kind: 'work' }, { doc: r.operative.citation }) ?? undefined}>
          {unpinned(r.operative.citation)}
          {pin ? ` @${short(pin)}` : ''}
        </a>
        <SlotCopy target={r.target} pin={pin} />
        <span className={w.meta}>{r.operative.why}</span>
        {r.superseded.length > 0 && (
          <button type="button" className={css.quiet} style={{ alignSelf: 'flex-start' }} aria-expanded={earlier} onClick={() => setEarlier(!earlier)}>
            {earlier ? '▾' : '▸'} {r.superseded.length === 1 ? '1 earlier pin' : `${r.superseded.length} earlier pins`}
          </button>
        )}
        {earlier && (
          <ul className={w.docs} aria-label="Earlier pins">
            {r.superseded.map((s) => (
              <li key={`${s.citation}@${s.pin}`} className={w.docPath}>
                <SlotCopy target={r.target} pin={s.pin} />
                <a className={css.linkButton} href={citationHref({ kind: 'work' }, { doc: s.citation }) ?? undefined}>
                  {unpinned(s.citation)} @{short(s.pin)}
                </a>{' '}
                · superseded by @{short(s.superseded_by)}
              </li>
            ))}
          </ul>
        )}
      </div>
      {(r.role ?? r.slot) && <span className={w.role}>{r.role ?? r.slot}</span>}
      {moves && <RecordMoves task={task} d={doc} layers={layers} />}
    </li>
  );
}

/**
 * A record's Change and Detach (sunna#91, #95), as the task's page had
 * them: a document changed for another repoints every pending activity
 * on it, started work keeping what it worked on, and an attached one is
 * attached anew with its role; an attached one can go.
 */
function RecordMoves({ task, d, layers }: { task: number; d: { key: string; role: string; citation: string | null; attached: boolean }; layers: QueueActivity[][] }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [changing, setChanging] = useState(false);
  const [replacement, setReplacement] = useState('');
  const change = () => {
    const next = replacement.trim();
    void act.run(async () => {
      if (d.attached && d.citation) {
        await qa.queueAttachDocument(task, next, d.role);
        await qa.queueDetachDocument(task, d.citation);
      } else {
        const { arrangement, changed } = replacedDocument(layers, d.key, next);
        if (changed === 0) return 'Nothing pending works on it; started work keeps what it worked on.';
        await qa.queueEditLayers(task, arrangement, `the ${d.role} is ${next}, not ${d.citation}`);
      }
      setChanging(false);
      setReplacement('');
      return `The ${d.role} is ${next} now.`;
    }, QUEUE);
  };
  if (!d.citation) return null;
  return (
    <>
      {!changing && (
        <button
          type="button"
          className={css.quiet}
          aria-label={`Change ${d.citation}`}
          disabled={act.busy}
          onClick={() => {
            setChanging(true);
            setReplacement(d.citation ?? '');
          }}
        >
          Change
        </button>
      )}
      {d.attached && (
        <button type="button" className={css.quiet} aria-label={`Detach ${d.citation}`} disabled={act.busy} onClick={() => void act.run(() => qa.queueDetachDocument(task, d.citation as string).then(() => `${d.citation} is off the task.`), QUEUE)}>
          Detach
        </button>
      )}
      {changing && (
        <div className={css.column} style={{ flexBasis: '100%' }}>
          <Field label="The document it should be (house/<house>:doc/<path> for the house's)" value={replacement} onChange={(e) => setReplacement(e.target.value)} />
          <div className={css.row}>
            <button type="button" className={css.primary} disabled={act.busy || !replacement.trim() || replacement.trim() === d.citation} onClick={change}>
              Change it
            </button>
            <button type="button" className={css.quiet} onClick={() => setChanging(false)}>
              Cancel
            </button>
          </div>
        </div>
      )}
      {/* Said where it was asked (the witness, 2026-11-25: a refusal at the section's foot read as nothing happening). */}
      {act.said && (
        <div style={{ flexBasis: '100%' }}>
          <Said said={act.said} />
        </div>
      )}
    </>
  );
}

/** Add a document (sunna#91): a citation and its role, an empty slot filled, otherwise attached as a source. */
function AddDocument({ task, documents }: { task: number; documents: QueueDocument[] }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [adding, setAdding] = useState(false);
  const [citation, setCitation] = useState('');
  const choices = roleChoices(documents);
  const [role, setRole] = useState('');
  const picked = choices.find((c) => c.role === role) ?? choices[0];
  const add = () =>
    void act.run(
      () =>
        (picked.fills ? qa.queueFillSlot(task, picked.role, citation.trim()) : qa.queueAttachDocument(task, citation.trim(), picked.role)).then(() => {
          setCitation('');
          setAdding(false);
          return `${citation.trim()} is on task #${task} as ${picked.fills ? `its ${picked.role}` : 'a source'}.`;
        }),
      QUEUE,
    );
  return adding ? (
    <div className={css.column}>
      <Field label="Its citation (lily:design/x.md, house/<house>:doc/<path>)" value={citation} onChange={(e) => setCitation(e.target.value)} />
      <Select label="As" value={picked.role} onChange={setRole}>
        {choices.map((c) => (
          <option key={c.role} value={c.role}>
            {c.label}
          </option>
        ))}
      </Select>
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || !citation.trim()} onClick={add}>
          Add it
        </button>
        <button type="button" className={css.quiet} onClick={() => setAdding(false)}>
          Cancel
        </button>
      </div>
      <Said said={act.said} />
    </div>
  ) : (
    <div>
      <button type="button" className={css.quiet} onClick={() => setAdding(true)}>
        + Add a document
      </button>
      <Said said={act.said} />
    </div>
  );
}
