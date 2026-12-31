import { draftKey, useDraft } from '../state/drafts';
import { useIsMutating, useQuery, useQueryClient } from '@tanstack/react-query';
import { useLayoutEffect, useMemo, useState } from 'react';
import { useLocation, useSearchParams } from 'react-router';
import { api } from '../../api/client';
import type { QueueOverview, WorkLine } from '../../api/types';
import { Card, Field, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { DocumentScreen } from './DocumentScreen';
import { BackfillPanel } from './BackfillPanel';
import { TriageCount, TriageView } from './Triage';
import { Backlog, History } from './Backlog';
import { ActivityPlugins } from './Plugins';
import { BACKLOG_NOTE, chosenRoles, defaultHolders, differsFromStarter, liveRuns, nameOf, openingChoices, runLine, since, slugify, STATUSES, statusWords, templateRoles, type Names, type OpeningRole } from './queueText';
import { ActivityPage, NewActivityPage, TaskPage } from './TaskPage';
import { TemplateActivity, TemplateEditor } from './TemplateEditor';
import { WorkChat } from './WorkChat';
import { WorkQuestions } from './WorkQuestions';
import { WorkRecords } from './WorkRecords';
import { WorkWaiting } from './WorkWaiting';
import * as w from './work.css';
import { backlogArrangementKey, queueApi, queueKey, QueueSpaceContext, useQueueSpace } from './queueSpace';
import { HOUSE_SPACE, useWorkspaceLive, type Space } from './space';
import { parseWorkPath, useHouseLive, useWorkNav, withQuery, workHref, workPath } from './workRoutes';
import { settingsKey } from '../settings/keys';
import { capsLine, householdRunsFloor, householdRunsLine, householdRunsOk, overrunLine, parallelLine, parallelOk, type HouseholdParallel } from '../settings/logic';
import { useAction } from '../state/useAction';
import { historyIndex, useNavMemory, usePagePath } from '../state/nav';

/**
 * Work (screen:next-house, sunna#80, #90, #91; the queue mocks of
 * 2026-11-23): the house queue as its tasks, each page a path under
 * `#/work/` (client#30) the browser's back steps through: the task list,
 * a task, an activity, a new activity, a new task, a template and its
 * activities, and the one document screen. Live on the household's
 * channel, never a timer (sunna#87).
 *
 * Mounted with a succession's space (sunna#135), the same screens show
 * that workspace's own queue: its routes, its query keys under the
 * space's root, its pages at the `path` its screen keeps and moved by its
 * `nav`, live on `workspace:<id>`.
 */
export function HouseWork({ space = HOUSE_SPACE, path, nav }: { space?: Space; path?: string; nav?: (path: string) => void } = {}) {
  const value = useMemo(() => ({ space, api: queueApi(space), key: queueKey(space), nav }), [space, nav]);
  return (
    <QueueSpaceContext.Provider value={value}>
      <WorkPages path={path} />
    </QueueSpaceContext.Provider>
  );
}

function WorkPages({ path: given }: { path?: string }) {
  const { key: QUEUE, api: qa, space } = useQueueSpace();
  const overview = useQuery({ queryKey: QUEUE, queryFn: qa.queue });
  // The house's channel for the house; a succession's workspace's own.
  useHouseLive(space.kind === 'house' ? overview.data?.household_id : null);
  useWorkspaceLive(space);
  const shellPath = usePagePath();
  const path = given ?? shellPath;
  const nav = useWorkNav();
  // The document's review and New task's origin ride in the house address.
  const [search] = useSearchParams();

  if (overview.isPending) return <p className={css.note}>Reading…</p>;
  if (!overview.data) return <p className={css.refused}>The house queue could not be read.</p>;
  const q = overview.data;
  // The viewer's own are "you": the house's name for a witness is long.
  const names: Names = { ...Object.fromEntries(q.members.map((m) => [m.assignee, m.name])), [q.me]: 'you' };
  // Work's tabs are the house's Work's (client#33): a succession's Work keeps its own pages.
  const tabs = space.kind === 'house';
  const route = parseWorkPath(tabs && search.size ? `${path}?${search}` : path);
  switch (route.page) {
    case 'chat':
      return tabs ? <WorkChat overview={q} thread={route.thread} session={route.session ?? null} /> : <TaskList overview={q} names={names} />;
    case 'questions':
      return tabs ? <WorkQuestions overview={q} names={names} /> : <TaskList overview={q} names={names} />;
    case 'records':
      return tabs ? <WorkRecords overview={q} names={names} /> : <TaskList overview={q} names={names} />;
    case 'history':
    case 'templates':
    case 'triage':
      return <TaskList overview={q} names={names} page={tabs ? route.page : 'list'} />;
    case 'task':
      return <TaskPage number={route.number} names={names} overview={q} />;
    case 'activity':
      return <ActivityPage number={route.number} actId={route.act} names={names} overview={q} />;
    case 'new-activity':
      return <NewActivityPage number={route.number} names={names} overview={q} />;
    case 'new-task':
      return <NewTask overview={q} citation={route.citation} onBack={() => {
        if (route.citation && (!tabs || (historyIndex() ?? 0) > 0)) window.history.back();
        else nav(tabs ? route.from ?? '' : '');
      }} />;
    case 'template':
      return <TemplateEditor key={route.name} name={route.name} overview={q} />;
    case 'template-activity':
      return <TemplateActivity key={`${route.name}/${route.at}`} name={route.name} at={route.at} overview={q} />;
    case 'doc':
      {
      const review = route.review ?? search.get('review');
      return <DocumentScreen key={`${route.citation}?${review ?? ''}`} citation={route.citation} review={review} onBack={() => window.history.back()} />;
    }
    default:
      return <TaskList overview={q} names={names} />;
  }
}

/**
 * The task list is the backlog (the witness, 2026-11-29: "the queue view
 * always be the backlog view defaulted to everyone, with the filters
 * showing the backlog filtered for the particular person"): the house's
 * batches in their order, for everyone by default, or narrowed to one
 * member (a resident's coder counting as hers) and to a project.
 * Your move and later are said on each row, never sections of their own.
 */
type BacklogPage = 'list' | 'history' | 'triage' | 'templates';

function TaskList({ overview: q, names, page = 'list' }: { overview: QueueOverview; names: Names; page?: BacklogPage }) {
  const { key: QUEUE, api: qa, space } = useQueueSpace();
  const nav = useWorkNav();
  const house = space.kind === 'house';
  const queue = page === 'list';
  const filters = queue || page === 'history';
  const { search } = useLocation();
  const origin = house ? (queue ? '' : page) + search : '';
  const cards = useQuery({ enabled: queue, queryKey: [...QUEUE, 'activities', 'anyone'], queryFn: () => qa.queueActivities({ who: 'anyone' }) });
  // Its filters are the query's, as Work's other tabs' are (client#33), so Backlog left and come back to keeps them (the witness, 2026-12-11).
  const [params, setParams] = useSearchParams();
  // A single read for the header, tab and view, including Triage's all-decisions address.
  const witness = q.me.startsWith('witness:');
  const allDecisions = page === 'triage' && params.get('all') === 'true';
  const triage = useQuery({
    queryKey: [...QUEUE, 'triage', allDecisions ? 'all' : 'week'],
    queryFn: () => api.queueTriage(allDecisions),
    enabled: house && (witness || page === 'triage'),
  });
  useLayoutEffect(() => {
    if (!house || !filters) return;
    const kept = new URLSearchParams();
    params.forEach((v, k) => {
      if (FILTER_KEYS.includes(k)) kept.append(k, v);
    });
    useNavMemory.setState({ backlogFilters: kept.size ? '?' + kept.toString() : '' });
  }, [house, filters, params]);
  const [labelsOpen, setLabelsOpen] = useState(false);
  const whose = params.get('who') || 'all';
  const project = params.get('project') || '';
  // Label and Status (screen:next-house): `label` repeated, one per label; `status` once, any later one shown as ignored.
  const labels = params.getAll('label');
  const statuses = params.getAll('status');
  const status = statuses[0] ?? null;
  // Every update builds from the whole address, so no key is lost and the history entry is replaced.
  const update = (change: (next: URLSearchParams) => void) => {
    const next = new URLSearchParams(params);
    change(next);
    setParams(next, { replace: true });
  };
  const set = (k: string, v: string | null) => update((next) => (v ? next.set(k, v) : next.delete(k)));
  const setWhose = (who: string) => set('who', who === 'all' ? null : who);
  const setProject = (slug: string) => set('project', slug || null);
  const addLabel = (label: string) => update((next) => next.append('label', label));
  const removeLabel = (label: string) =>
    update((next) => {
      const kept = next.getAll('label');
      kept.splice(kept.indexOf(label), 1);
      next.delete('label');
      kept.forEach((l) => next.append('label', l));
    });
  const setStatus = (v: string) =>
    update((next) => {
      next.delete('status');
      if (v) next.set('status', v);
    });
  const clear = () => update((next) => FILTER_KEYS.forEach((k) => next.delete(k)));
  const filtered = FILTER_KEYS.some((k) => params.has(k));
  const members = q.members.filter((m) => m.assignee !== q.me);
  return (
    <>
      <div className={w.top}>
        <h1 className={w.pageTitle}>Work</h1>
        {/* Work's header counts what is in triage, and opens it (client#44). */}
        {house && witness && triage.data && <TriageCount count={triage.data.count} holding={triage.data.holding} />}
        {/* Beside it, what waits on someone's input, opening the Backlog filtered to it (client#61). */}
        {q.waiting_on_input && (
          <a
            className={w.pill}
            href={workHref(withQuery('', { status: 'input' }))}
            onClick={(e) => {
              e.preventDefault();
              if (queue) setStatus('input');
              else nav('?status=input');
            }}
          >
            {q.waiting_on_input.count} waiting on input
          </a>
        )}
        {q.templates.length > 0 && (
          <button type="button" className={css.primary} onClick={() => nav(workPath.newTask(undefined, origin))}>
            New task
          </button>
        )}
      </div>
      {house && <BacklogTabs page={page} witness={witness} count={triage.data?.count} />}
      {page === 'triage' && <TriageView overview={q} names={names} triage={triage} all={allDecisions} />}
      {filters && (
        <>
          <div className={w.segmented} role="group" aria-label="Whose work" aria-describedby={BACKLOG_NOTE}>
            <button type="button" className={w.segment} aria-pressed={whose === 'all'} onClick={() => setWhose('all')}>
              Everyone
            </button>
            <button type="button" className={w.segment} aria-pressed={whose === q.me} onClick={() => setWhose(q.me)}>
              Mine
            </button>
            {members.map((m) => (
              <button key={m.assignee} type="button" className={w.segment} aria-pressed={whose === m.assignee} onClick={() => setWhose(m.assignee)}>
                {m.name}
              </button>
            ))}
          </div>
          <div className={w.filterRow} role="group" aria-label="Filters" aria-describedby={BACKLOG_NOTE}>
            <select className={w.select} aria-label="Project" aria-describedby={BACKLOG_NOTE} value={project} onChange={(e) => setProject(e.target.value)}>
              <option value="">Project: all</option>
              {q.projects.filter((p) => p.slug !== 'check-ins').map((p) => (
                <option key={p.slug} value={p.slug}>
                  {p.name}
                </option>
              ))}
            </select>
            <button type="button" className={w.select} aria-label="Label" aria-expanded={labelsOpen} aria-controls="backlog-labels" aria-describedby={BACKLOG_NOTE} onClick={() => setLabelsOpen(!labelsOpen)}>
              Label ▾
            </button>
            {labels.map((l, i) => (
              <button key={`${l}/${i}`} type="button" className={w.chip} aria-label={`Remove label ${l}`} onClick={() => removeLabel(l)}>
                {Object.hasOwn(q.labels ?? {}, l) ? l : `label: ${l} (no such label)`} ×
              </button>
            ))}
            <select className={w.select} aria-label="Status" aria-describedby={BACKLOG_NOTE} value={status !== null && isStatus(status) ? status : ''} onChange={(e) => setStatus(e.target.value)}>
              <option value="">Status: any</option>
              {STATUSES.map((v) => (
                <option key={v} value={v}>
                  {statusWords(v)}
                </option>
              ))}
            </select>
            {status !== null && !isStatus(status) && <span className={w.chip}>{`status: ${status} (not a status)`}</span>}
            {statuses.slice(1).map((v, i) => (
              <span key={`${v}/${i}`} className={w.chip}>
                {`status: ${v} (second status ignored)`}
              </span>
            ))}
            {filtered && (
              <button type="button" className={css.secondary} onClick={clear}>
                Clear filters
              </button>
            )}
          </div>
          {labelsOpen && <LabelChoices labels={q.labels ?? {}} chosen={labels} onAdd={addLabel} onRemove={removeLabel} />}
        </>
      )}
      {page === 'history' && <History overview={q} whose={whose} project={project} labels={labels} status={status} />}
      {queue && (
        <>
          <QueueSwitch overview={q} />
          {house && q.parallel && <HouseholdRuns key={String(q.parallel.m)} householdId={q.household_id} parallel={q.parallel} witness={witness} />}
          {whose.startsWith('resident:') && <LineStatus residentId={whose.slice('resident:'.length)} name={nameOf(names, whose)} witness={witness} />}
          {/* Work's waiting view (sunna#191) for one member, in Backlog by its whose-work filter: a reading (PR #224). */}
          {house && whose !== 'all' && <WorkWaiting overview={q} names={names} who={whose} />}
          {cards.isPending && <p className={css.note}>Reading…</p>}
          {cards.data && <Backlog overview={q} names={names} cards={cards.data} whose={whose} project={project} labels={labels} status={status} />}
          {!house && <Templates overview={q} />}
          <BackfillPanel overview={q} />
        </>
      )}
      {page === 'templates' && <Templates overview={q} />}
      {(!house || page === 'templates') && (
        <>
          <Setup overview={q} />
          <ActivityPlugins overview={q} />
        </>
      )}
    </>
  );
}

function BacklogTabs({ page, witness, count }: { page: BacklogPage; witness: boolean; count?: number }) {
  const nav = useWorkNav();
  const tab = (key: BacklogPage, label: string) => {
    const select = () => {
      const path = key === 'list' ? '' : key;
      const query = key === 'list' || key === 'history' ? useNavMemory.getState().backlogFilters : '';
      nav(path + query);
    };
    return (
      <button type="button" className={w.backlogTab} aria-current={page === key ? 'page' : undefined} onClick={select}>
        {label}
      </button>
    );
  };
  return (
    <nav className={w.backlogTabs} aria-label="Backlog">
      {tab('list', 'Queue')}
      {witness && tab('triage', count === undefined ? 'Triage' : `Triage · ${count}`)}
      {tab(workPath.history(), 'History')}
      {tab(workPath.templates(), 'Templates')}
    </nav>
  );
}

/** The Backlog's four filters, every one in the address. */
const FILTER_KEYS = ['who', 'project', 'label', 'status'];
const isStatus = (v: string) => (STATUSES as readonly string[]).includes(v);

/**
 * Label's list (screen:next-house): the house's live labels by name, then
 * its retired ones under "Retired", since a task keeps a retired label and
 * is still found by it. Each chosen one ANDs with the rest.
 */
function LabelChoices({ labels, chosen, onAdd, onRemove }: { labels: NonNullable<QueueOverview['labels']>; chosen: string[]; onAdd: (l: string) => void; onRemove: (l: string) => void }) {
  const names = Object.keys(labels).sort((a, b) => a.localeCompare(b));
  const live = names.filter((l) => !labels[l]?.retired);
  const retired = names.filter((l) => labels[l]?.retired);
  const box = (l: string) => (
    <label key={l} className={css.check} title={labels[l]?.meaning}>
      <input type="checkbox" checked={chosen.includes(l)} onChange={(e) => (e.target.checked ? onAdd(l) : onRemove(l))} />
      {l}
    </label>
  );
  return (
    <div id="backlog-labels" role="group" aria-label="Labels" className={w.segmented}>
      {names.length === 0 && <span className={css.note}>The house has no labels.</span>}
      {live.map(box)}
      {retired.length > 0 && <span className={css.note}>Retired</span>}
      {retired.map(box)}
    </div>
  );
}

/**
 * The house queue's one switch (sunna#94; the witness, 2026-11-23: "the
 * queue is either running or it's not"): it runs unless paused, for every
 * resident at once; a witness pauses or resumes it, with a note.
 */
function QueueSwitch({ overview: q }: { overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const [note, setNote] = useDraft(draftKey('work', 'switch'));
  const flip = useAction(QUEUE);
  const queries = useQueryClient();
  const arrangement = { mutationKey: backlogArrangementKey(QUEUE) };
  const savingBacklog = useIsMutating(arrangement) > 0;
  const flipIt = () => {
    if (q.paused && queries.isMutating(arrangement)) return;
    void flip.run(async () => {
      if (q.paused) {
        const { revision } = await qa.queueBacklog();
        await qa.queueResume(note || 'running again', revision);
      } else {
        await qa.queuePause(note || 'paused');
      }
      setNote('');
    });
  };
  const witness = q.me.startsWith('witness:');
  return (
    <div className={w.segmented} role="group" aria-label="The house queue">
      <span className={css.note}>{q.paused ? `The queue is paused${q.paused_at ? ` since ${since(q.paused_at)} ago` : ''}: nothing starts on anyone's line.` : 'The queue is running: each resident takes her next ready step.'}</span>
      {witness && (
        <>
          <input className={w.select} aria-label="Why (a note)" placeholder="Why (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button type="button" className={q.paused ? css.primary : css.secondary} disabled={flip.busy || (q.paused && savingBacklog)} onClick={flipIt}>
            {q.paused ? 'Resume' : 'Pause'}
          </button>
          <Said said={flip.said} />
        </>
      )}
    </div>
  );
}

/**
 * The household's M (sunna#265, #179): the most work runs live at once
 * across all its residents, and each one's ceiling on N while set. Unset,
 * each resident's line runs on its own under the platform's default. A
 * witness of the household sets it, from the larger of the platform's
 * default and the resident count up to the platform's bound, or clears
 * it, each with a note he must give; the server's refusal is shown as it
 * says it, naming the bound.
 */
export function HouseholdRuns({ householdId, parallel, witness }: { householdId: string; parallel: HouseholdParallel; witness: boolean }) {
  const { key: QUEUE } = useQueueSpace();
  const floor = householdRunsFloor(parallel);
  const [runs, setRuns] = useState(String(parallel.m ?? floor));
  const [note, setNote] = useDraft(draftKey(householdId, 'household-runs'));
  // Every resident's line reads M as its ceiling, so theirs are read again too.
  const act = useAction(QUEUE, ['resident']);
  const send = (to: number | null, said: string) => void act.run(() => api.setHouseholdRuns(householdId, to, note.trim()).then(() => (setNote(''), said)));
  return (
    <div className={w.segmented} role="group" aria-label="Runs at once across the house">
      <span className={css.note}>{householdRunsLine(parallel)}</span>
      {witness && (
        <>
          <input className={w.select} type="number" min={floor} max={parallel.house_max} inputMode="numeric" aria-label="Runs at once across the house (M)" value={runs} onChange={(e) => setRuns(e.target.value)} />
          <input className={w.select} aria-label="Why M (a note)" placeholder="Why (required)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button type="button" className={css.secondary} disabled={act.busy || !parallelOk(runs) || note.trim() === '' || Number(runs) === parallel.m} onClick={() => send(Number(runs), `The house runs at most ${runs} at once.`)}>
            Set M
          </button>
          {parallel.m !== null && (
            <button type="button" className={css.secondary} disabled={act.busy || note.trim() === ''} onClick={() => send(null, "Each resident's line runs on its own again.")}>
              Clear M
            </button>
          )}
          {parallelOk(runs) && !householdRunsOk(runs, parallel) && (
            <span className={css.note}>
              From {floor} to {parallel.house_max}.
            </span>
          )}
        </>
      )}
      <Said said={act.said} />
    </div>
  );
}

/**
 * Where a resident's line stands (the witness, 2026-11-23: steps that
 * looked stalled were waiting on her free time): what it runs, or why it
 * rests. The queue's one switch is above; a line waiting on her free time
 * can go ahead by the witness's hand, with a note (sunna#76), here since
 * her own Work queue page is retired (sunna#106). An activity's runs are
 * given back on its task. Her work in quiet hours, on or held, in the
 * Schedule screen's words (sunna#173); while a live run's next step is
 * held, every hold, as a rest names them (sunna#175). "Start work now"
 * lifts her free time alone, so it is offered only while that alone holds
 * the line, never on a quiet hold (sunna#174).
 *
 * Each live run is its own line (sunna#169), by its title, activity and
 * since when, a paused one marked so; how many runs her line may hold at
 * once, with her household's limit beside it, set here by a witness
 * (sunna#265); and an overrun past the cap as recorded (sunna#166). From
 * a server before these, the one run its `running_*` fields name.
 */
export function LineStatus({ residentId, name, witness }: { residentId: string; name: string; witness: boolean }) {
  const line = useQuery({ queryKey: settingsKey(residentId, 'work'), queryFn: () => api.work(residentId), refetchOnWindowFocus: true });
  const [note, setNote] = useDraft(draftKey(residentId, 'work-ahead'));
  const act = useAct();
  if (!line.data) return null;
  const q = line.data;
  const runs = liveRuns(q);
  const waiting = runs.length === 0 && (q.rested ?? '').startsWith('waiting: a free-time pass');
  const over = overrunLine(q);
  return (
    <div className={css.column}>
      {runs.length <= 1 ? (
        <p className={css.note}>
          {name}'s line: {runs.length === 1 ? `${runLine(runs[0])}${q.held ? `; its next step held, ${q.held.words}` : ''}` : (q.rested ?? 'idle')}
        </p>
      ) : (
        <>
          <p className={css.note}>
            {name}'s line: {runs.length} runs live
          </p>
          <ul className={css.column} aria-label={`${name}'s live runs`}>
            {runs.map((r) => (
              <li key={r.key ?? r.act} className={css.note}>
                {runLine(r)}
              </li>
            ))}
          </ul>
          {q.held && <p className={css.note}>Their next steps held, {q.held.words}</p>}
        </>
      )}
      <p className={css.note}>{q.work_in_quiet_hours === 'on' ? 'Work in quiet hours: on.' : 'Work in quiet hours: held.'}</p>
      {over && <p className={css.note}>{over}</p>}
      {q.parallel && <Parallel key={`${q.parallel.n}/${q.parallel.ceiling}`} residentId={residentId} parallel={q.parallel} witness={witness} />}
      {q.caps && <Caps key={`${q.caps.code.cap}/${q.caps.docs.cap}`} residentId={residentId} caps={q.caps} witness={witness} />}
      {witness && waiting && (
        <div className={w.segmented} role="group" aria-label="Work ahead of free time">
          <input className={w.select} aria-label="Why work goes ahead (she reads it)" placeholder="Why work goes ahead (she reads it)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button
            type="button"
            className={css.secondary}
            disabled={act.busy}
            onClick={() =>
              void act.run(
                () => api.skipWorkCare(residentId, note.trim() || 'Work goes ahead of this free-time pass.').then(() => 'Work goes ahead; the loop checks now.'),
                settingsKey(residentId, 'work'),
              )
            }
          >
            Start work now
          </button>
        </div>
      )}
      <Said said={act.said} />
    </div>
  );
}

/**
 * How many runs her line may hold at once (sunna#265): her N, the ceiling
 * in force on it (her household's M when its witness set it, else the
 * platform's default, sunna#179) and M, for anyone; a witness sets N with
 * a note, its field's maximum the ceiling in force. An N above it is the
 * server's to refuse, and its refusal is shown as it says it. M itself is
 * set above, for the whole house (`HouseholdRuns`).
 */
function Parallel({ residentId, parallel, witness }: { residentId: string; parallel: NonNullable<WorkLine['parallel']>; witness: boolean }) {
  const [n, setN] = useState(String(parallel.n));
  const [note, setNote] = useDraft(draftKey(residentId, 'work-parallel'));
  const act = useAct();
  return (
    <>
      <p className={css.note}>{parallelLine(parallel)}</p>
      {witness && (
        <div className={w.segmented} role="group" aria-label="Runs at once">
          <input className={w.select} type="number" min={1} max={parallel.ceiling} inputMode="numeric" aria-label="Runs at once (N)" value={n} onChange={(e) => setN(e.target.value)} />
          <input className={w.select} aria-label="Why (a note)" placeholder="Why (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button
            type="button"
            className={css.secondary}
            disabled={act.busy || !parallelOk(n) || Number(n) === parallel.n}
            onClick={() =>
              void act.run(
                () => api.setWorkParallel(residentId, Number(n), note.trim()).then(() => (setNote(''), `Her line may hold ${n} at once.`)),
                settingsKey(residentId, 'work'),
              )
            }
          >
            Set
          </button>
          <Said said={act.said} />
        </div>
      )}
    </>
  );
}

/**
 * Her coder's two caps beneath N (sunna#215): for anyone who reads
 * her N, each class's count against its cap with the steps counted and
 * the steps waiting for a slot; a witness sets both, each a whole number
 * from 1 with no maximum, with an optional note. A refusal is shown in
 * the server's words.
 */
function Caps({ residentId, caps, witness }: { residentId: string; caps: NonNullable<WorkLine['caps']>; witness: boolean }) {
  const [code, setCode] = useState(String(caps.code.cap));
  const [docs, setDocs] = useState(String(caps.docs.cap));
  const [note, setNote] = useDraft(draftKey(residentId, 'work-caps'));
  const act = useAct();
  const unchanged = Number(code) === caps.code.cap && Number(docs) === caps.docs.cap;
  return (
    <>
      <p className={css.note}>{capsLine(caps)}</p>
      {witness && (
        <div className={w.segmented} role="group" aria-label="Her coder's caps">
          <input className={w.select} type="number" min={1} inputMode="numeric" aria-label="Code steps at once" value={code} onChange={(e) => setCode(e.target.value)} />
          <input className={w.select} type="number" min={1} inputMode="numeric" aria-label="Docs steps at once" value={docs} onChange={(e) => setDocs(e.target.value)} />
          <input className={w.select} aria-label="Why (a note) for the caps" placeholder="Why (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button
            type="button"
            className={css.secondary}
            disabled={act.busy || !parallelOk(code) || !parallelOk(docs) || unchanged}
            onClick={() =>
              void act.run(
                () => api.setClaudeCodeCaps(residentId, Number(code), Number(docs), note.trim()).then(() => (setNote(''), `Her coder may hold ${code} code and ${docs} docs steps at once.`)),
                settingsKey(residentId, 'work'),
              )
            }
          >
            Set caps
          </button>
          <Said said={act.said} />
        </div>
      )}
    </>
  );
}

/** The house's templates: each opens in the template editor, one whose layers differ from its starter's marked; a starter not in the house yet opens to be saved there; or a blank one. */
function Templates({ overview: q }: { overview: QueueOverview }) {
  const nav = useWorkNav();
  const starters = q.starters.filter((s) => !q.templates.some((t) => t.name === s.name));
  return (
    <Card title={`Templates · ${q.templates.length}`}>
      {q.templates.length === 0 && <p className={css.note}>None in the house yet.</p>}
      <div className={css.column}>
        {q.templates.map((t) => {
          const starter = q.starters.find((s) => s.name === t.name);
          return (
            <button key={t.name} type="button" className={css.linkButton} onClick={() => nav(workPath.template(t.name))}>
              {t.name}: {t.title}
              {starter && differsFromStarter(t, starter) ? ' (differs from the starter)' : ''} ›
            </button>
          );
        })}
        {starters.map((t) => (
          <button key={t.name} type="button" className={css.linkButton} onClick={() => nav(workPath.template(t.name))}>
            {t.name}: {t.title} (the platform's starter) ›
          </button>
        ))}
      </div>
      <div>
        <button type="button" className={css.secondary} onClick={() => nav(workPath.template('new'))}>
          A new template
        </button>
      </div>
    </Card>
  );
}

/**
 * A new task (§2.4, §6.2): from a template, its design slot filled; work
 * already under way starts at the layer it stands at, every earlier one
 * imported done with its links, and carrying no approvals.
 */
export function NewTask({ overview, citation, onBack }: { overview: QueueOverview; citation: string | null; onBack: () => void }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const nav = useWorkNav();
  const act = useAct();
  const [project, setProject] = useState(overview.projects.find((p) => p.slug !== 'check-ins')?.slug ?? '');
  // The new task's words are drafts (client#31): kept until it opens.
  const draft = (field: string) => draftKey('work', 'new-task', field);
  const [newProject, setNewProject, clearNewProject] = useDraft(draft('project'));
  const [template, setTemplate] = useState(overview.templates[0]?.name ?? '');
  const [title, setTitle, clearTitle] = useDraft(draft('title'));
  const [slug, setSlug, clearSlug] = useDraft(draft('slug'));
  const [outcome, setOutcome, clearOutcome] = useDraft(draft('outcome'));
  const [design, setDesign, clearDesign] = useDraft(draft(`design:${citation ?? ''}`), citation ?? '');
  const [as, setAs] = useState<'design' | 'source'>('design');
  const [start, setStart] = useState('1');
  const [links, setLinks, clearLinks] = useDraft(draft('links'));
  const chosen = overview.templates.find((t) => t.name === template);
  // Who holds what (sunna#150): empty is automatic, so only a change is sent.
  const [owner, setOwner] = useState('');
  const [held, setHeld] = useState<Partial<Record<OpeningRole, string>>>({});
  const roles = templateRoles(chosen?.layers ?? []);
  const open = () =>
    void act.run(async () => {
      let p = project;
      if (newProject.trim()) {
        p = slugify(newProject);
        await qa.queueOpenProject(p, newProject.trim());
      }
      const { number } = await qa.queueOpenTask({
        project: p,
        slug: slug.trim() || slugify(title),
        title: title.trim(),
        outcome: outcome.trim(),
        template,
        owner: roles.length && owner ? owner : undefined,
        roles: roles.length ? chosenRoles(Object.fromEntries(roles.map((r) => [r, held[r] ?? '']))) : undefined,
        slots: design.trim() && as === 'design' ? { design: design.trim() } : undefined,
        start_layer: Number(start) > 1 ? Number(start) : undefined,
        links: [...(links.trim() ? links.split(/[\s,]+/).filter(Boolean) : []), ...(design.trim() && as === 'source' ? [design.trim()] : [])],
      });
      clearNewProject();
      clearTitle();
      clearSlug();
      clearOutcome();
      clearDesign();
      clearLinks();
      nav(workPath.task(number));
      return `Opened task #${number}.`;
    }, QUEUE);
  if (overview.templates.length === 0) return <p className={css.note}>The house has no template yet: a task opens from one.</p>;
  return (
    <>
    <button type="button" className={css.back} onClick={onBack}>
      ‹ Back
    </button>
    <h1 className={w.pageTitle}>New task</h1>
    <Card title="The task">
      <Select label="Project" value={project} onChange={setProject}>
        {overview.projects
          .filter((p) => p.status === 'open' && p.slug !== 'check-ins')
          .map((p) => (
            <option key={p.slug} value={p.slug}>
              {p.name}
            </option>
          ))}
      </Select>
      <Field label="Or a new project's name" value={newProject} onChange={(e) => setNewProject(e.target.value)} />
      <Select label="Template" value={template} onChange={setTemplate}>
        {overview.templates.map((t) => (
          <option key={t.name} value={t.name}>
            {t.name}: {t.title}
          </option>
        ))}
      </Select>
      <Field label="Title" value={title} onChange={(e) => setTitle(e.target.value)} />
      <Field label="Slug (from the title if left empty)" value={slug} onChange={(e) => setSlug(e.target.value)} />
      <TextArea cite label="Done when" value={outcome} onChange={(e) => setOutcome(e.target.value)} />
      <Field label="A document's citation (e.g. lily:design/queue-ia)" value={design} onChange={(e) => setDesign(e.target.value)} />
      {design.trim() && (
        <Select label="As" value={as} onChange={(v) => setAs(v as 'design' | 'source')}>
          <option value="design">its design (the design slot: the template's activities work on it)</option>
          <option value="source">a source</option>
        </Select>
      )}
      <Select label="Where the work stands" value={start} onChange={setStart}>
        {(chosen?.layers ?? []).map((layer, i) => (
          <option key={i} value={String(i + 1)}>
            Layer {i + 1}: {layer.map((s) => s.type).join(', ')}
            {i === 0 ? ' (new work)' : ''}
          </option>
        ))}
      </Select>
      {Number(start) > 1 && <Field label="What already exists, by citation (space-separated)" value={links} onChange={(e) => setLinks(e.target.value)} />}
      <div>
        <button type="button" className={css.primary} disabled={act.busy || !title.trim() || !outcome.trim() || (!project && !newProject.trim())} onClick={open}>
          Open the task
        </button>
      </div>
      <Said said={act.said} />
    </Card>
    {roles.length > 0 && (
      <WhoHolds
        members={overview.members}
        me={overview.me}
        roles={roles}
        owner={owner}
        held={held}
        onOwner={(o) => {
          setOwner(o);
          // A reviewer who would now be the author goes back to automatic.
          if (held.peer && held.peer === (o || overview.me)) setHeld({ ...held, peer: '' });
        }}
        onHeld={(r, v) => setHeld({ ...held, [r]: v })}
      />
    )}
    </>
  );
}

const ROLE_LABELS: Record<OpeningRole, string> = { author: 'Author (the task owner)', peer: 'Reviewing resident', witness: 'Witness', builder: 'Builder' };

/**
 * Who holds what (sunna#150): one choice for each role the template's
 * activities are held by, the owner (its author) always. Each starts
 * Automatic, naming who the server resolves it to, and sends nothing
 * unless changed; the server stays the authority, and its refusal shows
 * on the line above.
 */
function WhoHolds({ members, me, roles, owner, held, onOwner, onHeld }: {
  members: QueueOverview['members'];
  me: string;
  roles: OpeningRole[];
  owner: string;
  held: Partial<Record<OpeningRole, string>>;
  onOwner: (owner: string) => void;
  onHeld: (role: OpeningRole, holder: string) => void;
}) {
  const names: Names = { ...Object.fromEntries(members.map((m) => [m.assignee, m.name])), [me]: 'you' };
  const author = owner || me;
  const auto = defaultHolders(members, author);
  const word = (a: string) => (a === 'unknown' ? 'nobody yet' : me.startsWith('resident:') && a === `coder:${me.slice('resident:'.length)}` ? 'your coder' : nameOf(names, a));
  const shown: OpeningRole[] = ['author', ...roles.filter((r) => r !== 'author')];
  return (
    <Card title="Who holds what">
      {shown.map((r) => (
        <Select key={r} label={ROLE_LABELS[r]} value={r === 'author' ? owner : (held[r] ?? '')} onChange={(v) => (r === 'author' ? onOwner(v) : onHeld(r, v))}>
          <option value="">Automatic ({r === 'author' ? word(me) : word(auto[r])})</option>
          {openingChoices(r, members, author).map((c) => (
            <option key={c.value} value={c.value}>
              {c.label}
            </option>
          ))}
        </Select>
      ))}
    </Card>
  );
}


/**
 * The witness's setup (§7): the templates copied from the platform's
 * starters. The cutover from the old queues and its revert are retired
 * with them (sunna#102).
 */
function Setup({ overview: q }: { overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  if (!q.me.startsWith('witness:')) return null;
  const missing = q.starters.filter((s) => !q.templates.some((t) => t.name === s.name));
  return (
    <Card title="Setting up the house queue" witness>
      <p className={css.note}>A resident&apos;s coder runs on her memories: work for it goes through her own reviewed deliver step, never directly.</p>
      <p className={css.note}>Templates: {q.templates.length ? q.templates.map((t) => t.name).join(', ') : 'none yet'}.</p>
      {missing.map((s) => (
        <button key={s.name} type="button" className={css.secondary} disabled={act.busy} onClick={() => void act.run(() => qa.queueDefineTemplate(s.name, s.name).then(() => `${s.name} is in the house.`), QUEUE)}>
          Add {s.name} ({s.title})
        </button>
      ))}
      <Said said={act.said} />
    </Card>
  );
}

