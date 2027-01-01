import { QueueCopy, SlotCopy } from './SpaceCopy';
import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState, type Ref } from 'react';
import { api } from '../../api/client';
import { MarkBlocker, MarkMoves, LabelsForm, TaskClassification } from './Classification';
import type { QueueAction, QueueActivity, QueueEditEntry, QueueOverview, QueueQuestion, QueueTask, QueueTaskPage, QueueTaskWait } from '../../api/types';
import { PluginFacts, StepSettings, TaskGates } from './Gates';
import { Confirm, Field, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { actName, historyLine, removedBy, showsRangeDiff, runNowLine, runsHolding, forkNote, fromLine, GATED, glyph, isPrCitation, LETS, nameOf, since, rearranged, TYPES, type DrawnLayer, type Names, askerWords, decisionWords, historyOfQuestion, isQuestionCitation, leanWords, lineageLines, questionBy, questionsBeside, questionsByStep, workLayers } from './queueText';
import { MergeWaiting } from './AttachPr';
import { AnswerQuestion, AskQuestion, NoteTask, QuestionsBeside, WithdrawQuestion } from './Questions';
import * as w from './work.css';
import { useQueueSpace } from './queueSpace';
import { useWorkNav, workHref, workPath } from './workRoutes';
import { WorkBack } from './WorkBack';
import { mayStopWaiting, WaitBanner } from './WaitBanner';
import { CoderStep, hasCoderFacts } from './CoderStep';
import { MergeFacts, RangeDiff, RemovedStep, Resets, ResetTask } from './MergePass';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { settingsKey } from '../settings/keys';
import { surfaceAdditionLabel, surfaceAdditionNames } from '../state/surfaceAdditions';
import { ActionButton, ConfirmButton, MoveConsequences, Reasons, Sheet } from './actions';
import { actionOf, firstMissing, hasNowAction, NO_ACTIONS, questionList, reasonLines, stepList, taskList, useOpenAction } from './actionList';
import { HolderOptions, NowBlock, NowPanel } from './NowBlock';
import { LayerList } from './TaskLayers';

export { HolderOptions } from './NowBlock';

// A question is no activity (sunna#197): any question row an older server sends is kept out of the layers, and its questions come from `questions`.
const asRead = (p: QueueTaskPage): QueueTaskPage => ({ ...p, layers: workLayers(p.layers), questions: p.questions ?? [] });

const useTaskPage = (number: number) => {
  const { key: QUEUE, api: qa } = useQueueSpace();
  return useQuery({ queryKey: [...QUEUE, 'task', number], queryFn: () => qa.queueTask(number), select: asRead });
};

/** A question's page, by its citation or an old alias (sunna#197): a path under its task, as a step's is. */
const questionHref = (task: number, q: QueueQuestion) => workHref(workPath.activity(task, q.citation));

/** A holder's chip: "you" in your colour, anyone else in theirs. */
export function Who({ assignee, names, me }: { assignee: string; names: Names; me: string }) {
  return <span className={assignee === me ? w.whoMe : w.who}>{nameOf(names, assignee)}</span>;
}

// A waived review is done, never approved (sunna#180): its box says waived.
const stateWord = (view: string, waived?: boolean) => (view === 'done' ? (waived ? 'waived' : 'done ✓') : view);

function activityAdditions(names?: string[], by?: string | null) {
  const author = by === 'witness' ? 'the witness' : by === 'resident' ? 'the resident' : null;
  return surfaceAdditionLabel(names, author);
}

/**
 * The layers drawn (the queue mocks' Task page): each layer numbered on a
 * rail, the rail running down to the next with its arrow, the layer's
 * state beside its number, and its activities as boxes, each with its
 * glyph and type, its name, who holds it and its state. A box opens the
 * activity.
 */
export function LayersDrawn({ layers, names, me, onOpen, hold }: { layers: DrawnLayer[]; names: Names; me: string; onOpen: (id: string) => void; hold?: (a: DrawnLayer['acts'][number]) => string }) {
  return (
    <ol className={w.layers} aria-label="Layers">
      {layers.map((l, i) => (
        <li key={l.n} className={w.layer}>
          <div className={w.rail}>
            <span className={`${w.num} ${w.numState[l.state]}`}>{l.n}</span>
            {i < layers.length - 1 && (
              <>
                <span className={w.line} aria-hidden />
                <span className={w.arrow} aria-hidden>
                  ▼
                </span>
              </>
            )}
          </div>
          <div className={w.layerBody}>
            <span className={l.state === 'open' ? w.layerLabelOpen : w.layerLabel}>{l.label}</span>
            <div className={w.boxes}>
              {l.acts.map((a) => (
                <button key={a.id} type="button" className={w.box} data-state={a.view} onClick={() => onOpen(a.id)} aria-label={`${a.name}, ${a.type}, ${a.view}`}>
                  <span className={w.boxHead}>
                    <span>
                      {a.glyph} {a.type}
                      {a.slot ? ` · ${a.slot}` : ''}
                    </span>
                    {a.gated && <span className={w.gated}>gated</span>}
                  </span>
                  <span className={w.boxName}>{a.name}</span>
                  {a.surfaceAdditions?.length ? <span className={w.meta}>{activityAdditions(a.surfaceAdditions, a.surfaceAdditionsBy)}</span> : null}
                  <span className={w.boxFoot}>
                    {hold ? <span className={w.meta}>{hold(a)}</span> : <Who assignee={a.assignee} names={names} me={me} />}
                    {a.view && <span className={w.stateWord[a.view as keyof typeof w.stateWord] ?? w.meta}>{stateWord(a.view, a.waived)}</span>}
                  </span>
                </button>
              ))}
            </div>
          </div>
        </li>
      ))}
    </ol>
  );
}

/**
 * A task's page, in the mock's order (client#85): the header with its
 * links (History among them on a house task), the blockers, what is open
 * now, the layers as a compact list, the task's controls, then everything
 * else it carries (the questions beside its steps, merge facts, what
 * waits on it, coder facts), on a house task the card with the note and
 * live runs, on a succession's its History card, its resets, Reset, Drop
 * and Archive. Every action on it is the server's list's (client#53). On
 * load focus lands on the Now panel's heading when the viewer has an
 * action there, else on the title.
 */
export function TaskPage({ number, names, overview }: { number: number; names: Names; overview: QueueOverview }) {
  const { space } = useQueueSpace();
  const nav = useWorkNav();
  const page = useTaskPage(number);
  const titleRef = useRef<HTMLHeadingElement>(null);
  const nowRef = useRef<HTMLHeadingElement>(null);
  const focused = useRef<number | null>(null);
  useEffect(() => {
    if (!page.data || focused.current === number) return;
    focused.current = number;
    (hasNowAction(page.data) ? nowRef.current : titleRef.current)?.focus();
  }, [page.data, number]);
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const p: QueueTaskPage = page.data;
  const { task, layers, waiting_tasks: waitingTasks, history } = p;
  const list = taskList(p);
  const merge = p.merge ?? null;
  const byStep = questionsByStep(layers, p.questions);
  // The open layer's steps say their merge wait and coder facts in their Now blocks; the rest are said here.
  const elsewhere = layers.filter((_, i) => task.status !== 'open' || i !== task.open_layer).flat();
  const awaiting = elsewhere.filter((a) => a.awaiting_merge);
  const coder = elsewhere.filter(hasCoderFacts);
  const below = byStep.length > 0 || !!merge || waitingTasks.length > 0 || awaiting.length > 0 || coder.length > 0;
  const running = layers.flat().filter((a) => a.view === 'active' && a.assignee.startsWith('resident:'));
  // A house queue task's history is read in its thread (client#85); a succession's keeps its card.
  const house = space.kind === 'house';
  return (
    <>
      <WorkBack parent="" />
      <TaskHeader page={p} names={names} overview={overview} titleRef={titleRef} />
      <Blockers page={p} names={names} overview={overview} />
      <NowPanel page={p} names={names} overview={overview} headingRef={nowRef} />
      {task.status === 'open' && <TaskGates number={task.number} page={p} names={names} overview={overview} />}
      <section className={css.card} aria-label="Layers">
        <h2 className={css.heading}>Layers</h2>
        <LayerList layers={layers} open={task.status === 'open' ? task.open_layer : null} names={names} onOpen={(id) => nav(workPath.activity(task.number, id))} />
      </section>
      <TaskControls page={p} overview={overview} noteElsewhere={house} />
      {below && (
        <section className={css.card} aria-label="Beside the steps">
          {/* Questions beside their asking steps, by citation, never as rows in the layers (sunna#197); a removed step's kept under its id. */}
          {byStep.map((g) => {
            const step = layers.flat().find((a) => a.act_id === g.step);
            return (
              <QuestionsBeside
                key={g.step}
                questions={g.questions}
                names={names}
                removed={g.removed}
                title={`Questions beside ${g.step}${step ? ` · ${actName(step)}` : ''}`}
                href={(q) => questionHref(task.number, q)}
              />
            );
          })}
          {/* The latest return, refusal or re-run beside resolve-conflicts, the bounce count and an escalation (sunna#201 to #204). */}
          {merge && <MergeFacts merge={merge} layers={layers} questions={p.questions} task={task.number} />}
          {waitingTasks.length > 0 && (
            <p className={css.meta}>
              Tasks waiting on this: {waitingTasks.map((t) => `#${t.number} ${t.title}${t.reason ? ` (${t.reason})` : ''}`).join('; ')}
            </p>
          )}
          {/* An approved merge's review waiting (sunna#118, #140), said here, with the attach when the list offers it. */}
          {awaiting.map((a) => (
            <div key={a.act_id} aria-label={`${actName(a)} waiting on its merge`}>
              <span className={w.meta}>
                {a.act_id} · {actName(a)}
              </span>
              <MergeWaiting task={task.number} a={a} names={names} attach={!!actionOf(stepList(p, a.act_id), 'attach_pr')?.enabled} />
            </div>
          ))}
          {/* Each step's coder facts (sunna#218, #219): where its handoff stands, a limit's block by its source turn, and each delegated run. */}
          {coder.map((a) => (
            <div key={`coder-${a.act_id}`} aria-label={`${actName(a)}: her coder`}>
              <span className={w.meta}>
                {a.act_id} · {actName(a)}
              </span>
              <CoderStep a={a} />
            </div>
          ))}
        </section>
      )}
      {house ? (
        <NoteAndRuns page={p} running={running} names={names} />
      ) : (
        <details className={css.card} open={layers.flat().some((a) => a.view === 'active')}>
          <summary className={css.heading}>History · {history.length}</summary>
          <History rows={history} names={names} />
          {running.map((a) => (
            <RunNow key={a.act_id} a={a} names={names} />
          ))}
        </details>
      )}
      <Resets resets={p.resets ?? []} names={names} />
      {(actionOf(list, 'reset') || actionOf(list, 'reset_documents')) && <ResetTask task={task.number} own={task.template} templates={overview.templates} reset={actionOf(list, 'reset')} resetDocuments={actionOf(list, 'reset_documents')} />}
      <DropArchive page={p} />
    </>
  );
}

/**
 * The task's header (client#85): number, project and status; the title;
 * the owner; labels and priority; the outcome clamped to two lines with
 * Show more, which holds the lineage and template lines; the closed note
 * or a check-in's start notes; and the links row.
 */
function TaskHeader({ page, names, overview, titleRef }: { page: QueueTaskPage; names: Names; overview: QueueOverview; titleRef: Ref<HTMLHeadingElement> }) {
  const { task, history } = page;
  const { space } = useQueueSpace();
  const [more, setMore] = useState(false);
  // A task a schedule opened has no backlog place (sunna/work#9): read from what opened it, never from its project or its steps (sunna/checkins#9).
  const scheduled = task.schedule != null;
  const lineage = lineageLines(page);
  return (
    <header className={css.column} aria-label="The task">
      <span className={w.meta}>
        #{task.number} · {task.project} · {task.archived_at ? 'archived' : task.status}
      </span>
      <h1 className={w.pageTitle} ref={titleRef} tabIndex={-1}>
        {task.title}
      </h1>
      <QueueCopy header kind="task" target={task.number} />
      <span className={css.meta}>Owner {nameOf(names, task.owner)}</span>
      {task.schedule && <ScheduleLine task={task} />}
      {!scheduled && <TaskClassification key={task.number} page={page} overview={overview} names={names} />}
      <p className={more ? css.text : `${css.text} ${w.clamped}`}>{task.outcome}</p>
      <div>
        <button type="button" className={css.linkButton} aria-expanded={more} onClick={() => setMore(!more)}>
          {more ? 'Show less' : 'Show more'}
        </button>
      </div>
      {more && (
        <div className={css.column} aria-label="Lineage">
          {lineage.map((l) => (
            <p key={l} className={css.meta}>
              {l}
            </p>
          ))}
          <p className={css.meta}>
            {fromLine(task)}
            {/* The version it was opened from or reset onto (sunna#90, #205). */}
            {task.template && task.template_version != null ? `, version ${task.template_version}` : ''}
          </p>
        </div>
      )}
      {/* What happened to it, each note from its own event (sunna#147). */}
      {task.closed && <p className={css.text}>{task.closed}</p>}
      {scheduled &&
        history
          .filter((line) => line.what === 'check-in start' && line.note?.includes('end unrecorded'))
          .map((line, i) => (
            <p key={`${line.act_id}-${i}`} className={css.text}>
              {line.note}
            </p>
          ))}
      <TaskLinks thread={space.kind === 'house' ? page.thread : undefined} number={task.number} counts={page.counts} />
    </header>
  );
}

/**
 * The blockers (client#85): the questionable mark first, with its answer
 * moves for whoever the list allows, then a line for each task it waits
 * on with its reason, Stop waiting on each the list offers, opening its
 * own reason field.
 */
function Blockers({ page, names, overview }: { page: QueueTaskPage; names: Names; overview: QueueOverview }) {
  const { task, waits_on: waitsOn } = page;
  if (!task.mark && waitsOn.length === 0 && !task.blocked) return null;
  return (
    <section className={css.card} aria-label="Blockers">
      <h2 className={css.heading}>Blockers</h2>
      <MarkBlocker page={page} overview={overview} names={names} />
      {/* What its waits are doing (client#90), between the mark and the waits it names; Stop waiting stays on each wait's line. */}
      <WaitBanner task={task} />
      {waitsOn.map((t) => (
        <WaitLine key={t.number} task={task.number} t={t} stop={actionOf(taskList(page), 'stop_waiting', t.number)} />
      ))}
    </section>
  );
}

/** One task it waits on (sunna#144): the line, and Stop waiting with its own reason field when the list offers it. */
function WaitLine({ task, t, stop }: { task: number; t: QueueTaskWait; stop?: QueueAction }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useDraft(draftKey('work', 'task', task, 'unwait', t.number));
  const prefix = `unwait-${task}-${t.number}`;
  const reasons = reasonLines(prefix, stop ? [stop] : []);
  return (
    <div className={css.column} aria-label={`Waits on task #${t.number}`}>
      <div className={w.moveRow}>
        <span className={css.text}>
          Waits on task #{t.number} {t.title}
          {t.reason ? `: ${t.reason}` : ''}
        </span>
        {stop && <ActionButton a={stop} label="Stop waiting" describedBy={reasons.of(stop)} expanded={open} onPress={() => setOpen(!open)} />}
      </div>
      <Reasons lines={reasons.lines} />
      {stop?.enabled && open && (
        <div className={css.column}>
          <TextArea cite label="Why it no longer waits" value={reason} onChange={(e) => setReason(e.target.value)} />
          <MoveConsequences a={stop} />
          <div className={w.moveRow}>
            <ConfirmButton
              label="Stop waiting"
              saving={act.busy}
              missing={firstMissing(stop.needs, { note: reason, reason })}
              onPress={() => void act.run(() => qa.queueTaskUnwait(task, t.number, reason.trim()).then(() => (setReason(''), setOpen(false), `Task #${task} no longer waits on task #${t.number}.`)), QUEUE)}
            />
            <button type="button" className={css.quiet} onClick={() => setOpen(false)}>
              Cancel
            </button>
          </div>
        </div>
      )}
      <Said said={act.said} />
    </div>
  );
}

/** The controls row's actions, in its order, with their words (client#85). */
const CONTROLS: [action: string, label: string][] = [
  ['new_activity', 'New activity'],
  ['wait', 'Waits…'],
  ['labels', 'Labels…'],
  ['mark', 'Mark questionable'],
  ['waive_all', 'Waive all my reviews'],
  ['unwaive_all', 'Unwaive all my reviews'],
  ['note', 'Note…'],
];

/**
 * The controls row (client#85): New activity, Waits…, Labels…, Mark
 * questionable, Waive all my reviews or Unwaive all my reviews, Note…,
 * each only as the list allows, forms opening in a sheet; a press's
 * result shows under the row. On a house task Note… is not here: it is
 * offered once, in the card under the layers.
 */
function TaskControls({ page, overview, noteElsewhere }: { page: QueueTaskPage; overview: QueueOverview; noteElsewhere: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const nav = useWorkNav();
  const act = useAct();
  const sheet = useOpenAction();
  const [pressing, setPressing] = useState<string | null>(null);
  const list = taskList(page);
  const task = page.task.number;
  if (!list)
    return (
      <section className={css.card} aria-label="Controls">
        <p className={css.note}>{NO_ACTIONS}</p>
      </section>
    );
  const shown = CONTROLS.filter(([name]) => !(noteElsewhere && name === 'note')).flatMap(([name, label]) => list.filter((x) => x.action === name).map((x) => ({ x, label })));
  if (shown.length === 0) return null;
  const reasons = reasonLines(`controls-${task}`, shown.map((s) => s.x));
  const direct = (name: string, work: () => Promise<string>) => {
    setPressing(name);
    void act.run(work, QUEUE).finally(() => setPressing(null));
  };
  const press = (x: QueueAction) => {
    if (x.action === 'new_activity') return nav(workPath.newActivity(task));
    if (x.action === 'waive_all') return direct(x.action, () => qa.queueStandWaiver(task).then(() => 'Your reviews on this task are waived, now and as each becomes ready.'));
    if (x.action === 'unwaive_all')
      return direct(x.action, () => qa.queueWithdrawWaiver(task).then(() => 'Your later reviews on this task are no longer waived; those already waived stay waived, each unwaived on its own page.'));
    sheet.toggle(x.action);
  };
  const opened = shown.find((s) => s.x.action === sheet.open && s.x.enabled);
  return (
    <section className={css.card} aria-label="Controls">
      <div className={w.moveRow}>
        {shown.map(({ x, label }) => (
          <ActionButton key={x.action} a={x} label={label} describedBy={reasons.of(x)} saving={act.busy && pressing === x.action} expanded={['wait', 'labels', 'mark', 'note'].includes(x.action) ? sheet.open === x.action : undefined} onPress={() => press(x)} />
        ))}
      </div>
      <Reasons lines={reasons.lines} />
      {opened && (
        <Sheet label={opened.label.replace('…', '')} onClose={sheet.close}>
          {opened.x.action === 'wait' && <WaitForm page={page} overview={overview} a={opened.x} onDone={sheet.close} />}
          {opened.x.action === 'labels' && <LabelsForm page={page} overview={overview} />}
          {opened.x.action === 'mark' && <MarkMoves page={page} overview={overview} only={['mark']} onDone={sheet.close} />}
          {opened.x.action === 'note' && (
            /* A note-only move (sunna#159): moving nothing. */
            <NoteTask busy={act.busy} onNote={(n) => direct('note', () => qa.queueNote(task, n).then(() => (sheet.close(), `Noted on task #${task}.`)))} />
          )}
        </Sheet>
      )}
      <Said said={act.said} />
    </section>
  );
}

/**
 * A house task's note and live runs (client#85), in one small card
 * under the layers where its History card was: the note-only move
 * (sunna#159) as the list offers it, held with its reasons when
 * disabled, and each active resident step's live run lines. The note is
 * never in the thread's composer.
 */
function NoteAndRuns({ page, running, names }: { page: QueueTaskPage; running: QueueActivity[]; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const task = page.task.number;
  const note = actionOf(taskList(page), 'note');
  if (!note && running.length === 0) return null;
  const reasons = reasonLines(`note-${task}`, note ? [note] : []);
  return (
    <section className={css.card} aria-label="Task note and live runs">
      {note?.enabled && <NoteTask busy={act.busy} onNote={(n) => void act.run(() => qa.queueNote(task, n).then(() => `Noted on task #${task}.`), QUEUE)} />}
      {note && !note.enabled && (
        <>
          <div className={w.moveRow}>
            <ActionButton a={note} label="Note…" describedBy={reasons.of(note)} onPress={() => {}} />
          </div>
          <Reasons lines={reasons.lines} />
        </>
      )}
      <Said said={act.said} />
      {running.map((a) => (
        <RunNow key={a.act_id} a={a} names={names} />
      ))}
    </section>
  );
}

/** Waits… (sunna#144): today's add-wait form, in a sheet. */
function WaitForm({ page, overview, a, onDone }: { page: QueueTaskPage; overview: QueueOverview; a: QueueAction; onDone: () => void }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const task = page.task.number;
  const [on, setOn] = useDraft(draftKey('work', 'task', task, 'waits-on'));
  const [reason, setReason] = useDraft(draftKey('work', 'task', task, 'wait-reason'));
  const choices = overview.tasks.filter((t) => t.number !== task && t.status === 'open' && !page.waits_on.some((x) => x.number === t.number));
  return (
    <div className={css.column}>
      <Select label="Wait on task" value={on} onChange={setOn}>
        <option value="">Choose a task</option>
        {choices.map((t) => (
          <option key={t.number} value={String(t.number)}>
            #{t.number} {t.title}
          </option>
        ))}
      </Select>
      <TextArea cite label="Why it waits" value={reason} onChange={(e) => setReason(e.target.value)} />
      <MoveConsequences a={a} />
      <div className={w.moveRow}>
        <ConfirmButton
          label="Wait on it"
          saving={act.busy}
          missing={firstMissing(['task', ...a.needs], { task: on, reason, note: reason })}
          onPress={() => void act.run(() => qa.queueTaskWait(task, Number(on), reason.trim()).then(() => (setOn(''), setReason(''), onDone(), `Task #${task} waits on task #${on}.`)), QUEUE)}
        />
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** Drop and Archive, last (sunna#120): each for whoever the list allows, with the reason both take. */
function DropArchive({ page }: { page: QueueTaskPage }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const { task } = page;
  const [note, setNote] = useDraft(draftKey('work', 'task', task.number, 'note'));
  const list = taskList(page);
  const drop = actionOf(list, 'drop');
  const archive = actionOf(list, 'archive');
  if (!drop && !archive) return null;
  const reasons = reasonLines(`close-${task.number}`, [drop, archive].filter((x): x is QueueAction => !!x));
  const missing = (x: QueueAction) => firstMissing(x.needs, { note, reason: note });
  const confirm = (x: QueueAction, label: string, words: string, work: () => Promise<string>) =>
    x.enabled ? (
      <Confirm label={missing(x) ? `${label}: say why first` : act.busy ? 'Saving…' : label} confirm={words} disabled={act.busy || !!missing(x)} onConfirm={() => void act.run(work, QUEUE)} />
    ) : (
      <ActionButton a={x} label={label} quiet describedBy={reasons.of(x)} onPress={() => {}} />
    );
  return (
    <section className={css.card} aria-label="Drop or archive">
      <Field label={drop && archive ? 'Why it is dropped or archived' : drop ? 'Why it is dropped' : 'Why it is archived'} value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={w.moveRow}>
        {drop && confirm(drop, 'Drop the task', 'Drop it? What waits on it is released.', () => qa.queueDrop(task.number, note).then(() => (setNote(''), `Task #${task.number} dropped.`)))}
        {/* Archive (sunna#120): for a task made by mistake; dropped first if open, then out of every list. */}
        {archive &&
          confirm(
            archive,
            'Archive',
            task.status === 'open' ? 'Archive it as made by mistake? It is dropped, what waits on it is released, and it leaves every list.' : 'Archive it as made by mistake? It leaves every list.',
            () => qa.queueArchive(task.number, note).then(() => (setNote(''), `Task #${task.number} archived.`)),
          )}
      </div>
      <Reasons lines={reasons.lines} />
      <Said said={act.said} />
    </section>
  );
}

/**
 * The task's links (client#85), each opening its Work tab filtered
 * to the task: Chat with the viewer's unread in the task's threads,
 * Questions with its open questions, Records plain. Records replaces the
 * Documents card, its moves there (client#35).
 */
export function TaskLinks({ number, counts, thread }: { number: number; thread?: string; counts?: { chat_unread: number; open_questions: number } }) {
  const nav = useWorkNav();
  const links = [
    { label: 'Chat', path: workPath.chat(null, { task: number }), count: counts?.chat_unread ? `${counts.chat_unread} unread` : null },
    { label: 'Questions', path: workPath.questions({ task: number }), count: counts?.open_questions ? `${counts.open_questions} open` : null },
    { label: 'Records', path: workPath.records({ task: number }), count: null },
  ];
  if (thread) links.push({ label: 'History', path: workPath.chat(thread, { task: number, events: 1 }), count: null });
  return (
    <nav className={w.linksRow} aria-label="The task in Work">
      {links.map((l) => (
        <a
          key={l.label}
          className={w.taskLink}
          href={workHref(l.path)}
          onClick={(e) => {
            e.preventDefault();
            nav(l.path);
          }}
        >
          {l.label}
          {l.count ? ` · ${l.count}` : ''} ›
        </a>
      ))}
    </nav>
  );
}

function History({ rows, names }: { rows: QueueTaskPage['history']; names: Names }) {
  if (rows.length === 0) return <p className={css.note}>Nothing yet.</p>;
  return (
    <ul className={css.list}>
      {rows.map((h, i) => (
        <li key={i} className={css.meta} style={{ padding: '4px 0' }}>
          {new Date(h.at).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })} · {historyLine(h, names)}
        </li>
      ))}
    </ul>
  );
}

type Fields = { type: string; assignee: string; artifact: string; destination: string; action: string; optional: boolean; throwback: string; layer: number; surfaceAdditions: string };

const fieldsOf = (a: QueueActivity, layer: number): Fields => ({
  type: a.type,
  assignee: a.assignee,
  artifact: a.artifact ?? '',
  destination: a.destination ?? '',
  action: a.action ?? '',
  optional: a.optional,
  throwback: a.throwback ?? '',
  surfaceAdditions: (a.surface_additions ?? []).join(', '),
  layer,
});

const blank = (open: number): Fields => ({ type: '', assignee: '', artifact: '', destination: '', action: '', optional: false, throwback: '', layer: open, surfaceAdditions: '' });

/**
 * One activity (the queue mocks' Activity): where it stands, with the
 * same Now block the task's page shows, from the same list (client#85,
 * client#53), then what it is, edited while it is pending and saved
 * through the task's layer edit (sunna#85) with the rest of the task as
 * it stands, for whoever the list lets add activities. Its name is the
 * template's and is not changed here.
 */
export function ActivityPage({ number, actId, names, overview }: { number: number; actId: string; names: Names; overview: QueueOverview }) {
  const page = useTaskPage(number);
  // The moves' line lives here, so a move refused on a step a reset removed stays said once the page reads it gone (sunna#206).
  const moving = useAct();
  // A suggested review's link opens the gate sheet here (sunna/queue#29).
  const [gates, setGates] = useState(false);
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const { task, layers, history, questions } = page.data;
  const merge = page.data.merge ?? null;
  const layer = layers.findIndex((l) => l.some((a) => a.act_id === actId));
  const a = layer >= 0 ? layers[layer].find((x) => x.act_id === actId) : undefined;
  // A step a reset removed: cancelled or replaced (sunna#205, #206); a withdrawn question has its own page.
  if (!a && !isQuestionCitation(actId) && removedBy(page.data.resets ?? [], actId)) return <RemovedStep page={page.data} actId={actId} names={names} refusal={moving.said} />;
  // A question's own page, by its citation or an old question activity's id (sunna#197).
  if (!a || isQuestionCitation(actId)) return <QuestionPage number={number} id={actId} page={page.data} names={names} overview={overview} />;
  const beside = questionsBeside(questions, a.act_id);
  const live = a.view === 'ready' || a.view === 'active';
  const mine = a.assignee === overview.me;
  // The layer edit is the list's: whoever it lets add an activity edits one (client#53).
  const mayEdit = !!actionOf(taskList(page.data), 'new_activity')?.enabled;
  return (
    <>
      <WorkBack parent={workPath.task(number)} labels={{ [workPath.task(number)]: task.title }} />
      <span className={w.meta}>
        {a.act_id} · layer {layer + 1}
      </span>
      <span className={w.typeWord}>
        {glyph(a.type)} {a.type}
      </span>
      <h1 className={w.pageTitle}>{actName(a)}</h1>
      <QueueCopy header kind="step" target={a.act_id} />
      {/* The task's waits, the same banner as its page and its card (client#90), Stop waiting on the task's page. */}
      <WaitBanner task={task} stopWaiting={mayStopWaiting(task, overview.me)} />
      {a.artifact && isPrCitation(a.artifact) && (
        <div className={css.row}>
          <span className={w.meta}>{a.artifact}</span>
          <SlotCopy target={a.artifact_target} />
        </div>
      )}
      <section className={css.card} aria-label="Where it stands">
        <p className={css.subheading}>
          {a.view === 'ready' && mine ? 'Ready for you' : `${a.view[0].toUpperCase()}${a.view.slice(1)}`}
          <span className={css.meta}>
            {' '}
            · {nameOf(names, a.assignee)}
            {a.ready_at && live ? ` · ready ${since(a.ready_at)} ago` : ''}
          </span>
        </p>
        <NowBlock page={page.data} a={a} names={names} overview={overview} head={false} openStep={false} act={moving} />
        {/* Its plugin, and what the plugin suggests as advice (sunna/queue#27, #29). */}
        <PluginFacts a={a} onGates={task.status === 'open' ? () => setGates(true) : undefined} />
        {/* Resolve-conflicts shows the merge pass's latest beside it (sunna#204). */}
        {a.type === 'resolve-conflicts' && merge && <MergeFacts merge={merge} layers={layers} questions={questions} task={number} all={false} />}
      </section>
      <StepSettings a={a} />
      {gates && <TaskGates number={number} page={page.data} names={names} overview={overview} startOpen />}
      {/* After a return, the as-built and PR reviews judge by the resolution range-diff (sunna#202). */}
      {merge?.range_diff && showsRangeDiff(layers, a) && <RangeDiff diff={merge.range_diff} />}
      {/* Questions beside it, by citation (sunna#197); asking one is the list's, in the block above. */}
      {beside.length > 0 && (
        <section className={css.card} aria-label="Questions">
          <QuestionsBeside questions={beside} names={names} href={(q) => questionHref(number, q)} />
        </section>
      )}
      {mayEdit && !task.schedule && <ActivityForm key={a.act_id} task={task} layers={layers} a={a} layer={layer} names={names} overview={overview} />}
      <section className={css.card} aria-label="History">
        <h2 className={css.heading}>History</h2>
        <History rows={history.filter((h) => h.act_id === a.act_id || beside.some((q) => h.act_id === q.citation))} names={names} />
      </section>
    </>
  );
}

const STATUS_WORD: Record<QueueQuestion['status'], string> = { open: 'Open', answered: 'Answered', withdrawn: 'Withdrawn', superseded: 'Superseded' };

const when = (iso: string | null) => (iso ? new Date(iso).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }) : '');

/**
 * A question's own page (sunna#197), by its citation or an old alias:
 * who asked it, who answers it (and the task's owner when that is someone
 * else), the decision, the lean ("not recorded" on a migrated one that
 * never had one), its subject and discussion where given, its status, and
 * its answer, withdrawal or successor. Its answerer answers in its box; a
 * resident answerer may pass it to a witness (sunna#178). More moves holds
 * only Withdraw and Supersede: no Finish, Skip, Reopen or Own layer, since
 * a question is no activity and nothing reopens it. Each move is the
 * server's list's (client#53): Answer, Pass it on, Withdraw and Supersede
 * show as it gives them, disabled with its reasons, and with no list the
 * page shows none and says so.
 */
export function QuestionPage({ number, id, page, names, overview }: { number: number; id: string; page: QueueTaskPage; names: Names; overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const found = questionBy(page.questions, id);
  // Not on the task page as read: the one-question read resolves a citation or an old alias.
  const one = useQuery({ queryKey: [...QUEUE, 'task', number, 'question', id], queryFn: () => qa.queueQuestion(number, id), enabled: !found, retry: false });
  const q = found ?? one.data?.question;
  const act = useAct();
  const [answer, setAnswer] = useDraft(draftKey('work', 'answer', number, q?.citation ?? id));
  const [more, setMore] = useState(false);
  const [superseding, setSuperseding] = useState(false);
  if (!q) return one.isPending && !one.isError ? <p className={css.note}>Reading…</p> : <p className={css.refused}>Task #{number} has no activity or question {id}.</p>;
  const { task, layers, history } = page;
  const step = layers.flat().find((a) => a.act_id === q.asks);
  const open = q.status === 'open';
  const list = questionList(page, q.citation);
  const answerAct = actionOf(list, 'answer');
  const route = actionOf(list, 'route');
  const withdraw = actionOf(list, 'withdraw');
  const supersede = actionOf(list, 'supersede');
  const closing = [withdraw, supersede].filter((x): x is QueueAction => !!x);
  const reasons = reasonLines(`question-${q.citation.replace(/[^A-Za-z0-9-]/g, '-')}`, [answerAct, route, withdraw, supersede].filter((x): x is QueueAction => !!x));
  const link = (cite: string) => questionHref(number, { ...q, citation: cite });
  return (
    <>
      <WorkBack parent={workPath.task(number)} labels={{ [workPath.task(number)]: task.title }} />
      <span className={w.meta}>
        {q.citation} · beside{' '}
        <a className={css.linkButton} href={workHref(workPath.activity(number, q.asks))}>
          {q.asks}
          {step ? ` · ${actName(step)}` : ''}
        </a>
        {q.removed ? ' (removed)' : ''}
        {q.alias ? ` · was ${q.alias}` : ''}
      </span>
      <span className={w.typeWord}>{glyph('question')} question</span>
      <h1 className={w.pageTitle}>{decisionWords(q)}</h1>
      <QueueCopy header kind="question" target={q.citation} />
      <section className={css.card} aria-label="Where it stands">
        <p className={css.subheading}>
          {STATUS_WORD[q.status]}
          <span className={css.meta}>
            {' '}
            · asked by {askerWords(q, names)}
            {q.asked_at ? ` ${since(q.asked_at)} ago` : ''}
          </span>
        </p>
        <div className={css.column} aria-label="The question">
          <p className={css.meta}>Asked by {askerWords(q, names)}</p>
          <p className={css.meta}>Answered by {nameOf(names, q.answerer)}{q.owner && q.owner !== q.answerer ? ` · the task's owner ${nameOf(names, q.owner)}` : ''}</p>
          <p className={css.text}>Decision: {decisionWords(q)}</p>
          <p className={css.text}>Lean: {leanWords(q)}</p>
          {q.subject && (
            <p className={css.meta}>
              Subject:{' '}
              <a className={css.linkButton} href={workHref(workPath.doc(q.subject))}>
                {q.subject}
              </a>
            </p>
          )}
          {q.discussion && (
            <p className={css.meta}>
              Discussion:{' '}
              <a className={css.linkButton} href={workHref(workPath.chat(q.discussion))}>
                {q.discussion}
              </a>
            </p>
          )}
          {q.supersedes && (
            <p className={css.meta}>
              Supersedes{' '}
              <a className={css.linkButton} href={link(q.supersedes)}>
                {q.supersedes}
              </a>
            </p>
          )}
          {q.superseded_by && (
            <p className={css.meta}>
              Superseded by{' '}
              <a className={css.linkButton} href={link(q.superseded_by)}>
                {q.superseded_by}
              </a>
              {q.closed_by ? ` · ${nameOf(names, q.closed_by)}` : ''}
              {q.closed_at ? `, ${when(q.closed_at)}` : ''}
            </p>
          )}
        </div>
        {q.status === 'answered' && (
          <div aria-label="The answer">
            <p className={css.text}>{q.answer}</p>
            <p className={css.meta}>
              Answered by {nameOf(names, q.answered_by ?? q.answerer)}
              {q.answered_at ? `, ${when(q.answered_at)}` : ''}
            </p>
          </div>
        )}
        {q.status === 'withdrawn' && (
          <div aria-label="The withdrawal">
            <p className={css.text}>Withdrawn{q.note ? `: ${q.note}` : ''}</p>
            <p className={css.meta}>
              By {q.closed_by ? nameOf(names, q.closed_by) : 'someone'}
              {q.closed_at ? `, ${when(q.closed_at)}` : ''}
            </p>
          </div>
        )}
        {open && list === null && <p className={css.note}>{NO_ACTIONS}</p>}
        {open && answerAct && !answerAct.enabled && <ActionButton a={answerAct} label="Answer" primary describedBy={reasons.of(answerAct)} onPress={() => {}} />}
        {open && route && !route.enabled && <ActionButton a={route} label="Pass it to a witness" describedBy={reasons.of(route)} onPress={() => {}} />}
        {open && (
          <AnswerQuestion
            answerer={nameOf(names, q.answerer)}
            mine={!!answerAct?.enabled}
            busy={act.busy}
            answer={answer}
            onAnswerChange={setAnswer}
            onAnswer={(text) => void act.run(() => qa.answerQuestion(number, q.citation, text).then(() => (setAnswer(''), `${q.citation} is answered; ${q.asks} may close on it.`)), QUEUE)}
            // A resident answerer passes it to a witness (sunna#178); he sees her note.
            witnesses={route?.enabled ? overview.members.filter((m) => m.kind === 'witness') : []}
            onPass={(witness, note) => void act.run(() => qa.routeQuestion(number, q.citation, witness, note).then(() => `${q.citation} is with ${nameOf(names, witness)} now.`), QUEUE)}
            routed={q.routed ? { by: nameOf(names, q.routed.from), note: q.routed.note } : null}
          />
        )}
        {closing.length > 0 && (
          <div className={css.row}>
            <button type="button" className={css.secondary} aria-expanded={more} onClick={() => setMore(!more)}>
              {more ? 'Fewer moves' : 'More moves'}
            </button>
          </div>
        )}
        {closing.length > 0 && more && (
          <div className={css.column} aria-label="More moves">
            {withdraw && !withdraw.enabled && <ActionButton a={withdraw} label="Withdraw…" describedBy={reasons.of(withdraw)} onPress={() => {}} />}
            {supersede && !supersede.enabled && <ActionButton a={supersede} label="Supersede…" describedBy={reasons.of(supersede)} onPress={() => {}} />}
            {withdraw?.enabled && <WithdrawQuestion busy={act.busy} onWithdraw={(note) => void act.run(() => qa.withdrawQuestion(number, q.citation, note).then(() => `${q.citation} is withdrawn.`), QUEUE)} />}
            {supersede?.enabled && (superseding ? (
              <AskQuestion
                members={overview.members}
                superseding={q.citation}
                initial={{ answerer: q.answerer, decision: q.decision ?? '', lean: q.lean ?? '', subject: q.subject ?? undefined, discussion: q.discussion ?? undefined }}
                busy={act.busy}
                onCancel={() => setSuperseding(false)}
                onAsk={(asked) =>
                  void act.run(
                    () => qa.askQuestion(number, { asks: q.asks, ...asked, supersedes: q.citation }).then((r) => (setSuperseding(false), `Asked as ${r.citation}, superseding ${q.citation}.`)),
                    QUEUE,
                  )
                }
              />
            ) : (
              <div className={css.row}>
                <button type="button" className={css.secondary} disabled={act.busy} onClick={() => setSuperseding(true)}>
                  Supersede…
                </button>
              </div>
            ))}
          </div>
        )}
        <Reasons lines={reasons.lines} />
        <Said said={act.said} />
      </section>
      <section className={css.card} aria-label="History">
        <h2 className={css.heading}>History</h2>
        <History rows={historyOfQuestion(history, q)} names={names} />
      </section>
    </>
  );
}

/**
 * An activity's fields, existing or new (the queue mocks' Activity and
 * Activity · new). A new one needs a name, and adding it forks the
 * template for this task (sunna#90), said before it is added.
 */
export function ActivityForm({ task, layers, a, layer, names, overview }: { task: QueueTaskPage['task']; layers: QueueActivity[][]; a: QueueActivity | null; layer: number; names: Names; overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const nav = useWorkNav();
  const act = useAct();
  const open = task.open_layer ?? layers.length;
  const [f, setF] = useState<Fields>(() => (a ? fieldsOf(a, layer) : blank(open)));
  const [name, setName] = useState('');
  const [other, setOther] = useState(false);
  const set = (patch: Partial<Fields>) => setF({ ...f, ...patch });
  const pending = !a || a.status === 'pending';
  const fork = forkNote(task);
  // Pending work moves between the open layer and later ones; started work stays where it is.
  const layerChoices = Array.from({ length: Math.max(layers.length - open, 0) + 1 }, (_, k) => open + k);
  const docs = (task.documents ?? []).map((d) => d.citation ?? d.key).filter((c, i, all) => all.indexOf(c) === i);
  const earlier = layers.slice(0, f.layer).flat().filter((x) => x.act_id !== a?.act_id);
  const review = f.type === 'review';
  const gatedType = GATED.includes(f.type);
  const entry = (): QueueEditEntry => {
    const additions = surfaceAdditionNames(f.surfaceAdditions);
    const existing = a?.surface_additions ?? [];
    const changed = additions.length !== existing.length || additions.some((name, i) => name !== existing[i]);
    const fields = {
      type: f.type,
      assignee: f.assignee,
      artifact: f.artifact.trim() || null,
      destination: review || gatedType ? f.destination.trim() || null : null,
      action: review ? f.action || null : null,
      optional: f.optional,
      throwback: review ? f.throwback || null : null,
      ...(changed ? { surface_additions: additions } : {}),
    };
    return a ? { id: a.act_id, ...fields } : { name: name.trim(), ...fields };
  };
  const save = (to: number | null, said: string, note: string) =>
    void act.run(
      () =>
        qa.queueEditLayers(task.number, rearranged(layers, { id: a?.act_id ?? null, to, entry: to === null ? null : entry() }), note).then(() => {
          nav(workPath.task(task.number));
          return said;
        }),
      QUEUE,
    );
  const ready = !!f.type && !!f.assignee && (!!a || !!name.trim());
  return (
    <section className={css.card} aria-label="The activity">
      <h2 className={css.heading}>{a ? 'The activity' : 'New activity'}</h2>
      {!a && fork && <p className={w.warnNote}>{fork}</p>}
      {a ? (
        <div className={w.readOnly}>
          <span className={css.meta}>{task.template ? 'Named in the template' : 'Named for this task'}</span>
          <span>
            {actName(a)}
            {task.template && (
              <>
                {' '}
                <button type="button" className={css.linkButton} style={{ fontSize: 13 }} onClick={() => nav(workPath.template(task.template as string))}>
                  {task.template} ›
                </button>
              </>
            )}
          </span>
        </div>
      ) : (
        <>
          <Field label="Name" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} placeholder="What everyone will call it" />
          <span className={css.meta}>The name belongs to the fork, the way a template's names belong to the template.</span>
        </>
      )}
      {!pending && <p className={css.note}>It has started, so what it is stays as it is.</p>}
      <fieldset disabled={!pending} style={{ border: 'none', padding: 0, margin: 0, display: 'flex', flexDirection: 'column', gap: 10, minWidth: 0 }}>
        <Select label="Type" value={f.type} onChange={(v) => set({ type: v })}>
          {!f.type && <option value="">Choose…</option>}
          {[...new Set([...TYPES, ...(f.type ? [f.type] : [])])].map((t) => (
            <option key={t} value={t}>
              {glyph(t)} {t}
            </option>
          ))}
        </Select>
        <Select label="Held by" value={f.assignee} onChange={(v) => set({ assignee: v })}>
          {!f.assignee && <option value="">Choose…</option>}
          <HolderOptions overview={overview} names={names} type={f.type} current={a?.assignee} />
        </Select>
        <Select label="Layer" value={String(f.layer)} onChange={(v) => set({ layer: Number(v) })}>
          {pending ? (
            layerChoices.map((i) => (
              <option key={i} value={String(i)}>
                {i < layers.length ? `${i + 1}${i === open ? ' · open now' : ''}` : '+ a new layer'}
              </option>
            ))
          ) : (
            <option value={String(layer)}>{layer + 1}</option>
          )}
        </Select>
        {open > 0 && pending && <span className={css.meta}>Layer {open} is done, so nothing new goes before layer {open + 1}.</span>}
        {other ? (
          <Field label="Works on (a citation)" value={f.artifact} onChange={(e) => set({ artifact: e.target.value })} />
        ) : (
          <Select label={a ? 'Works on' : 'Works on (optional)'} value={f.artifact} onChange={(v) => (v === '__other' ? (setOther(true), set({ artifact: '' })) : set({ artifact: v }))}>
            <option value="">No document</option>
            {[...new Set([...docs, ...(f.artifact ? [f.artifact] : [])])].map((d) => (
              <option key={d} value={d}>
                {d.startsWith('slot:') ? `${d.slice(5)} (not yet filled)` : d}
              </option>
            ))}
            <option value="__other">Another document…</option>
          </Select>
        )}
        {review && (
          <Select label="Approving lets" value={f.action} onChange={(v) => set({ action: v })}>
            <option value="">nothing gated</option>
            {GATED.map((g) => (
              <option key={g} value={g}>
                {LETS[g] ?? g}
              </option>
            ))}
          </Select>
        )}
        {(review || gatedType) && <Field label="Destination (house, main, email…)" value={f.destination} onChange={(e) => set({ destination: e.target.value })} />}
        {review && (
          <Select label="If refused, back to" value={f.throwback} onChange={(v) => set({ throwback: v })}>
            <option value="">the reviewer picks</option>
            {earlier.map((x) => (
              <option key={x.act_id} value={x.act_id}>
                {layers.findIndex((l) => l.includes(x)) + 1} · {actName(x)}
              </option>
            ))}
          </Select>
        )}
        <Field
          label="Families or selections to expand"
          value={f.surfaceAdditions}
          onChange={(e) => set({ surfaceAdditions: e.target.value })}
          placeholder="Comma-separated, optional"
        />
        {!a && !f.type && <p className={css.note}>A review asks what approving lets happen and where a refusal sends the work; a send, publish, merge or promote asks for its review in the layer before. Those fields appear once a type is chosen.</p>}
        <label className={css.check}>
          <input type="checkbox" checked={f.optional} onChange={(e) => set({ optional: e.target.checked })} /> Optional: whoever holds it may skip it
        </label>
      </fieldset>
      <div className={css.row}>
        {a ? (
          <>
            <button type="button" className={css.primary} disabled={act.busy || !pending} onClick={() => save(f.layer, `${actName(a)} is saved.`, `Changed ${actName(a)} on the task page.`)}>
              Save changes
            </button>
            <button type="button" className={css.quiet} onClick={() => nav(workPath.task(task.number))}>
              Cancel
            </button>
            {pending && <Confirm label="Remove" confirm={fork && !task.forked ? 'Remove it? This forks the template for this task.' : 'Remove it?'} disabled={act.busy} onConfirm={() => save(null, `${actName(a)} is removed.`, `Removed ${actName(a)} on the task page.`)} />}
          </>
        ) : (
          <>
            <button type="button" className={css.primary} disabled={act.busy || !ready} onClick={() => save(f.layer, `${name.trim()} is added.`, `Added ${name.trim()} on the task page.`)}>
              Add the activity
            </button>
            <button type="button" className={css.quiet} onClick={() => nav(workPath.task(task.number))}>
              Cancel
            </button>
          </>
        )}
      </div>
      {!a && !ready && <span className={css.meta}>Adds once it has a name, a type and who holds it.</span>}
      <Said said={act.said} />
    </section>
  );
}

/** A new activity on a task (the queue mocks' Activity · new). */
export function NewActivityPage({ number, names, overview }: { number: number; names: Names; overview: QueueOverview }) {
  const page = useTaskPage(number);
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const { task, layers } = page.data;
  return (
    <>
      <WorkBack parent={workPath.task(number)} labels={{ [workPath.task(number)]: task.title }} />
      <span className={w.meta}>#{task.number} · new activity</span>
      <h1 className={w.pageTitle}>New activity</h1>
      <ActivityForm task={task} layers={layers} a={null} layer={task.open_layer ?? layers.length} names={names} overview={overview} />
    </>
  );
}

/**
 * Where a resident's runs of this activity are now (brain#119; the witness,
 * 2026-11-25: "some kind of intermediate status report in history at the
 * bottom of the task page to see if something is hanging"): how long each
 * has run, its turn, what that turn is doing and for how long, its rounds
 * and tool calls. Receipts, never words; read again every 15 seconds.
 * Each line names its run by its conversation's title (sunna#169), so two
 * runs, or an earlier and a later run of one step, never read as one; a
 * paused run says so.
 */
export function RunNow({ a, names }: { a: QueueActivity; names: Names }) {
  const { space } = useQueueSpace();
  const residentId = a.assignee.slice('resident:'.length);
  const line = useQuery({ queryKey: settingsKey(residentId, 'work'), queryFn: () => api.work(residentId), refetchInterval: PUSHED_FALLBACK_MS });
  const q = line.data;
  if (!q) return null;
  const who = nameOf(names, a.assignee);
  return (
    <>
      {runsHolding(q, a.act_id, space.kind === 'house').map(({ run, progress }) => (
        <p key={run.key ?? run.act} className={w.runNow}>
          {runNowLine(run, progress, who)}
        </p>
      ))}
    </>
  );
}

/**
 * What opened a scheduled task and when it ends (sunna/checkins#3,
 * sunna/queue#36): the schedule and its day, its timing, and that it
 * ends when the next one opens. A task opened by hand with timing shows
 * its timing alone.
 */
export function ScheduleLine({ task }: { task: QueueTask }) {
  const by = task.schedule;
  const t = task.timing;
  if (!by && !t) return null;
  const at = (iso: string | null) => (iso ? new Date(iso).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', ...(t?.time_zone ? { timeZone: t.time_zone } : {}) }) : null);
  const bits: string[] = [];
  if (by) bits.push(`Opened by the schedule ${by.key ?? 'unnamed'} for ${by.occurrence ?? 'its day'}`);
  if (t?.scheduled_for) bits.push(`scheduled for ${at(t.scheduled_for)}${t.time_zone ? ` (${t.time_zone})` : ''}`);
  if (t?.closes_at) bits.push(`it ends ${at(t.closes_at)}${by ? ', when the next one opens' : ''}`);
  return <p className={css.meta} aria-label="Its schedule">{bits.join(' · ')}.</p>;
}
