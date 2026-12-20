import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import type { BacklogEntry, BacklogFinished, QueueCard, QueueOverview, QueueTask } from '../../api/types';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { saidOf } from '../settings/logic';
import { dropBefore, flip, moveEntry, moveTask, toArranged, toBatch, type Entries, type Move } from './backlogMoves';
import { actName, backlogFor, holdersOf, isPrCitation, mergeGate, mergeWait, nameOf, standingOf, stepStatus, type Names, type ShownEntry } from './queueText';
import { DependencySort } from './DependencySort';
import { BatchControls, Classification } from './Classification';
import { AttachPr } from './AttachPr';
import * as w from './work.css';
import { backlogArrangementKey, useQueueSpace } from './queueSpace';
import { useWorkNav, workPath, workHref } from './workRoutes';


/**
 * The backlog (sunna#103; the witness, 2026-11-24, the queue mocks'
 * Backlog board): the house's work in priority order, each entry a
 * numbered batch or a task in no batch, open or closed, the top always
 * open. Lines work only what is open. A witness reorders by dragging a
 * row's handle (touch too) or from its ⋯ menu, moves a task between
 * batches, opens and closes entries and makes batches; a resident reads
 * it. What finished lists below, newest first.
 *
 * It is the queue for everyone (the witness, 2026-11-29: "everyone
 * should get their view batched and ordered with the backlog ui"):
 * `whose` narrows it to the tasks a person holds unfinished work in,
 * each row saying whether it is their move or theirs later, and
 * `project` to one project; a narrowed view keeps the whole backlog's
 * ranks and is read-only, the arranging done from everyone's.
 */
export function Backlog({ overview: q, names, cards, whose = 'all', project = '' }: { overview: QueueOverview; names: Names; cards: QueueCard[]; whose?: string; project?: string }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const KEY = [...QUEUE, 'backlog'];
  const backlog = useQuery({ queryKey: KEY, queryFn: qa.queueBacklog });
  const [entries, setEntries] = useState<Entries | null>(null);
  const [sorting, setSorting] = useState<number | null>(null);
  const narrowed = whose !== 'all' || project !== '';
  const witness = q.me.startsWith('witness:') && !narrowed;
  const act = useAct();

  useEffect(() => {
    if (backlog.data) setEntries(backlog.data.entries);
  }, [backlog.data]);

  const queries = useQueryClient();
  const arrange = useMutation({
    mutationKey: backlogArrangementKey(QUEUE),
    scope: { id: JSON.stringify(backlogArrangementKey(QUEUE)) },
    mutationFn: (next: Entries) => qa.queueArrange(toArranged(next), backlog.data?.revision),
    onError: () => setEntries(backlog.data?.entries ?? null),
    onSettled: () => queries.invalidateQueries({ queryKey: QUEUE }),
  });

  const change = (next: Entries) => {
    if (queries.isMutating({ mutationKey: backlogArrangementKey(QUEUE) })) return;
    setEntries(next);
    arrange.mutate(next);
  };

  if (backlog.isPending || !entries) return <p className={css.note}>Reading…</p>;
  if (backlog.isError) return <p className={css.note}>The backlog could not be read.</p>;

  const byNumber = new Map(q.tasks.map((t) => [t.number, t]));
  const batches = entries.filter((e): e is Extract<BacklogEntry, { kind: 'batch' }> => e.kind === 'batch');
  const shown = backlogFor(entries, byNumber, cards, whose, project);
  const person = whose === 'all' ? null : whose === q.me ? 'you' : nameOf(names, whose);
  // What finished, narrowed alike: by project, and to a person's own tasks.
  const finished = (backlog.data?.finished ?? []).filter((f) => {
    const t = byNumber.get(f.number);
    return (!project || t?.project === project) && (whose === 'all' || holdersOf(whose).includes(t?.owner ?? ''));
  });

  return (
    <div className={css.column}>
      <p className={css.note}>
        {narrowed
          ? `The house's order${person ? `, narrowed to ${person === 'you' ? 'your' : `${person}'s`} tasks` : ''}${project ? ' in one project' : ''}. Ranks are the whole backlog's; it is arranged from Everyone.`
          : `The house's work in priority order. Lines work only what is open; the first entry with live work is always open.${witness ? ' Drag a row by its handle, or use its ⋯ menu.' : ''}`}
      </p>
      {witness && <NewBatch entries={entries} tasks={byNumber} onMade={change} act={act} />}
      {arrange.isPending && <p role="status" className={css.note}>Saving backlog…</p>}
      {arrange.isError && <Said said={{ text: saidOf(arrange.error), refused: true }} />}
      <Said said={act.said} />
      {shown.length === 0 && <p className={css.note}>{person ? `Nothing in the backlog waits on ${person === 'you' ? 'you' : person}.` : 'Nothing is open in the house queue.'}</p>}
      <Rows labels={q.labels} entries={entries} shown={shown} tasks={byNumber} batches={batches} cards={cards} names={names} witness={witness} whose={whose} person={person} onChange={change} narrowed={narrowed} saving={arrange.isPending} onSort={setSorting} />
      {sorting !== null && !narrowed && (
        <DependencySort batch={sorting} witness={witness} tasks={byNumber} names={names} last={batches.find((b) => b.number === sorting)?.last_sort} onClose={() => setSorting(null)} />
      )}
      <Finished finished={finished} tasks={byNumber} />
    </div>
  );
}

type Batch = Extract<BacklogEntry, { kind: 'batch' }>;

/** The four moves, the same for a task and a batch. */
const MOVES: [Move, string][] = [
  ['top', 'Top'],
  ['up', 'Up'],
  ['down', 'Down'],
  ['bottom', 'Bottom'],
];

function Rows({
  labels,
  entries,
  shown,
  tasks,
  batches,
  cards,
  names,
  witness,
  whose,
  person,
  narrowed,
  saving,
  onSort,
  onChange,
}: {
  labels: QueueOverview['labels'];
  entries: Entries;
  shown: ShownEntry[];
  tasks: Map<number, QueueTask>;
  batches: Batch[];
  cards: QueueCard[];
  names: Names;
  witness: boolean;
  whose: string;
  person: string | null;
  narrowed: boolean;
  saving: boolean;
  onSort: (batch: number) => void;
  onChange: (next: Entries) => void;
}) {
  const [menu, setMenu] = useState<number | null>(null);
  const [drag, setDrag] = useState<{ n: number; over: number | null } | null>(null);
  const root = useRef<HTMLDivElement>(null);

  // The task under the pointer, read off the rows, for a drag that works by touch as well as mouse.
  const under = (x: number, y: number): number | null => {
    const el = document.elementFromPoint(x, y)?.closest('[data-task]');
    return el && root.current?.contains(el) ? Number(el.getAttribute('data-task')) : null;
  };

  const handle = (n: number) =>
    witness ? (
      <button
        type="button"
        className={w.handle}
        aria-label={`Drag task #${n}`}
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId);
          setDrag({ n, over: null });
        }}
        onPointerMove={(e) => drag && setDrag({ n: drag.n, over: under(e.clientX, e.clientY) })}
        onPointerUp={(e) => {
          const target = under(e.clientX, e.clientY);
          if (drag && target !== null && target !== drag.n) onChange(dropBefore(entries, drag.n, target));
          setDrag(null);
        }}
        onPointerCancel={() => setDrag(null)}
      >
        <svg width="14" height="18" viewBox="0 0 14 18" fill="currentColor" aria-hidden="true">
          <circle cx="4" cy="3" r="1.6" />
          <circle cx="10" cy="3" r="1.6" />
          <circle cx="4" cy="9" r="1.6" />
          <circle cx="10" cy="9" r="1.6" />
          <circle cx="4" cy="15" r="1.6" />
          <circle cx="10" cy="15" r="1.6" />
        </svg>
      </button>
    ) : null;

  const row = (n: number, rank: string, loose: { i: number; e: BacklogEntry } | null) => {
    const t = tasks.get(n);
    const now = cards.filter((c) => c.task === n && t && c.layer === t.open_layer && (c.view === 'ready' || c.view === 'active' || c.view === 'blocked'));
    const step = now[0];
    // An approved or waived merge's review says what it waits on (sunna#118, #140, #180).
    const status = step ? `${actName(step)} · ${nameOf(names, step.assignee)} · ${mergeWait(step, names) ?? stepStatus(step)}` : 'between steps';
    // A person's view says where they stand in it.
    const standing = person ? standingOf(t, cards, holdersOf(whose)) : null;
    const theirs = person === 'you' ? 'Your' : `${person}'s`;
    return (
      <div key={n} data-task={n} className={`${w.backlogRow} ${drag?.over === n ? w.backlogTarget : ''}`}>
        {handle(n)}
        <span className={w.backlogRank}>{rank}</span>
        <div className={css.column} style={{ flex: 1, minWidth: 0, gap: 4 }}>
          <TaskLink n={n} title={t?.title ?? `Task #${n}`} />
          {t && <Classification task={t} labels={labels} names={names}/>}
          <span className={w.meta}>
            #{n} · {t?.project ?? ''}
          </span>
          <span className={css.note}>{status}</span>
          {/* Its place in the one order, in the order's own words (sunna#143). */}
          {step?.explanation && <span className={w.meta}>{step.explanation}</span>}
          {/* Why the platform has not merged its pull request yet (sunna#182). */}
          {step && mergeGate(step) && <span className={w.meta}>{mergeGate(step)}</span>}
          {/* Waiting on a merge it cannot see (sunna#140): the attach right here. */}
          {step?.awaiting_merge && !isPrCitation(step.artifact) && <AttachPr task={n} a={{ ...step, act_id: step.act }} />}
          {standing && <span className={standing === 'move' ? w.standingMove : w.standingLater}>{standing === 'move' ? `${theirs} move` : `${theirs} later`}</span>}
          {menu === n && witness && <Menu n={n} entries={entries} batches={batches} inBatch={loose === null} onChange={onChange} />}
        </div>
        <div className={css.column} style={{ alignItems: 'flex-end', gap: 6 }}>
          {loose && <OpenPill entry={loose.e} onFlip={witness ? () => onChange(flip(entries, loose.i)) : undefined} />}
          {witness && (
            <button type="button" className={w.handle} aria-label={`Move task #${n}`} aria-expanded={menu === n} onClick={() => setMenu(menu === n ? null : n)}>
              ⋯
            </button>
          )}
        </div>
      </div>
    );
  };

  return (
    <div ref={root} className={css.column} style={{ gap: 12 }}>
      {shown.map(({ entry: e, i, rank, tasks: rows }) => {
        const closed = !(e.open || e.top);
        if (e.kind === 'task') {
          return (
            <div key={`t${e.number}`} className={closed ? w.backlogClosed : undefined}>
              {row(e.number, rank, { i, e })}
            </div>
          );
        }
        return (
          <section key={`b${e.number}`} aria-label={`Batch ${e.number}`} className={`${w.backlogBatch} ${closed ? w.backlogClosed : w.backlogOpen}`}>
            <div className={w.backlogHead}>
              <span>
                <span className={w.backlogRank}>{rank}</span> <strong>Batch {e.number}</strong>
                {e.name ? ` · ${e.name}` : ''}
              </span>
              <OpenPill entry={e} onFlip={witness ? () => onChange(flip(entries, i)) : undefined} />
            </div>
            {e.tasks.length > 0 && (
              <div className={css.row}>
                <button type="button" className={css.secondary} disabled={narrowed || saving} onClick={() => onSort(e.number)}>
                  Sort by dependencies
                </button>
                {narrowed && <span className={css.note}>Clear filters to reorder</span>}
              </div>
            )}
            {witness && (
              <div className={css.row} role="group" aria-label={`Move Batch ${e.number}`}>
                {MOVES.map(([how, word]) => (
                  <button key={how} type="button" className={css.secondary} onClick={() => onChange(moveEntry(entries, i, how))}>
                    {word}
                  </button>
                ))}
              </div>
            )}
            {e.rule && <p className={css.meta}>Computed · {e.rule} · {e.saved_by && nameOf(names,e.saved_by)} · {e.saved_at && new Date(e.saved_at).toLocaleString()} {e.retired?.map(l => l + ' (retired)').join(', ')}</p>}
            {!e.tasks.length && <span className={css.note}>No live tasks</span>}
            {witness && <BatchControls batch={e.number} rule={e.rule ?? ''}/>}
            {rows.map((t) => row(t.n, t.rank, null))}
          </section>
        );
      })}
    </div>
  );
}

function TaskLink({ n, title }: { n: number; title: string }) {
  const nav = useWorkNav();
  return (
    <a
      href={workHref(workPath.task(n))}
      onClick={(e) => {
        e.preventDefault();
        nav(workPath.task(n));
      }}
      style={{ fontWeight: 600, fontSize: 15, lineHeight: '20px' }}
    >
      {title}
    </a>
  );
}

function OpenPill({ entry, onFlip }: { entry: BacklogEntry; onFlip?: () => void }) {
  const word = entry.top ? 'Open · top' : entry.open ? 'Open' : 'Closed';
  return (
    <button type="button" className={w.pill} aria-pressed={entry.open || entry.top} disabled={entry.top || !onFlip} onClick={onFlip}>
      {word}
    </button>
  );
}

function Menu({ n, entries, batches, inBatch, onChange }: { n: number; entries: Entries; batches: Batch[]; inBatch: boolean; onChange: (next: Entries) => void }) {
  const current = batches.find((b) => b.tasks.includes(n));
  const mine = current?.number ?? null;
  return (
    <div className={w.backlogMenu}>
      <div className={css.row}>
        {MOVES.map(([how, word]) => (
          <button key={how} type="button" className={css.secondary} onClick={() => onChange(moveTask(entries, n, how))}>
            {word}
          </button>
        ))}
      </div>
      {current?.rule ? <span className={css.note}>Membership is computed</span> : <>
      <span className={css.note}>{inBatch ? 'Its batch' : 'Batch'}</span>
      <div className={w.segmented}>
        {batches.filter(b => !b.rule).map((b) => (
          <button key={b.number} type="button" className={w.pill} aria-pressed={mine === b.number} onClick={() => onChange(toBatch(entries, n, b.number))}>
            Batch {b.number}
          </button>
        ))}
        <button type="button" className={w.pill} aria-pressed={mine === null} onClick={() => mine !== null && onChange(toBatch(entries, n, null))}>
          No batch
        </button>
      </div></>}
    </div>
  );
}

/** A new numbered batch: a name (optional), its tasks, where it goes, and whether it opens now. */
function NewBatch({ entries, tasks, onMade, act }: { entries: Entries; tasks: Map<number, QueueTask>; onMade: (next: Entries) => void; act: ReturnType<typeof useAct> }) {
  const { api: qa } = useQueueSpace();
  const [shown, setShown] = useState(false);
  const [computed, setComputed] = useState(false);
  const [name, setName] = useState('');
  const [picked, setPicked] = useState<number[]>([]);
  const [top, setTop] = useState(false);
  const [open, setOpen] = useState(false);
  const live = entries.flatMap((e) => (e.kind === 'task' ? [e.number] : e.rule ? [] : e.tasks));

  if (!shown)
    return (
      <div>
        <button type="button" className={css.secondary} onClick={() => setShown(true)}>
          New batch
        </button>
      </div>
    );

  const make = () =>
    void act.run(async () => {
      const { number } = await qa.queueMakeBatch(name.trim() || null);
      const rest = picked.reduce((acc, n) => toBatch(acc, n, null).filter((e) => !(e.kind === 'task' && e.number === n)), entries);
      const batch: BacklogEntry = { kind: 'batch', number, name: name.trim() || null, open, top: false, tasks: picked };
      onMade(top ? [batch, ...rest] : [...rest, batch]);
      setShown(false);
      setName('');
      setPicked([]);
      return `Batch ${number} made.`;
    });

  return (
    <div className={w.backlogBatch}>
      <Field label="Name (optional)" value={name} onChange={(e) => setName(e.target.value)} />
      <label className={css.check}>
        <input type="checkbox" checked={computed} onChange={(e) => setComputed(e.target.checked)} />
        Build by rule
      </label>
      {computed ? <BatchControls key={String(top)} top={top} open={open} name={name} done={() => { setShown(false); setName(''); setPicked([]); }}/> : <>
      <span className={css.note}>Its tasks</span>
      {live.map((n) => (
        <label key={n} className={css.check}>
          <input type="checkbox" checked={picked.includes(n)} onChange={(e) => setPicked(e.target.checked ? [...picked, n] : picked.filter((x) => x !== n))} />#{n} {tasks.get(n)?.title ?? ''}
        </label>
      ))}</>}
      <label className={css.check}>
        <input type="checkbox" checked={top} onChange={(e) => setTop(e.target.checked)} />
        At the top (else at the bottom)
      </label>
      <label className={css.check}>
        <input type="checkbox" checked={open} onChange={(e) => setOpen(e.target.checked)} />
        Open it now
      </label>
      <div className={css.row}>
        {!computed && <button type="button" className={css.primary} disabled={act.busy} onClick={make}>
          Make the batch
        </button>}
        <button type="button" className={css.secondary} onClick={() => setShown(false)}>
          Cancel
        </button>
      </div>
    </div>
  );
}

/** What happened to a finished task (sunna#147): its closed line, else its status. */
function closedWords(t: QueueTask | undefined, status: string | undefined): string {
  if (t?.closed) return ` · ${t.closed}`;
  return status === 'dropped' ? ' (dropped)' : '';
}

function Finished({ finished, tasks }: { finished: BacklogFinished[]; tasks: Map<number, QueueTask> }) {
  const [count,setCount] = useState(30);
  if (finished.length === 0) return null;
  return (
    <section aria-label="Finished" className={css.column} style={{ gap: 8, paddingTop: 12 }}>
      <h2 className={w.section}>Finished · newest first</h2>
      {finished.slice(0, count).map((f) => (
        <div key={`${f.kind}${f.number}`} className={w.finishedRow}>
          <span className={w.finishedWhen}>{new Date(f.at).toLocaleString([], { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' })}</span>
          <span>
            {`#${f.number} ${tasks.get(f.number)?.title ?? ''}${closedWords(tasks.get(f.number), f.status)}${f.batch ? ` · in Batch ${f.batch}${f.batch_deleted ? ' (deleted)' : ''}` : ''}`}
          </span>
        </div>
      ))}
      {finished.length > count && <button type="button" className={css.secondary} onClick={() => setCount(count+30)}>Show more</button>}
    </section>
  );
}
