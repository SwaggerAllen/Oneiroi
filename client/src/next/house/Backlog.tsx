import { useIsMutating, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import type { BacklogEntry, BacklogFinished, QueueCard, QueueOverview, QueueTask, ReviewEntry } from '../../api/types';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { saidOf } from '../settings/logic';
import { dropBefore, flip, moveEntry, moveTask, toArranged, toBatch, type Entries, type Move } from './backlogMoves';
import { actName, BACKLOG_NOTE, backlogFor, hasLabels, holdersOf, outsideBacklog, outsideWords, isPrCitation, mergeGate, mergeWait, nameOf, noteWords, REORDER_REASON, REORDER_WORDS, reviewTarget, reviewWords, SAVING, shownCount, standingOf, stepStatus, unpinned, UNSENT_WORDS, type Names, type ShownEntry } from './queueText';
import { DependencySort } from './DependencySort';
import { BatchControls, Classification } from './Classification';
import { AttachPr } from './AttachPr';
import * as w from './work.css';
import { backlogArrangementKey, settleArrangement, useQueueSpace } from './queueSpace';
import { useWorkNav, workPath, workHref } from './workRoutes';


/**
 * The backlog (sunna#264; the witness, 2026-11-24, the queue mocks'
 * Backlog board): the house's work in priority order, each entry a
 * numbered batch or a task in no batch, open or closed, the top always
 * open. Lines work only what is open. A witness reorders by dragging a
 * row's handle (touch too) or from its ⋯ menu, moves a task between
 * batches, opens and closes entries and makes batches; a resident reads
 * it. What finished lists on History, or below in a succession.
 *
 * It is the queue for everyone (the witness, 2026-11-29: "everyone
 * should get their view batched and ordered with the backlog ui"):
 * `whose` narrows it to the tasks a person holds unfinished work in,
 * each row saying whether it is their move or theirs later, and
 * `project` to one project, `labels` to tasks carrying every one and
 * `status` to tasks with an open-layer step in that view, or marked
 * questionable (screen:next-house, *Label and Status filters*). A filtered
 * view keeps the whole backlog's ranks and writes nothing: a witness's
 * arranging controls stay, each disabled with one reason line.
 */
export function Backlog({
  overview: q,
  names,
  cards,
  whose = 'all',
  project = '',
  labels = [],
  status = null,
}: {
  overview: QueueOverview;
  names: Names;
  cards: QueueCard[];
  whose?: string;
  project?: string;
  labels?: string[];
  status?: string | null;
}) {
  const { key: QUEUE, api: qa, space } = useQueueSpace();
  const KEY = [...QUEUE, 'backlog'];
  const backlog = useQuery({ queryKey: KEY, queryFn: qa.queueBacklog });
  // The viewer's reviews each card carries (client#182, sunna/queue#52): the house's queue alone has the route.
  const reviewEntries = useQuery({ queryKey: [...QUEUE, 'reviews'], queryFn: qa.queueReviewEntries, enabled: space.kind === 'house', retry: false });
  const reviews = byTask(reviewEntries.data?.entries ?? []);
  const [entries, setEntries] = useState<Entries | null>(null);
  const [sorting, setSorting] = useState<number | null>(null);
  // Who may arrange, and whether any filter is on, are two things: a filter disables the arranging, never hides it.
  const stepFiltered = labels.length > 0 || status !== null;
  const narrowed = whose !== 'all' || project !== '' || stepFiltered;
  const arranger = q.me.startsWith('witness:');
  const act = useAct();

  const byNumber = new Map(q.tasks.map((t) => [t.number, t]));
  const known = new Set(Object.keys(q.labels ?? {}));
  const filter = { labels, status, known };
  const all = entries ?? [];
  const shown = backlogFor(all, byNumber, cards, whose, project, filter);
  // What Label and Status narrow from: the same Whose and Project.
  const base = backlogFor(all, byNumber, cards, whose, project);
  const person = whose === 'all' ? null : whose === q.me ? 'you' : nameOf(names, whose);
  // What the count opens but the backlog does not hold (a task in triage, one a schedule opened), listed apart under waiting on input.
  const outside = outsideBacklog(all, byNumber, whose, project, filter);
  const words = noteWords({ narrowed, stepFiltered, arranger, person, project, labels, status, n: shownCount(shown), m: shownCount(base), outside: outside.length });
  const ready = !!entries && !backlog.isPending && !backlog.isError;

  const live = useFilterAnnouncement(JSON.stringify([whose, project, labels, status]), words, ready);
  // A sort sheet open when a filter comes on is put away (sunna#244: no sort while filtered).
  if (narrowed && sorting !== null) setSorting(null);
  useEffect(() => {
    if (backlog.data) setEntries(backlog.data.entries);
  }, [backlog.data]);

  const queries = useQueryClient();
  const arrangement = { mutationKey: backlogArrangementKey(QUEUE) };
  const arrange = useMutation({
    ...arrangement,
    scope: { id: JSON.stringify(backlogArrangementKey(QUEUE)) },
    mutationFn: (next: Entries) => qa.queueArrange(toArranged(next), backlog.data?.revision),
    onError: () => setEntries(backlog.data?.entries ?? null),
    // The answer is the backlog it wrote (sunna/backlog#14): set at once, so the next move names its revision; only the order's reads read again.
    onSettled: (data) => settleArrangement(queries, QUEUE, KEY, data?.backlog),
  });
  // Any arrangement saving, this list's or a sort's Apply: until it is read back, every arranging control is off.
  const saving = useIsMutating(arrangement) > 0;
  // A move that could not be sent is said, never dropped (screen:next-house).
  const [unsent, setUnsent] = useState(false);

  const change = (next: Entries) => {
    // Views only: nothing arranges while any filter is on, whatever control asked.
    if (narrowed || !arranger) return;
    if (queries.isMutating(arrangement)) {
      setUnsent(true);
      return;
    }
    setUnsent(false);
    setEntries(next);
    arrange.mutate(next);
  };

  if (backlog.isPending || !entries) return <>{live}<p className={css.note}>Reading…</p></>;
  if (backlog.isError) return <>{live}<p className={css.note}>The backlog could not be read.</p></>;

  const batches = entries.filter((e): e is Extract<BacklogEntry, { kind: 'batch' }> => e.kind === 'batch');
  // Each batch's tasks under Whose and Project, for "k of j shown" under Label or Status.
  const whole = new Map(base.flatMap((e) => (e.entry.kind === 'batch' ? [[e.entry.number, e.tasks.length] as const] : [])));
  // Anyone who sees an arranging control under a filter sees why it is disabled: a witness all of them, a resident the sort.
  const reason = narrowed && (arranger || shown.some((e) => e.entry.kind === 'batch' && e.entry.tasks.length > 0));

  return (
    <div className={css.column}>
      {live}
      <p id={BACKLOG_NOTE} className={css.note}>
        {words}
      </p>
      {reason && (
        <p id={REORDER_REASON} className={css.note}>
          {REORDER_WORDS}
        </p>
      )}
      {arranger && <NewBatch entries={entries} tasks={byNumber} onMade={change} act={act} locked={narrowed} saving={saving} />}
      {saving && (
        <p id={SAVING} role="status" className={css.note}>
          Saving backlog…
        </p>
      )}
      {unsent && <Said said={{ text: UNSENT_WORDS, refused: true }} />}
      {arrange.isError && <Said said={{ text: saidOf(arrange.error), refused: true }} />}
      <Said said={act.said} />
      {shown.length === 0 && !stepFiltered && <p className={css.note}>{person ? `Nothing in the backlog waits on ${person === 'you' ? 'you' : person}.` : 'Nothing is open in the house queue.'}</p>}
      <Rows
        labels={q.labels}
        entries={entries}
        shown={shown}
        tasks={byNumber}
        batches={batches}
        cards={cards}
        reviews={reviews}
        names={names}
        arranger={arranger}
        locked={narrowed}
        whole={stepFiltered ? whole : null}
        whose={whose}
        person={person}
        onChange={change}
        saving={saving}
        onSort={setSorting}
      />
      {outside.length > 0 && (
        <section aria-label="Outside the backlog" className={css.column} style={{ gap: 8, paddingTop: 12 }}>
          <h2 className={w.section}>Outside the backlog</h2>
          {outside.map((t) => (
            <div key={t.number} className={css.column} style={{ gap: 4 }}>
              <TaskLink n={t.number} title={t.title} />
              <Classification task={t} labels={q.labels} names={names} />
              <span className={w.meta}>
                #{t.number} · {t.project} · {outsideWords(t)}
              </span>
            </div>
          ))}
        </section>
      )}
      {sorting !== null && !narrowed && (
        <DependencySort batch={sorting} witness={arranger} tasks={byNumber} names={names} last={batches.find((b) => b.number === sorting)?.last_sort} onClose={() => setSorting(null)} />
      )}
      {space.kind !== 'house' && (
        <FinishedList overview={q} finished={backlog.data?.finished ?? []} whose={whose} project={project} labels={labels} status={status} history={false} />
      )}
    </div>
  );
}

// Read by a screen reader, never seen.
const HIDDEN = { position: 'absolute', width: 1, height: 1, overflow: 'hidden', clip: 'rect(0 0 0 0)', whiteSpace: 'nowrap' } as const;

/** An arranging control under a filter: still there and focusable, activating nothing, pointing to the reason (sunna#244, screen:next-house). */
const offWhen = (locked: boolean) => (locked ? { 'aria-disabled': true, 'aria-describedby': REORDER_REASON } : {});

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
  reviews,
  names,
  arranger,
  locked,
  whole,
  whose,
  person,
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
  reviews: Map<number, ReviewEntry[]>;
  names: Names;
  arranger: boolean;
  locked: boolean;
  whole: Map<number, number> | null;
  whose: string;
  person: string | null;
  saving: boolean;
  onSort: (batch: number) => void;
  onChange: (next: Entries) => void;
}) {
  const [menu, setMenu] = useState<number | null>(null);
  const [drag, setDrag] = useState<{ n: number; over: number | null } | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const off = offWhen(locked);
  // While an arrangement saves, every control that would arrange is off, pointing to the saving line: a move then is never taken and dropped.
  const busy = saving ? { disabled: true, 'aria-describedby': SAVING } : {};
  // A filter turned on with a menu open or a drag under way ends them: nothing may still write.
  if (locked && (menu !== null || drag !== null)) {
    setMenu(null);
    setDrag(null);
  }

  // The task under the pointer, read off the rows, for a drag that works by touch as well as mouse.
  const under = (x: number, y: number): number | null => {
    const el = document.elementFromPoint(x, y)?.closest('[data-task]');
    return el && root.current?.contains(el) ? Number(el.getAttribute('data-task')) : null;
  };

  const handle = (n: number) =>
    arranger ? (
      <button
        type="button"
        className={w.handle}
        aria-label={`Drag task #${n}`}
        {...off}
        {...busy}
        onPointerDown={(e) => {
          if (locked || saving) return;
          e.currentTarget.setPointerCapture(e.pointerId);
          setDrag({ n, over: null });
        }}
        onPointerMove={(e) => !locked && drag && setDrag({ n: drag.n, over: under(e.clientX, e.clientY) })}
        onPointerUp={(e) => {
          const target = under(e.clientX, e.clientY);
          if (!locked && drag && target !== null && target !== drag.n) onChange(dropBefore(entries, drag.n, target));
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
          <div className={w.backlogCardHead}>
            <TaskLink n={n} title={t?.title ?? `Task #${n}`} />
            <ReviewButton entries={reviews.get(n) ?? []} />
          </div>
          {t && <Classification task={t} labels={labels} names={names}/>}
          <span className={w.meta}>
            #{n} · {t?.project ?? ''}
          </span>
          <span className={css.note}>{status}</span>
          {/* Its place in the one order, in the order's own words (sunna#265). */}
          {step?.explanation && <span className={w.meta}>{step.explanation}</span>}
          {/* Why the platform has not merged its pull request yet (sunna#182). */}
          {step && mergeGate(step) && <span className={w.meta}>{mergeGate(step)}</span>}
          {/* Waiting on a merge it cannot see (sunna#140): the attach right here. */}
          {step?.awaiting_merge && !isPrCitation(step.artifact) && <AttachPr task={n} a={{ ...step, act_id: step.act }} />}
          {standing && <span className={standing === 'move' ? w.standingMove : w.standingLater}>{standing === 'move' ? `${theirs} move` : `${theirs} later`}</span>}
          {menu === n && arranger && !locked && <Menu n={n} entries={entries} batches={batches} inBatch={loose === null} saving={saving} onChange={onChange} />}
        </div>
        <div className={css.column} style={{ alignItems: 'flex-end', gap: 6 }}>
          {loose && <OpenPill entry={loose.e} locked={locked} saving={saving} onFlip={arranger ? () => onChange(flip(entries, loose.i)) : undefined} />}
          {arranger && (
            <button type="button" className={w.handle} aria-label={`Move task #${n}`} aria-expanded={menu === n && !locked} {...off} onClick={() => !locked && setMenu(menu === n ? null : n)}>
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
                {whole && rows.length < (whole.get(e.number) ?? 0) ? ` · ${rows.length} of ${whole.get(e.number)} shown` : ''}
              </span>
              <OpenPill entry={e} locked={locked} saving={saving} onFlip={arranger ? () => onChange(flip(entries, i)) : undefined} />
            </div>
            {e.tasks.length > 0 && (
              <div className={css.row}>
                <button type="button" className={css.secondary} {...off} {...busy} onClick={() => !locked && onSort(e.number)}>
                  Sort by dependencies
                </button>
              </div>
            )}
            {arranger && (
              <div className={css.row} role="group" aria-label={`Move Batch ${e.number}`}>
                {MOVES.map(([how, word]) => (
                  <button key={how} type="button" className={css.secondary} {...off} {...busy} onClick={() => !locked && onChange(moveEntry(entries, i, how))}>
                    {word}
                  </button>
                ))}
              </div>
            )}
            {e.rule && <p className={css.meta}>Computed · {e.rule} · {e.saved_by && nameOf(names,e.saved_by)} · {e.saved_at && new Date(e.saved_at).toLocaleString()} {e.retired?.map(l => l + ' (retired)').join(', ')}</p>}
            {!e.tasks.length && <span className={css.note}>No live tasks</span>}
            {arranger && <BatchControls batch={e.number} rule={e.rule ?? ''} locked={locked} />}
            {rows.map((t) => row(t.n, t.rank, null))}
          </section>
        );
      })}
    </div>
  );
}

/** The viewer's review entries by task, each task's in the order the server gave them. */
function byTask(entries: ReviewEntry[]): Map<number, ReviewEntry[]> {
  const out = new Map<number, ReviewEntry[]>();
  for (const e of entries) out.set(e.task, [...(out.get(e.task) ?? []), e]);
  return out;
}

/**
 * Where the card's Review button goes (client#182): for an entry the
 * document screen can display, that screen at the entry's revision, bound
 * to that activity, where its decision is submitted; for one read only on
 * its own page (another repository's pull request, an external page), the
 * very target its activity page's Review it opens, bound to that activity
 * too, through the same function. Only an entry the server says is hers
 * to submit now gets a button (sunna/queue#52).
 */
function reviewPath(e: Pick<ReviewEntry, 'act' | 'artifact' | 'revision' | 'readable'>): string {
  if (!e.readable) return workPath.reviewIt(e.artifact ?? '', e.act);
  const artifact = unpinned(e.artifact ?? '');
  return workPath.doc(e.revision ? `${artifact}@${e.revision}` : artifact, e.act);
}

/** The entry's line: its activity, its target and the commit, never wrapped. */
function EntryLine({ e }: { e: ReviewEntry }) {
  const sha = e.revision ? e.revision.slice(0, 7) : null;
  return (
    <span>
      {e.act} · {reviewTarget(e)}
      {sha && (
        <>
          {' @ '}
          <span className={w.hash}>{sha}</span>
        </>
      )}
    </span>
  );
}

/**
 * A card's one Review button (client#182): shown only when one of the
 * viewer's reviews on the task is hers to submit right now, by the
 * server's own check (sunna/queue#52), never a menu. With several, the
 * first in the task's layer order, the order the server gives them. A
 * held, waiting or waived review shows nothing here.
 */
function ReviewButton({ entries }: { entries: ReviewEntry[] }) {
  const nav = useWorkNav();
  const e = entries.find((x) => x.submittable);
  if (!e) return null;
  const path = reviewPath(e);
  return (
    <div className={w.reviewEntries}>
      <a
        className={w.reviewButton}
        href={workHref(path)}
        aria-label={reviewWords(e).name}
        onClick={(ev) => {
          if (ev.metaKey || ev.ctrlKey || ev.shiftKey) return;
          ev.preventDefault();
          nav(path);
        }}
      >
        Review →
      </a>
      <span className={w.meta}>
        <EntryLine e={e} />
      </span>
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

/** An entry's Open/Closed pill: a witness's to press, unless it is the top or a filter is on; a resident's a display, natively disabled. */
function OpenPill({ entry, onFlip, locked = false, saving = false }: { entry: BacklogEntry; onFlip?: () => void; locked?: boolean; saving?: boolean }) {
  const word = entry.top ? 'Open · top' : entry.open ? 'Open' : 'Closed';
  const off = !entry.top && onFlip ? { ...offWhen(locked), ...(saving ? { 'aria-describedby': SAVING } : {}) } : {};
  return (
    <button type="button" className={w.pill} aria-pressed={entry.open || entry.top} disabled={entry.top || !onFlip || saving} {...off} onClick={() => !locked && onFlip?.()}>
      {word}
    </button>
  );
}

function Menu({ n, entries, batches, inBatch, saving, onChange }: { n: number; entries: Entries; batches: Batch[]; inBatch: boolean; saving: boolean; onChange: (next: Entries) => void }) {
  const current = batches.find((b) => b.tasks.includes(n));
  const mine = current?.number ?? null;
  const busy = saving ? { disabled: true, 'aria-describedby': SAVING } : {};
  return (
    <div className={w.backlogMenu}>
      <div className={css.row}>
        {MOVES.map(([how, word]) => (
          <button key={how} type="button" className={css.secondary} {...busy} onClick={() => onChange(moveTask(entries, n, how))}>
            {word}
          </button>
        ))}
      </div>
      {current?.rule ? <span className={css.note}>Membership is computed</span> : <>
      <span className={css.note}>{inBatch ? 'Its batch' : 'Batch'}</span>
      <div className={w.segmented}>
        {batches.filter(b => !b.rule).map((b) => (
          <button key={b.number} type="button" className={w.pill} aria-pressed={mine === b.number} {...busy} onClick={() => onChange(toBatch(entries, n, b.number))}>
            Batch {b.number}
          </button>
        ))}
        <button type="button" className={w.pill} aria-pressed={mine === null} {...busy} onClick={() => mine !== null && onChange(toBatch(entries, n, null))}>
          No batch
        </button>
      </div></>}
    </div>
  );
}

/** A new numbered batch: a name (optional), its tasks, where it goes, and whether it opens now. */
function NewBatch({ entries, tasks, onMade, act, locked, saving }: { entries: Entries; tasks: Map<number, QueueTask>; onMade: (next: Entries) => void; act: ReturnType<typeof useAct>; locked: boolean; saving: boolean }) {
  const { api: qa } = useQueueSpace();
  const [shown, setShown] = useState(false);
  const [computed, setComputed] = useState(false);
  const [name, setName] = useState('');
  const [picked, setPicked] = useState<number[]>([]);
  const [top, setTop] = useState(false);
  const [open, setOpen] = useState(false);
  const live = entries.flatMap((e) => (e.kind === 'task' ? [e.number] : e.rule ? [] : e.tasks));

  // Under a filter only the button stays, disabled: a form already open is put away until the filters clear.
  if (!shown || locked)
    return (
      <div>
        <button type="button" className={css.secondary} {...offWhen(locked)} onClick={() => !locked && setShown(true)}>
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

  const options = (
    <>
      <label className={css.check}>
        <input type="checkbox" checked={top} onChange={(e) => setTop(e.target.checked)} />
        At the top (else at the bottom)
      </label>
      <label className={css.check}>
        <input type="checkbox" checked={open} onChange={(e) => setOpen(e.target.checked)} />
        Open it now
      </label>
    </>
  );
  const cancel = <button type="button" className={css.secondary} onClick={() => setShown(false)}>
            Cancel
        </button>;

  return (
    <div className={w.backlogBatch}>
      <Field label="Name (optional)" value={name} onChange={(e) => setName(e.target.value)} />
      <label className={css.check}>
        <input type="checkbox" checked={computed} onChange={(e) => setComputed(e.target.checked)} />
        Build by rule
      </label>
      {computed ? <BatchControls top={top} open={open} name={name} options={options} cancel={cancel} done={() => { setShown(false); setName(''); setPicked([]); }}/> : <>
      <span className={css.note}>Its tasks</span>
      {live.map((n) => (
        <label key={n} className={css.check}>
          <input type="checkbox" checked={picked.includes(n)} onChange={(e) => setPicked(e.target.checked ? [...picked, n] : picked.filter((x) => x !== n))} />#{n} {tasks.get(n)?.title ?? ''}
        </label>
      ))}</>}
      {!computed && <>
        {options}
        <div className={css.row}>
          <button type="button" className={css.primary} disabled={act.busy || saving} aria-describedby={saving ? SAVING : undefined} onClick={make}>
            Make the batch
          </button>
          {cancel}
        </div>
      </>}
    </div>
  );
}

function useFilterAnnouncement(filterKey: string, words: string, ready: boolean) {
  // One polite announcement for each filter change, never for a re-render.
  const [announced, setAnnounced] = useState(filterKey);
  // Each change gets a new node, so the same words after a different filter are spoken again.
  const [said, setSaid] = useState({ words: '', change: 0 });
  if (ready && announced !== filterKey) {
    setAnnounced(filterKey);
    setSaid({ words, change: said.change + 1 });
  }
  return (
    <div aria-live="polite" aria-atomic="true" style={HIDDEN}>
      {said.change > 0 && <span key={said.change}>{said.words}</span>}
    </div>
  );
}

interface FinishedFilters {
  overview: QueueOverview;
  whose: string;
  project: string;
  labels: string[];
  status: string | null;
}

export function History(props: FinishedFilters) {
  const { key, api } = useQueueSpace();
  const backlog = useQuery({ queryKey: [...key, 'backlog'], queryFn: api.queueBacklog });
  if (backlog.isPending) return <p className={css.note}>Reading…</p>;
  if (backlog.isError) return <p className={css.refused}>The backlog could not be read.</p>;
  return <FinishedList {...props} history finished={backlog.data.finished} />;
}

function FinishedList({ overview, finished, whose, project, labels, status, history }: FinishedFilters & { finished: BacklogFinished[]; history: boolean }) {
  const tasks = new Map(overview.tasks.map((t) => [t.number, t]));
  const known = new Set(Object.keys(overview.labels ?? {}));
  const matches = finished.filter((f) => {
    const t = tasks.get(f.number);
    return (!project || t?.project === project) && (whose === 'all' || holdersOf(whose).includes(t?.owner ?? '')) && hasLabels(t, labels, known);
  });
  const words = status !== null ? 'Finished tasks have no current status; clear Status to see them.'
    : matches.length ? `${matches.length} finished ${matches.length === 1 ? 'task matches' : 'tasks match'}.`
    : whose !== 'all' || project || labels.length ? 'No finished task matches these filters.' : 'Nothing has finished yet.';
  const live = useFilterAnnouncement(JSON.stringify([whose, project, labels, status]), words, history);
  return (
    <>
      {history && live}
      {(history || status !== null) && <p id={history ? BACKLOG_NOTE : undefined} className={css.note}>{words}</p>}
      {status === null && <Finished finished={matches} tasks={tasks} history={history} />}
    </>
  );
}

/** What happened to a finished task (sunna#147): its closed line, else its status. */
function closedWords(t: QueueTask | undefined, status: string | undefined): string {
  if (t?.closed) return ` · ${t.closed}`;
  return status === 'dropped' ? ' (dropped)' : '';
}

function Finished({ finished, tasks, history }: { history: boolean; finished: BacklogFinished[]; tasks: Map<number, QueueTask> }) {
  const [count, setCount] = useState(30);
  if (finished.length === 0) return null;
  return (
    <section aria-label="Finished" className={css.column} style={{ gap: 8, paddingTop: 12 }}>
      <h2 className={w.section}>Finished · newest first</h2>
      {finished.slice(0, count).map((f) => (
        <div key={`${f.kind}${f.number}`} className={w.finishedRow}>
          <span className={w.finishedWhen}>{new Date(f.at).toLocaleString([], { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' })}</span>
          <span>
            {`#${f.number} `}
            {history ? <TaskLink n={f.number} title={tasks.get(f.number)?.title ?? `Task #${f.number}`} /> : tasks.get(f.number)?.title}
            {`${closedWords(tasks.get(f.number), f.status)}${f.batch ? ` · in Batch ${f.batch}${f.batch_deleted ? ' (deleted)' : ''}` : ''}`}
          </span>
        </div>
      ))}
      {finished.length > count && <button type="button" className={css.secondary} onClick={() => setCount(count + 30)}>Show more</button>}
    </section>
  );
}
