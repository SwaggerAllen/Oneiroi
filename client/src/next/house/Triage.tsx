import { QueueCopy } from './SpaceCopy';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router';
import { api, type TriageAcceptResults, type TriageEntry, type TriageDecided } from '../../api/client';
import type { BacklogEntry, QueueOverview, QueueTask } from '../../api/types';
import { useNavMemory, barKey } from '../state/nav';
import { parsePlace } from '../state/routes';
import { useAction, type Said as SaidValue } from '../state/useAction';
import { Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { PriorityOptions } from './Classification';
import { nameOf, priorityWords, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import { acceptWarning, decidedLine, earlierWorkSteps, filedLine, foldMoves, holdsLine, requirementsLine, sourceLine, sourceOf, waitsLine } from './triageText';
import * as w from './work.css';
import { useWorkNav, WORK_BAR, workHref, workPath } from './workRoutes';

/**
 * Triage (client#44, sunna/queue#13; screen:next-house): every task an
 * agent filed that nobody has decided yet, inside Work's Backlog at its
 * own address, `#/work/triage`, never a fifth tab and never among the
 * backlog's rows. The house's queue alone: a succession's has neither the
 * view nor the link. Read from the triage route and read again on the
 * household's channel's queue notice, as every Work page is: pushed,
 * never polled.
 */

type Filing = { batch?: number | null; labels?: string[] };
/** The task's own filing, as the overview carries it: its filer's proposals. */
const filingOf = (t: QueueTask | undefined): Filing => ((t as (QueueTask & { filing?: Filing | null }) | undefined)?.filing ?? {}) as Filing;

type Batch = Extract<BacklogEntry, { kind: 'batch' }>;

/** Triage's read: the last seven days' decisions, or all of them. */
function useTriage(all = false, enabled = true) {
  const { key: QUEUE, space } = useQueueSpace();
  return useQuery({ queryKey: [...QUEUE, 'triage', all ? 'all' : 'week'], queryFn: () => api.queueTriage(all), enabled: enabled && space.kind === 'house' });
}

const isWitness = (q: QueueOverview) => q.me.startsWith('witness:');

/** Work's header (client#44): how many tasks are in triage, and how many of them hold a step; it opens Triage. */
export function TriageCount({ overview: q }: { overview: QueueOverview }) {
  const triage = useTriage(false, isWitness(q));
  const nav = useWorkNav();
  if (!triage.data) return null;
  const { count, holding } = triage.data;
  return (
    <a
      className={w.pill}
      href={workHref(workPath.triage())}
      onClick={(e) => {
        e.preventDefault();
        nav(workPath.triage());
      }}
    >
      {count} in triage · {holding} {holding === 1 ? 'holds' : 'hold'} a step
    </a>
  );
}

/** The Backlog's one link to Triage (client#44), carrying the in-triage count, until T204's backlog tabs take its place. */
export function TriageLink({ overview: q }: { overview: QueueOverview }) {
  const triage = useTriage(false, isWitness(q));
  const nav = useWorkNav();
  if (!triage.data) return null;
  return (
    <p className={css.note}>
      <a
        className={css.linkButton}
        href={workHref(workPath.triage())}
        onClick={(e) => {
          e.preventDefault();
          nav(workPath.triage());
        }}
      >
        Triage · {triage.data.count}
      </a>{' '}
      Filed by agents and not yet decided; not in the backlog until accepted.
    </p>
  );
}

/** The Backlog as it was left: its address with its query, from Work's bar's memory. */
function backlogLeft(): string {
  const stack = useNavMemory.getState().stacks[barKey(WORK_BAR, 'backlog')] ?? [];
  for (let i = stack.length - 1; i >= 0; i--) if (stack[i] === '' || stack[i].startsWith('?')) return stack[i];
  return '';
}

/** Triage's plain way back (client#44, sunna/queue#15 example 95): to the Backlog with its query. */
function TriageBack() {
  const nav = useWorkNav();
  const navigate = useNavigate();
  const back = () => {
    const idx = (window.history.state as { idx?: unknown } | null)?.idx;
    const before = typeof idx === 'number' && idx > 0 ? useNavMemory.getState().entries[idx - 1] : undefined;
    const place = before ? parsePlace(before) : null;
    // The page before was the Backlog: the browser's own back, its query with it.
    if (place && place.at === 'work' && place.path === '') void navigate(-1);
    else nav(backlogLeft());
  };
  return (
    <nav className={w.backBar} aria-label="Back">
      <button type="button" className={css.back} onClick={back}>
        ‹ Backlog
      </button>
    </nav>
  );
}

export function TriageView({ overview: q, names }: { overview: QueueOverview; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const [params, setParams] = useSearchParams();
  const all = params.get('all') === 'true';
  const triage = useTriage(all);
  const backlog = useQuery({ queryKey: [...QUEUE, 'backlog'], queryFn: qa.queueBacklog });
  const [selected, setSelected] = useState<number[]>([]);
  const [results, setResults] = useState<Record<number, SaidValue>>({});
  const batches = (backlog.data?.entries ?? []).filter((e): e is Batch => e.kind === 'batch' && !e.rule);
  const tasks = new Map(q.tasks.map((t) => [t.number, t]));
  const showAll = (on: boolean) => {
    const next = new URLSearchParams(params);
    if (on) next.set('all', 'true');
    else next.delete('all');
    setParams(next, { replace: true });
  };
  const took = (r: TriageAcceptResults) => {
    setResults((was) => ({ ...was, ...Object.fromEntries(r.results.map((x) => [x.task, x.ok ? { text: `#${x.task} is accepted into the backlog.`, refused: false } : { text: x.error ?? 'Refused.', refused: true }])) }));
    setSelected((s) => s.filter((n) => !r.results.some((x) => x.ok && x.task === n)));
  };

  const open = triage.data?.open ?? [];
  const picked = open.filter((e) => selected.includes(e.number));
  return (
    <>
      <TriageBack />
      <div className={w.top}>
        <h1 className={w.pageTitle}>Triage</h1>
        {triage.data && (
          <span className={w.meta}>
            {triage.data.count} in triage · {triage.data.holding} {triage.data.holding === 1 ? 'holds' : 'hold'} a step
          </span>
        )}
      </div>
      <p className={css.note}>Every task an agent filed that nobody has decided yet: those holding a step first, then the rest, oldest first in each. Each is accepted into the backlog, folded back into the step it came from, or dropped with a reason.</p>
      {triage.isPending && <p className={css.note}>Reading…</p>}
      {triage.isError && <p className={css.refused}>Triage could not be read.</p>}
      {triage.data && open.length === 0 && <p className={css.note}>Nothing is in triage.</p>}
      {picked.length > 1 && (
        <section aria-label="Accept the selected" className={w.backlogBatch}>
          <h2 className={css.subheading}>Accept {picked.length} together</h2>
          <AcceptForm entries={picked} overview={q} tasks={tasks} batches={batches} onResults={took} />
        </section>
      )}
      <div className={css.column} style={{ gap: 12 }}>
        {open.map((e) => (
          <TriageCard
            key={e.number}
            entry={e}
            overview={q}
            names={names}
            tasks={tasks}
            batches={batches}
            selected={selected.includes(e.number)}
            onSelect={(on) => setSelected((s) => (on ? [...s, e.number] : s.filter((n) => n !== e.number)))}
            said={results[e.number] ?? null}
            onResults={took}
          />
        ))}
      </div>
      {triage.data && <Decided decided={triage.data.decided} all={all} names={names} onAll={showAll} />}
    </>
  );
}

type Form = 'accept' | 'fold' | 'drop' | null;

function TriageCard({
  entry: e,
  overview: q,
  names,
  tasks,
  batches,
  selected,
  onSelect,
  said,
  onResults,
}: {
  entry: TriageEntry;
  overview: QueueOverview;
  names: Names;
  tasks: Map<number, QueueTask>;
  batches: Batch[];
  selected: boolean;
  onSelect: (on: boolean) => void;
  said: SaidValue;
  onResults: (r: TriageAcceptResults) => void;
}) {
  const [form, setForm] = useState<Form>(null);
  const source = sourceOf(e, tasks.get(e.number)?.source_task);
  const waits = waitsLine(e);
  const sourceWords = sourceLine(e, source);
  const toggle = (f: Exclude<Form, null>) => setForm(form === f ? null : f);
  const decision = (f: Exclude<Form, null>, label: string, why: string | null) => (
    <span className={css.column} style={{ gap: 2 }}>
      <button type="button" className={css.secondary} disabled={why !== null} aria-expanded={form === f} onClick={() => toggle(f)}>
        {label}
      </button>
      {why !== null && <span className={w.meta}>{why}</span>}
    </span>
  );
  return (
    <section aria-label={`Triage #${e.number}`} className={w.card}>
      <div className={w.cardHead}>
        <a className={w.cardTitle} href={workHref(workPath.task(e.number))}>
          {e.title}
        </a>
        <span className={w.number}>#{e.number}</span><QueueCopy kind="task" target={e.number} />
      </div>
      <span className={w.meta}>{filedLine(e, names)}</span>
      <span className={css.note}>{e.outcome}</span>
      <span>{holdsLine(e, names)}</span>
      {e.named && !e.attached && <span className={w.meta}>{e.named}</span>}
      {waits && <span className={css.note}>{waits}</span>}
      {sourceWords && <span className={css.note}>{sourceWords}</span>}
      <span className={w.meta}>{requirementsLine(e)}</span>
      {e.priority ? <span className={w.meta}>Priority {priorityWords(e.priority)}</span> : null}
      {e.mark && <span className={w.blocked}>marked questionable{e.mark.question ? `: ${e.mark.question}` : ''}</span>}
      <div className={css.row} role="group" aria-label={`Decide #${e.number}`}>
        {e.actions.accept === null && (
          <label className={css.check}>
            <input type="checkbox" checked={selected} onChange={(x) => onSelect(x.target.checked)} />
            Select
          </label>
        )}
        {decision('accept', 'Accept', e.actions.accept)}
        {decision('fold', 'Fold back', e.actions.fold)}
        {decision('drop', 'Drop', e.actions.drop)}
      </div>
      {form === 'accept' && <AcceptForm entries={[e]} overview={q} tasks={tasks} batches={batches} onResults={onResults} />}
      {form === 'fold' && e.attached && <FoldForm entry={e} names={names} />}
      {form === 'drop' && <DropForm entry={e} source={source} />}
      <Said said={said} />
    </section>
  );
}

/**
 * Accept (sunna/backlog#12, client#60): one batch, the labels (each
 * prefilled from the filer's proposals, at least one), the priority
 * where the server offers it to the reader (prefilled from the task's
 * own; for several, left as each one's own unless one is picked), and for
 * one task its source's wait as a box only the source's owner or a
 * witness changes, a clear needing its note; before the decision, what
 * the batch does with it. Several selected are accepted together, each
 * refusal on its own task.
 */
function AcceptForm({ entries, overview: q, tasks, batches, onResults }: { entries: TriageEntry[]; overview: QueueOverview; tasks: Map<number, QueueTask>; batches: Batch[]; onResults: (r: TriageAcceptResults) => void }) {
  const { key: QUEUE } = useQueueSpace();
  const act = useAction(QUEUE);
  const one = entries.length === 1 ? entries[0] : null;
  const proposed = one ? (filingOf(tasks.get(one.number)).labels ?? tasks.get(one.number)?.labels ?? []) : [];
  const proposedBatch = one ? filingOf(tasks.get(one.number)).batch ?? tasks.get(one.number)?.batch ?? null : null;
  const [batch, setBatch] = useState(proposedBatch && batches.some((b) => b.number === proposedBatch) ? String(proposedBatch) : '');
  const [labels, setLabels] = useState<string[]>(proposed);
  const source = one ? sourceOf(one, tasks.get(one.number)?.source_task) : null;
  const [waits, setWaits] = useState(one?.source_waits ?? false);
  // Offered only where the server says the reader may set each one's priority (sunna/queue#46).
  const priorityOffered = entries.every((x) => x.actions.priority === null);
  const ownPriority = one?.priority ? String(one.priority) : 'none';
  const [priority, setPriority] = useState(one ? ownPriority : '');
  const priorityGiven = priorityOffered && (one ? priority !== ownPriority : priority !== '');
  const [note, setNote] = useState('');
  const [template, setTemplate] = useState('');
  const pickedTemplate = q.templates.find((t) => t.name === template) ?? null;
  const sourceOwner = source !== null ? tasks.get(source)?.owner : undefined;
  // The source's owner or a witness ticks or clears it; anyone else sees it and leaves it (sunna/queue#11).
  const mayChange = isWitness(q) || (sourceOwner !== undefined && sourceOwner === q.me);
  const clearing = one !== null && one.source_waits && !waits;
  const known = Object.entries(q.labels ?? {})
    .filter(([, l]) => !l.retired)
    .map(([name]) => name);
  const choices = [...known, ...proposed.filter((l) => !known.includes(l))];
  const chosen = batches.find((b) => String(b.number) === batch) ?? null;
  const send = () =>
    void act.run(async () => {
      const r = await api.queueTriageAccept({
        tasks: entries.map((x) => x.number),
        batch: chosen ? chosen.number : null,
        labels,
        ...(priorityGiven ? { priority } : {}),
        ...(pickedTemplate ? { template: pickedTemplate.name } : {}),
        ...(one && source !== null && mayChange ? { source_waits: waits, ...(clearing ? { note: note.trim() } : {}) } : {}),
      });
      onResults(r);
    });
  return (
    <div className={w.backlogMenu} role="group" aria-label={one ? `Accept #${one.number}` : 'Accept together'}>
      <Select label="Batch" value={batch} onChange={setBatch}>
        <option value="">No batch: a rule batch its labels match</option>
        {batches.map((b) => (
          <option key={b.number} value={String(b.number)}>
            Batch {b.number}
            {b.name ? ` · ${b.name}` : ''} ({b.open || b.top ? 'open' : 'closed'})
          </option>
        ))}
      </Select>
      <span className={css.note}>Labels (at least one)</span>
      <div className={w.segmented}>
        {choices.map((l) => (
          <label key={l} className={css.check}>
            <input type="checkbox" checked={labels.includes(l)} onChange={(x) => setLabels(x.target.checked ? [...labels, l] : labels.filter((y) => y !== l))} />
            {l}
            {proposed.includes(l) ? ' (proposed)' : ''}
          </label>
        ))}
      </div>
      {priorityOffered && (
        <Select label="Priority" value={priority} onChange={setPriority}>
          {!one && <option value="">Keep each one's own</option>}
          <PriorityOptions />
        </Select>
      )}
      {one && <span className={w.meta}>Layers: {one.template ? `template ${one.template}` : 'written by hand'}, confirmed by accepting.</span>}
      <Select label="Layers" value={template} onChange={setTemplate}>
        <option value="">Keep its layers</option>
        {q.templates.map((t) => (
          <option key={t.name} value={t.name}>
            {t.name}
            {t.title ? ` · ${t.title}` : ''}
          </option>
        ))}
      </Select>
      {pickedTemplate && <span className={w.meta}>{one ? 'The task is' : 'Each task is'} rebuilt on the {pickedTemplate.name} template as {one ? 'it is' : 'they are'} accepted.</span>}
      {one && source !== null && (
        <label className={css.check}>
          <input type="checkbox" checked={waits} disabled={!mayChange} onChange={(x) => setWaits(x.target.checked)} />#{source} waits on it
          {!mayChange ? ` (only #${source}'s owner or a witness changes this)` : ''}
        </label>
      )}
      {clearing && <TextArea cite label={`Why #${source} no longer waits on it (required)`} value={note} onChange={(x) => setNote(x.target.value)} />}
      <p className={w.warnNote}>{acceptWarning(chosen, !one, one?.number ?? null, source, waits)}</p>
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || labels.length === 0 || (clearing && note.trim() === '')} onClick={send}>
          {one ? `Accept #${one.number}` : `Accept ${entries.length}`}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/**
 * Fold back (sunna/queue#9): into the step it came from, the source's
 * outcome sent as read here so a changed one is refused; for a review
 * with no throwback, which earlier work step takes the work; each wait
 * the fold would move, said before it is made.
 */
function FoldForm({ entry: e, names }: { entry: TriageEntry; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAction(QUEUE);
  const source = e.attached?.task ?? 0;
  const page = useQuery({ queryKey: [...QUEUE, 'triage', 'source', source], queryFn: () => qa.queueTask(source) });
  const filing = useQuery({ queryKey: [...QUEUE, 'triage', 'filing', e.number], queryFn: () => qa.queueTask(e.number) });
  const [owing, setOwing] = useState('');
  const [note, setNote] = useState('');
  if (!page.data) return <p className={css.note}>{page.isError ? `#${source} could not be read.` : 'Reading its source…'}</p>;
  const review = e.holds?.type === 'review';
  const held = page.data.layers.flat().find((a) => a.act_id === e.attached?.act);
  const earlier = review && e.attached ? earlierWorkSteps(page.data.layers, e.attached.act) : [];
  const throwback = held?.throwback && earlier.some((a) => a.act_id === held.throwback) ? held.throwback : null;
  const noStep = review && earlier.length === 0;
  const needsPick = review && !throwback && owing === '';
  const moves = foldMoves(e, source, page.data.waits_on, filing.data?.waiting_tasks ?? []);
  const read = page.data.task.outcome;
  const send = () =>
    void act.run(async () => {
      await api.queueTriageFold(e.number, { owing: owing || null, read, ...(note.trim() ? { note: note.trim() } : {}) });
      return `#${e.number} is folded into #${source}.`;
    });
  return (
    <div className={w.backlogMenu} role="group" aria-label={`Fold back #${e.number}`}>
      <span className={css.note}>
        Into {e.attached?.act}, {holdsLine(e, names).replace(/^holds [^,]+, /, '')}. #{source}'s outcome as read now: {read}
      </span>
      {noStep && <span className={w.blocked}>No work step can take it: {e.attached?.act} has no earlier work step.</span>}
      {review && !noStep && (
        <Select label="Which earlier work step takes the work" value={owing} onChange={setOwing}>
          <option value="">{throwback ? `Its throwback, ${throwback}` : 'Pick one'}</option>
          {earlier.map((a) => (
            <option key={a.act_id} value={a.act_id}>
              {a.act_id} {a.name ?? a.type} · {nameOf(names, a.assignee)}
            </option>
          ))}
        </Select>
      )}
      {moves.length > 0 && (
        <ul aria-label="What the fold moves" className={w.docs}>
          {moves.map((m) => (
            <li key={m} className={css.note}>
              {m}
            </li>
          ))}
        </ul>
      )}
      <TextArea cite label="Note (optional)" value={note} onChange={(x) => setNote(x.target.value)} />
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || noStep || needsPick} onClick={send}>
          Fold back into #{source}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** Drop (sunna/queue#6): a reason, required; a source waiting on it is told first that dropping lets it go on. */
function DropForm({ entry: e, source }: { entry: TriageEntry; source: number | null }) {
  const { key: QUEUE } = useQueueSpace();
  const act = useAction(QUEUE);
  const [note, setNote] = useState('');
  const send = () =>
    void act.run(async () => {
      await api.queueTriageDrop(e.number, note.trim());
      return `#${e.number} is dropped.`;
    });
  return (
    <div className={w.backlogMenu} role="group" aria-label={`Drop #${e.number}`}>
      {e.source_waits && source !== null && <p className={w.warnNote}>#{source} waits on it: dropping it lets #{source} go on.</p>}
      <TextArea cite label="Why it is dropped (required)" value={note} onChange={(x) => setNote(x.target.value)} />
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || note.trim() === ''} onClick={send}>
          Drop #{e.number}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** Decided (sunna/queue#13): the last seven days, or all, each naming who decided. */
function Decided({ decided, all, names, onAll }: { decided: TriageDecided[]; all: boolean; names: Names; onAll: (on: boolean) => void }) {
  return (
    <section aria-label="Decided" className={css.column} style={{ gap: 8, paddingTop: 12 }}>
      <h2 className={w.section}>{all ? 'Decided · all' : 'Decided · last seven days'}</h2>
      {decided.length === 0 && <p className={css.note}>Nothing decided{all ? '' : ' in the last seven days'}.</p>}
      {decided.map((d) => (
        <div key={d.number} className={w.finishedRow}>
          <span>
            #{d.number} {d.title} · {decidedLine(d, names)}
          </span>
        </div>
      ))}
      <div>
        <button type="button" className={css.secondary} onClick={() => onAll(!all)}>
          {all ? 'The last seven days' : 'Show all'}
        </button>
      </div>
    </section>
  );
}
