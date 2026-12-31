import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import { useAction } from '../state/useAction';
import { placeHref } from '../state/routes';
import { citationHref } from '../shell/paths';
import { TaskClassification } from './Classification';
import type { QueueActivity, QueueEditEntry, QueueMove, QueueOverview, QueueQuestion, QueueTask, QueueTaskPage, QueueTaskWait } from '../../api/types';
import { PluginFacts, StepSettings, TaskGates } from './Gates';
import { Confirm, Field, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { actName, historyLine, mergeGate, removedBy, showsRangeDiff, waivedLine, outOfRuns, runNowLine, runsHolding, drawLayers, forkNote, fromLine, GATED, glyph, isPrCitation, LETS, PR_SPELLINGS, prStored, holderChoices, mayAsk, nameOf, pin, preferredAnswerer, prReviewsAfter, stepWords, rearranged, since, takesPr, TYPES, wantsPr, type DrawnLayer, type Names, askerWords, decisionWords, heldByQuestions, historyOfQuestion, isQuestionCitation, leanWords, mayCloseQuestion, openQuestionsOn, questionBy, questionsBeside, questionsByStep, workLayers } from './queueText';
import { OwnLayerMove, ReopenFinished } from './OwnLayer';
import { AttachPr, MergeWaiting } from './AttachPr';
import { AnswerQuestion, AskQuestion, Lineage, NoteTask, QuestionsBeside, WithdrawQuestion } from './Questions';
import * as w from './work.css';
import { useQueueSpace } from './queueSpace';
import { useWorkNav, workHref, workPath } from './workRoutes';
import { WorkBack } from './WorkBack';
import { CoderStep, hasCoderFacts } from './CoderStep';
import { MergeFacts, RangeDiff, RemovedStep, Resets, ResetTask } from './MergePass';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { settingsKey } from '../settings/keys';
import { surfaceAdditionLabel, surfaceAdditionNames } from '../state/surfaceAdditions';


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

// The offer and the index's current location come from the same task
// read. Neither the viewer's role nor the project implies either one.
export function TaskProject({ page, names }: { page: QueueTaskPage; names: Names }) {
  const { space, api: queue, key } = useQueueSpace();
  const { task, move_projects: projects, unfinished_move: pending } = page;
  const act = useAction(key);
  const [open, setOpen] = useState(false);
  const [project, setProject] = useState('');
  const [answeredMove, setAnsweredMove] = useState<string>();
  const [note, setNote] = useDraft(draftKey('work', 'task', task.number, 'project'));
  const status = task.status !== 'open' && !task.closed ? ` · ${task.status}` : '';
  if (space.kind !== 'house') return (
    <span className={w.meta}>#{task.number} · {task.project}{status} · Only the house queue allows project changes.</span>
  );

  const path = task.index_doc;
  const href = page.index_citation ? citationHref({ kind: 'work' }, { doc: page.index_citation })
    : path && placeHref({ at: 'house', tab: 'records', path: `doc/${path}` });
  const move = () => void act.run(async () => {
    const answer = await queue.queueTaskProject(task.number, pending?.new_project ?? project, pending ? undefined : note.trim() || undefined);
    setAnsweredMove(answer.unfinished_move?.id);
    setOpen(false);
    setProject('');
    if (!pending) setNote('');
    return answer.message;
  });

  return (
    <div className={css.column}>
      <span className={w.meta}>
        #{task.number} · {projects && !pending ? (
          <button type="button" className={css.linkButton} aria-expanded={open} onClick={() => { setOpen(!open); act.clear(); }}>
            {task.project} · Move…
          </button>
        ) : task.project}{status}
        {path && href && <> · <a href={href} className={css.link}>Index</a></>}
      </span>
      {open && projects && !pending && (
        <section className={css.card} aria-label="Change project">
          {projects.length === 0 ? <p className={css.note}>There is no other open project this task can move to.</p> : (
            <>
              <Select label="Move to project" value={projects.includes(project) ? project : ''} onChange={setProject}>
                <option value="" disabled>Choose a project</option>
                {projects.map((p) => <option key={p} value={p}>{p}</option>)}
              </Select>
              <TextArea cite label="Move note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
            </>
          )}
          <div className={css.row}>
            {projects.length > 0 && <button type="button" className={css.primary} disabled={act.busy || !projects.includes(project)} onClick={move}>Move task</button>}
            <button type="button" className={css.quiet} disabled={act.busy} onClick={() => { setOpen(false); act.clear(); }}>Cancel</button>
          </div>
        </section>
      )}
      {pending && (
        <section className={css.card} aria-label="Unfinished index move">
          <p className={css.text}>
            {nameOf(names, pending.actor)} moved this task from {pending.old_project} to {pending.new_project} on <time dateTime={pending.since}>{when(pending.since)}</time>.
            {' '}The index move is unfinished (phase {pending.phase}).
          </p>
          <p className={css.mono}>{pending.old_path} → {pending.new_path}</p>
          {pending.stopped && <p className={css.refused}>Recovery stopped. {pending.last_failure}</p>}
          {pending.stopped && projects && <div className={css.row}>
            <button type="button" className={css.secondary} disabled={act.busy} onClick={move}>Resume index move</button>
          </div>}
        </section>
      )}
      <Said said={act.said?.refused || answeredMove === pending?.id ? act.said : null} />
    </div>
  );
}

/**
 * A task's page (the queue mocks' Task): its documents first (each with
 * its role, an empty slot "not yet", and Add a document), then its
 * layers drawn, where it came from, and New activity; what waits on it,
 * its history, and Drop.
 */
export function TaskPage({ number, names, overview }: { number: number; names: Names; overview: QueueOverview }) {
  const { key: QUEUE, api: qa, space } = useQueueSpace();
  const nav = useWorkNav();
  const page = useTaskPage(number);
  const act = useAct();
  const [note, setNote] = useDraft(draftKey('work', 'task', number, 'note'));
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const { task, layers, waits_on: waitsOn, waiting_tasks: waitingTasks, history }: QueueTaskPage = page.data;
  const mine = task.owner === overview.me || overview.me.startsWith('witness:');
  // A task a schedule opened has no backlog place (sunna/work#9): read from what opened it, never from its project or its steps (sunna/checkins#9).
  const openedBy = task.schedule;
  const scheduled = openedBy !== null;
  const mayEdit = task.status === 'open' && mine;
  const mayArchive = mine && !task.archived_at;
  // The reset buttons (sunna#205, #206): a witness's alone, on the house's queue, while the task is open.
  const mayReset = !scheduled && task.status === 'open' && overview.me.startsWith('witness:') && space.kind === 'house';
  const merge = page.data.merge ?? null;
  return (
    <>
      <WorkBack parent="" />
      <TaskProject key={`project-${number}`} page={page.data} names={names} />
      <h1 className={w.pageTitle}>{task.title}</h1>
      {!scheduled && <TaskClassification key={number} page={page.data} overview={overview} names={names} />}
      {scheduled && history.filter((line) => line.what === 'check-in start' && line.note?.includes('end unrecorded')).map((line) => (
        <p key={line.act_id} className={css.text}>{line.note}</p>
      ))}
      {/* What happened to it, each note from its own event (sunna#147). */}
      {task.closed && <p className={css.text}>{task.closed}</p>}
      <p className={css.text}>{task.outcome}</p>
      <p className={css.meta}>
        Owner {nameOf(names, task.owner)} · {fromLine(task)}
        {/* The version it was opened from or reset onto (sunna#90, #205). */}
        {task.template && task.template_version != null ? `, version ${task.template_version}` : ''}
      </p>
      {openedBy && <ScheduleLine task={task} />}
      <Lineage page={page.data} />
      <TaskWaits task={task.number} waitsOn={waitsOn} overview={overview} mayWait={mayEdit && !scheduled} />
      <TaskLinks number={task.number} counts={page.data.counts} />
      {/* Waive all my reviews (sunna#184): shown to a holder of a review on the task while it is open. */}
      {task.status === 'open' && layers.flat().some((a) => a.type === 'review' && a.assignee === overview.me) && (
        <WaiveMine task={task.number} standing={(page.data.waivers ?? []).includes(overview.me)} />
      )}
      {task.status === 'open' && <TaskGates number={task.number} page={page.data} names={names} overview={overview} />}
      <section className={css.card} aria-label="Layers">
        <div className={w.top}>
          <h2 className={css.heading}>Layers</h2>
          {mayEdit && !scheduled && (
            <button type="button" className={css.secondary} onClick={() => nav(workPath.newActivity(task.number))}>
              New activity
            </button>
          )}
        </div>
        <LayersDrawn layers={drawLayers(layers, task.open_layer)} names={names} me={overview.me} onOpen={(id) => nav(workPath.activity(task.number, id))} />
        {/* Questions beside their asking steps, by citation, never as rows in the layers (sunna#197); a removed step's kept under its id. */}
        {questionsByStep(layers, page.data.questions).map((g) => {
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
        {merge && <MergeFacts merge={merge} layers={layers} questions={page.data.questions} task={task.number} />}
        {waitingTasks.length > 0 && (
          <p className={css.meta}>
            Tasks waiting on this: {waitingTasks.map((t) => `#${t.number} ${t.title}${t.reason ? ` (${t.reason})` : ''}`).join('; ')}
          </p>
        )}
        {/* An approved merge's review waiting (sunna#118, #140), said here, with the attach when it can't see what it waits for. */}
        {layers
          .flat()
          .filter((a) => a.awaiting_merge)
          .map((a) => (
            <div key={a.act_id} aria-label={`${actName(a)} waiting on its merge`}>
              <span className={w.meta}>
                {a.act_id} · {actName(a)}
              </span>
              <MergeWaiting task={task.number} a={a} names={names} />
            </div>
          ))}
        {/* Each step's coder facts (sunna#218, #219): where its handoff stands, a limit's block by its source turn, and each delegated run. */}
        {layers
          .flat()
          .filter(hasCoderFacts)
          .map((a) => (
            <div key={`coder-${a.act_id}`} aria-label={`${actName(a)}: her coder`}>
              <span className={w.meta}>
                {a.act_id} · {actName(a)}
              </span>
              <CoderStep a={a} />
            </div>
          ))}
      </section>
      <details className={css.card} open={layers.flat().some((a) => a.view === 'active')}>
        <summary className={css.heading}>History · {history.length}</summary>
        <History rows={history} names={names} />
        {/* A note-only move (sunna#159): the owner's or a witness's, moving nothing. */}
        {mayEdit && <NoteTask busy={act.busy} onNote={(n) => void act.run(() => qa.queueNote(task.number, n).then(() => `Noted on task #${task.number}.`), QUEUE)} />}
        {layers
          .flat()
          .filter((a) => a.view === 'active' && a.assignee.startsWith('resident:'))
          .map((a) => (
            <RunNow key={a.act_id} a={a} names={names} />
          ))}
      </details>
      <Resets resets={page.data.resets ?? []} names={names} />
      {mayReset && <ResetTask task={task.number} own={task.template} templates={overview.templates} />}
      {mayArchive && (!scheduled || mayEdit) && (
        <div className={css.row}>
          <Field label={scheduled ? 'Why it is dropped' : mayEdit ? 'Why it is dropped or archived' : 'Why it is archived'} value={note} onChange={(e) => setNote(e.target.value)} />
          {mayEdit && <Confirm label="Drop the task" confirm="Drop it? What waits on it is released." disabled={act.busy || !note.trim()} onConfirm={() => void act.run(() => qa.queueDrop(task.number, note).then(() => (setNote(''), `Task #${task.number} dropped.`)), QUEUE)} />}
          {/* Archive (sunna#120): for a task made by mistake; dropped first if open, then out of every list. */}
          {!scheduled && <Confirm
            label="Archive"
            confirm={task.status === 'open' ? 'Archive it as made by mistake? It is dropped, what waits on it is released, and it leaves every list.' : 'Archive it as made by mistake? It leaves every list.'}
            disabled={act.busy || !note.trim()}
            onConfirm={() => void act.run(() => qa.queueArchive(task.number, note).then(() => (setNote(''), `Task #${task.number} archived.`)), QUEUE)}
          />}
        </div>
      )}
      <Said said={act.said} />
    </>
  );
}

/**
 * The task's three links (client#36), each opening its Work tab filtered
 * to the task: Chat with the viewer's unread in the task's threads,
 * Questions with its open questions, Records plain. Records replaces the
 * Documents card, its moves there (client#35).
 */
export function TaskLinks({ number, counts }: { number: number; counts?: { chat_unread: number; open_questions: number } }) {
  const nav = useWorkNav();
  const links = [
    { label: 'Chat', path: workPath.chat(null, { task: number }), count: counts?.chat_unread ? `${counts.chat_unread} unread` : null },
    { label: 'Questions', path: workPath.questions({ task: number }), count: counts?.open_questions ? `${counts.open_questions} open` : null },
    { label: 'Records', path: workPath.records({ task: number }), count: null },
  ];
  return (
    <nav className={w.chips} aria-label="The task in Work">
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

/** Everyone an activity can be held by (holderChoices): an implement only by an attached coder (sunna#117). The holder it has now stays listed. */
export function HolderOptions({ overview, names, type, current }: { overview: QueueOverview; names: Names; type?: string; current?: string }) {
  const choices = holderChoices(overview.members, type);
  const kept = current && !choices.some((c) => c.value === current) ? [{ value: current, label: nameOf(names, current) }] : [];
  return (
    <>
      {[...kept, ...choices].map((c) => (
        <option key={c.value} value={c.value}>
          {c.label}
        </option>
      ))}
    </>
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
 * One activity (the queue mocks' Activity): where it stands and the
 * moves it allows (a review held by you opens on its document: Review
 * it), then what it is, edited while it is pending and saved through the
 * task's layer edit (sunna#85) with the rest of the task as it stands.
 * Its name is the template's and is not changed here.
 */
export function ActivityPage({ number, actId, names, overview }: { number: number; actId: string; names: Names; overview: QueueOverview }) {
  const nav = useWorkNav();
  const page = useTaskPage(number);
  const { key: QUEUE, api: qa } = useQueueSpace();
  const ask = useAct();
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
  const held = openQuestionsOn(questions, a.act_id);
  const live = a.view === 'ready' || a.view === 'active';
  const mine = a.assignee === overview.me;
  // Still waiting, under her standing waiver on the task (sunna#184): waived when it becomes ready.
  const waivedAhead = a.type === 'review' && a.view === 'waiting' && !a.waived_by && (page.data.waivers ?? []).includes(a.assignee);
  const mayEdit = task.status === 'open' && (task.owner === overview.me || overview.me.startsWith('witness:'));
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
      <section className={css.card} aria-label="Where it stands">
        <p className={css.subheading}>
          {a.view === 'ready' && mine ? 'Ready for you' : `${a.view[0].toUpperCase()}${a.view.slice(1)}`}
          <span className={css.meta}> · {nameOf(names, a.assignee)}{a.ready_at && live ? ` · ready ${since(a.ready_at)} ago` : ''}</span>
        </p>
        {handoffLine(a, names) && <p className={css.note}>{handoffLine(a, names)}</p>}
        {stepWords(a) && <p className={css.note}>{stepWords(a)}</p>}
        {/* Its plugin, and what the plugin suggests as advice (sunna/queue#27, #29). */}
        <PluginFacts a={a} onGates={task.status === 'open' ? () => setGates(true) : undefined} />
        {a.surface_additions?.length ? <p className={css.note}>{activityAdditions(a.surface_additions, a.surface_additions_by)}</p> : null}
        {/* Its binding to her coder's conversation, a limit's block and its delegated runs (sunna#218, #219). */}
        <CoderStep a={a} />
        {/* Its close waits on its own open questions (sunna#197): Finish, Skip, Promote and decisions are held, naming each. */}
        {heldByQuestions(held, names) && <p className={css.refused}>{heldByQuestions(held, names)}</p>}
        {a.type === 'review' && a.artifact && !a.artifact.startsWith('slot:') && (
          <p className={css.note}>
            Approving authorizes {a.artifact}
            {pin(a.approved_pin ?? a.pin)}
            {a.action ? ` for ${a.action}` : ''}
            {a.destination ? ` to ${a.destination}` : ''}. {a.awaiting_merge ? (isPrCitation(a.artifact) ? (a.waived_by ? 'Waived: it is done when the pull request merges.' : 'Approved: it is done when the pull request merges at that revision.') : '') : a.action === 'merge' ? 'Approving waits for the merge on GitHub, and is done when it merges at the revision approved.' : 'If it changes after you approve, this opens again.'}
          </p>
        )}
        {/* A waiver approves nothing (sunna#180): said as a waiver, apart from the merge it may wait on. */}
        {waivedLine(a, names) && !a.awaiting_merge && <p className={css.note}>{waivedLine(a, names)}.</p>}
        {a.awaiting_merge && a.waived_from && <p className={css.note}>{waivedLine(a, names)}.</p>}
        <MergeWaiting task={number} a={a} names={names} />
        {/* Why the platform has not merged its pull request yet (sunna#182). */}
        {mergeGate(a) && <p className={css.note}>{mergeGate(a)}</p>}
        {/* A merge's review that names no pull request is refused an approval (sunna#140): said before anyone tries. */}
        {!a.awaiting_merge && wantsPr(a) && <p className={css.refused}>It names no pull request, so it cannot be approved yet: attach the PR (More moves).</p>}
        {(a.reason || a.note) && <p className={css.meta}>{a.reason ?? a.note}</p>}
        {a.type === 'review' && live && mine && a.artifact && !a.artifact.startsWith('slot:') && (
          <div>
            <button type="button" className={css.primary} onClick={() => nav(workPath.reviewIt(a.artifact as string, a.act_id))}>
              Review it
            </button>
          </div>
        )}
        {/* Her own review, waived from here, ahead too, and taken back (sunna#180, #181, #184); approving stays on its document's screen. */}
        {a.type === 'review' && mine && task.status === 'open' && (a.waived_by || waivedAhead) ? (
          <UnwaiveReview task={number} a={a} ahead={waivedAhead} />
        ) : (
          a.type === 'review' && mine && task.status === 'open' && (live || a.view === 'waiting') && !a.awaiting_merge && !a.approved_pin && <WaiveReview task={number} a={a} ahead={a.view === 'waiting'} held={held.length > 0} />
        )}
        {/* Resolve-conflicts shows the merge pass's latest beside it (sunna#204). */}
        {a.type === 'resolve-conflicts' && merge && <MergeFacts merge={merge} layers={layers} questions={questions} task={number} all={false} />}
        <Moves task={number} a={a} names={names} overview={overview} layers={layers} mayReopen={task.owner === overview.me || overview.me.startsWith('witness:')} taskOpen={task.status === 'open'} held={held.length > 0} act={moving} />
      </section>
      <StepSettings a={a} />
      {gates && <TaskGates number={number} page={page.data} names={names} overview={overview} startOpen />}
      {/* After a return, the as-built and PR reviews judge by the resolution range-diff (sunna#202). */}
      {merge?.range_diff && showsRangeDiff(layers, a) && <RangeDiff diff={merge.range_diff} />}
      {/* Questions beside it, by citation, and asking one (sunna#197). */}
      {(beside.length > 0 || mayAsk(a, task, overview.me)) && (
        <section className={css.card} aria-label="Questions">
          <QuestionsBeside questions={beside} names={names} href={(q) => questionHref(number, q)} />
          {mayAsk(a, task, overview.me) && (
            <AskQuestion
              members={overview.members}
              preferred={preferredAnswerer(a.assignee, task.owner, overview.members)}
              busy={ask.busy}
              onAsk={(asked) => void ask.run(() => qa.askQuestion(number, { asks: a.act_id, ...asked }).then((r) => `Asked as ${r.citation}, beside ${a.act_id}.`), QUEUE)}
            />
          )}
          <Said said={ask.said} />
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
 * only Withdraw and Supersede, for its asker, the task's owner or a
 * witness: no Finish, Skip, Reopen or Own layer, since a question is no
 * activity and nothing reopens it.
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
  const mine = q.answerer === overview.me;
  const mayClose = open && mayCloseQuestion(q, task.owner, overview.me);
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
        {open && (
          <AnswerQuestion
            answerer={nameOf(names, q.answerer)}
            mine={mine}
            busy={act.busy}
            answer={answer}
            onAnswerChange={setAnswer}
            onAnswer={(text) => void act.run(() => qa.answerQuestion(number, q.citation, text).then(() => (setAnswer(''), `${q.citation} is answered; ${q.asks} may close on it.`)), QUEUE)}
            // A resident answerer passes it to a witness (sunna#178); he sees her note.
            witnesses={q.answerer.startsWith('resident:') ? overview.members.filter((m) => m.kind === 'witness') : []}
            onPass={(witness, note) => void act.run(() => qa.routeQuestion(number, q.citation, witness, note).then(() => `${q.citation} is with ${nameOf(names, witness)} now.`), QUEUE)}
            routed={q.routed ? { by: nameOf(names, q.routed.from), note: q.routed.note } : null}
          />
        )}
        {mayClose && (
          <div className={css.row}>
            <button type="button" className={css.secondary} aria-expanded={more} onClick={() => setMore(!more)}>
              {more ? 'Fewer moves' : 'More moves'}
            </button>
          </div>
        )}
        {mayClose && more && (
          <div className={css.column} aria-label="More moves">
            <WithdrawQuestion busy={act.busy} onWithdraw={(note) => void act.run(() => qa.withdrawQuestion(number, q.citation, note).then(() => `${q.citation} is withdrawn.`), QUEUE)} />
            {superseding ? (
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
            )}
          </div>
        )}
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
 * The moves an activity allows (sunna#80): take, finish, failed, block,
 * reopen, skip, assign, and for the owner and a witness a move to its own
 * layer (sunna#131); a review's decision is on its document's screen.
 */
/** Whether the viewer may take a ready step (sunna#80): its holder, anyone for an unknown one, her own coder's, or the owner or a witness. */
function mayTake(a: QueueActivity, me: string, ownerOrWitness: boolean): boolean {
  return ownerOrWitness || a.assignee === me || a.assignee === 'unknown' || (me.startsWith('resident:') && a.assignee === `coder:${me.slice('resident:'.length)}`);
}

/**
 * What the task waits on (sunna#144), each with its reason, and for its
 * owner or a witness the wait set or removed: while it waits, its steps
 * not yet started are offered to no line; anyone may still move them.
 */
function TaskWaits({ task, waitsOn, overview, mayWait }: { task: number; waitsOn: QueueTaskWait[]; overview: QueueOverview; mayWait: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [on, setOn] = useDraft(draftKey('work', 'task', task, 'waits-on'));
  const [reason, setReason] = useDraft(draftKey('work', 'task', task, 'wait-reason'));
  if (waitsOn.length === 0 && !mayWait) return null;
  const choices = overview.tasks.filter((t) => t.number !== task && t.status === 'open' && !waitsOn.some((w) => w.number === t.number));
  return (
    <section className={css.card} aria-label="Waits on">
      <h2 className={css.heading}>Waits on</h2>
      {waitsOn.length === 0 && <p className={css.note}>No other task: its steps are offered as the backlog orders them.</p>}
      {waitsOn.map((t) => (
        <div key={t.number} className={css.row}>
          <span className={css.text}>
            Waits on task #{t.number} {t.title}
            {t.reason ? `: ${t.reason}` : ''}
          </span>
          {mayWait && (
            <button type="button" className={css.secondary} disabled={act.busy || !reason.trim()} onClick={() => void act.run(() => qa.queueTaskUnwait(task, t.number, reason).then(() => (setReason(''), `Task #${task} no longer waits on task #${t.number}.`)), QUEUE)}>
              Stop waiting
            </button>
          )}
        </div>
      ))}
      {mayWait && (
        <div className={css.column}>
          <Select label="Wait on task" value={on} onChange={setOn}>
            <option value="">Choose a task</option>
            {choices.map((t) => (
              <option key={t.number} value={String(t.number)}>
                #{t.number} {t.title}
              </option>
            ))}
          </Select>
          <TextArea cite label="Why it waits, or why it no longer does" value={reason} onChange={(e) => setReason(e.target.value)} />
          <div className={css.row}>
            <button type="button" className={css.secondary} disabled={act.busy || !on || !reason.trim()} onClick={() => void act.run(() => qa.queueTaskWait(task, Number(on), reason).then(() => (setOn(''), setReason(''), `Task #${task} waits on task #${on}.`)), QUEUE)}>
              Wait on it
            </button>
          </div>
        </div>
      )}
      <Said said={act.said} />
    </section>
  );
}

/** Where a coder's step stands between its resident and it (sunna#117), or null. */
function handoffLine(a: QueueActivity, names: Names): string | null {
  if (!a.assignee.startsWith('coder:') || a.view !== 'ready') return null;
  const hers = nameOf(names, `resident:${a.assignee.slice('coder:'.length)}`);
  // Past its class's cap it waits for a slot: no handoff until one frees (sunna#215).
  if (a.slot_wait) {
    const holders = a.slot_wait.holders ?? [];
    const occupied = holders.length ? ` Steps holding slots in this queue: ${holders.join(', ')}.` : '';
    return `${a.slot_wait.words[0].toUpperCase()}${a.slot_wait.words.slice(1)}. ${hers}'s line hands it over once a ${a.slot_wait.class} slot frees.${occupied}`;
  }
  if (a.scheduling_hold) return a.scheduling_hold;
  return a.handed_off ? `${hers} has handed it over; it waits on her coder to take it.` : `Waiting on ${hers} to hand it to her coder, in a run of her work line.`;
}

function Moves({ task, a, names, overview, layers, mayReopen, taskOpen, held = false, act }: { task: number; a: QueueActivity; names: Names; overview: QueueOverview; layers: QueueActivity[][]; mayReopen: boolean; taskOpen: boolean; held?: boolean; act: ReturnType<typeof useAct> }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  // A move's note is a draft by its step (client#31); its form opens on one.
  const [note, setNote] = useDraft(draftKey('work', 'move', task, a.act_id));
  const [open, setOpen] = useState(note !== '');
  const [assignee, setAssignee] = useState(a.assignee);
  // An implement's finish carries its PR to the merge reviews after it that name none (sunna#141); a draft like the note (client#31).
  const [result, setResult] = useDraft(draftKey('work', 'move', task, a.act_id, 'result'));
  const carriesTo = a.type === 'implement' ? prReviewsAfter(layers, a.act_id) : [];
  // A move that went through clears its note (client#31).
  const move = (m: QueueMove, fields: Record<string, unknown> = {}, said = `${actName(a)}: ${m}.`) =>
    void act.run(
      () =>
        qa.queueMove(task, a.act_id, m, fields).then(() => {
          setNote('');
          setResult('');
          return said;
        }),
      QUEUE,
    );
  const live = a.view === 'ready' || a.view === 'active';
  const stuck = a.view === 'blocked' || a.view === 'failed';
  const assign = () => move('assign', { assignee, note: note || undefined }, `${actName(a)} is ${nameOf(names, assignee)}'s.`);
  // Her coder's step waits on her handoff (sunna#117); a witness may
  // hand it over for her.
  const awaitsHandoff = a.assignee.startsWith('coder:') && a.view === 'ready' && !a.handed_off;
  // A check-in's steps take the ordinary moves (sunna/checkins#9): no buttons of their own.
  const ownLayer = mayReopen && <OwnLayerMove layers={layers} actId={a.act_id} taskOpen={taskOpen} note={note} busy={act.busy} onMove={() => move('own_layer', { note }, `${actName(a)} is in a layer of its own.`)} />;
  if (a.view === 'done' || a.view === 'skipped') {
    // A finished step reopens while nothing after it has finished or been
    // decided (sunna#116, #132); a skipped one may also move to a layer of
    // its own (sunna#131, task #22).
    if (!mayReopen) return null;
    return (
      <>
        <div className={css.row}>
          <button type="button" className={css.secondary} aria-expanded={open} onClick={() => setOpen(!open)}>
            {open ? 'Fewer moves' : 'Reopen…'}
          </button>
        </div>
        {open && (
          <div className={css.column}>
            <TextArea cite label="Why" value={note} onChange={(e) => setNote(e.target.value)} />
            <ReopenFinished layers={layers} actId={a.act_id} note={note} busy={act.busy} onReopen={() => move('reopen', { note }, `${actName(a)} is open again.`)} />
            {ownLayer}
          </div>
        )}
        <Said said={act.said} />
      </>
    );
  }
  return (
    <>
      <div className={css.row}>
        {/* Another's step offers no take (sunna#148); the server's refusal stays the floor. */}
        {a.view === 'ready' && a.type !== 'review' && mayTake(a, overview.me, mayReopen) && (
          <button type="button" className={css.primary} disabled={act.busy} onClick={() => move('take', {}, `${actName(a)} is yours, active.`)}>
            Take
          </button>
        )}
        <button type="button" className={css.secondary} aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? 'Fewer moves' : 'More moves'}
        </button>
      </div>
      {open && (
        <div className={css.column}>
          <TextArea cite label="Note, or the reason" value={note} onChange={(e) => setNote(e.target.value)} />
          {live && a.type !== 'review' && carriesTo.length > 0 && (
            <div className={css.column}>
              <Field label={`Its pull request, for ${carriesTo.join(', ')} (${PR_SPELLINGS})`} value={result} onChange={(e) => setResult(e.target.value)} placeholder="github/owner/repo:pr/179" />
              <span className={css.meta}>
                {result.trim() === ''
                  ? `${carriesTo.join(', ')} reviews the merge and names no pull request yet: give it here, or attach it there later.`
                  : isPrCitation(result.trim())
                    ? `Finishing attaches ${result.trim()} to ${carriesTo.join(', ')}${prStored(result) && prStored(result) !== result.trim() ? `, stored as ${prStored(result)}` : ''}.`
                    : `That is not a pull request: it finishes all the same, and ${carriesTo.join(', ')} will ask for the PR.`}
              </span>
            </div>
          )}
          {live && a.type !== 'review' && (
            <div className={css.row}>
              {a.type === 'promote-to-house' ? (
                <span className={css.note}>A promotion finishes when it is promoted.</span>
              ) : (
                // Held while a question of its own is open (sunna#197), named above.
                <button type="button" className={css.primary} disabled={act.busy || held} onClick={() => move('finish', { note: note || undefined, result: result.trim() || undefined }, `${actName(a)} is done.`)}>
                  Finish
                </button>
              )}
              <button type="button" className={css.secondary} disabled={act.busy || !note.trim()} onClick={() => move('fail', { reason: note }, `${actName(a)} failed; it keeps its place.`)}>
                Failed
              </button>
            </div>
          )}
          {/* A block is a stuck step with its reason; a task waiting on a task is the task's own wait (sunna#144, #145). */}
          {!stuck && (
            <div className={css.row}>
              <button type="button" className={css.secondary} disabled={act.busy || !note.trim()} onClick={() => move('block', { reason: note }, `${actName(a)} is blocked.`)}>
                Block
              </button>
            </div>
          )}
          {stuck && !outOfRuns(a) && (
            <button type="button" className={css.secondary} disabled={act.busy || !note.trim()} onClick={() => move('reopen', { note }, `${actName(a)} is open again.`)}>
              Reopen
            </button>
          )}
          {overview.me.startsWith('witness:') && a.assignee.startsWith('resident:') && (
            <RunsBack residentId={a.assignee.slice('resident:'.length)} a={a} busy={act.busy} onGive={() => move('runs_back', { note: note || undefined }, `${actName(a)} has its runs back${outOfRuns(a) ? ' and is open again' : ''}.`)} />
          )}
          {/* The PR attached to a merge's review, or replaced (sunna#139): where a slot used to be filled. */}
          {takesPr(a) && <AttachPr task={task} a={a} />}
          {ownLayer}
          <div className={css.row}>
            <Confirm label="Skip" confirm="Skip it, with the note?" disabled={act.busy || held || !note.trim()} onConfirm={() => move('skip', { note }, `${actName(a)} skipped.`)} />
            <Select label="Assign to" value={assignee} onChange={setAssignee}>
              <HolderOptions overview={overview} names={names} type={a.type} current={a.assignee} />
            </Select>
            <button type="button" className={css.quiet} disabled={act.busy || assignee === a.assignee} onClick={assign}>
              Assign
            </button>
          </div>
          {awaitsHandoff && overview.me.startsWith('witness:') && (
            <button type="button" className={css.secondary} disabled={act.busy} onClick={() => move('hand_off', { note: note || 'handed off by the witness' }, `${actName(a)} is with ${nameOf(names, a.assignee)} now.`)}>
              Hand it over for her
            </button>
          )}
        </div>
      )}
      <Said said={act.said} />
    </>
  );
}

/**
 * A resident's activity's runs (sunna#101, #106): how many it has had since
 * it last moved, and the witness's give-back, here on its task. One out of
 * runs is blocked, and giving them back opens it again.
 */
function RunsBack({ residentId, a, busy, onGive }: { residentId: string; a: QueueActivity; busy: boolean; onGive: () => void }) {
  const line = useQuery({ queryKey: settingsKey(residentId, 'work'), queryFn: () => api.work(residentId) });
  const runs = line.data?.activity_runs?.find((r) => r.act === a.act_id)?.runs ?? 0;
  const bound = line.data?.runs_an_activity ?? 20;
  if (runs === 0 && !outOfRuns(a)) return null;
  return (
    <div className={css.row}>
      <span className={css.note}>
        {runs} of {bound} runs since it last moved{outOfRuns(a) ? '; out of runs, so blocked' : ''}.
      </span>
      <button type="button" className={css.secondary} disabled={busy} onClick={onGive}>
        Give the runs back
      </button>
    </div>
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
 * Waive (sunna#180, #184): the review's holder lets it go without
 * approving anything, with a note if she has one, and her later reviews
 * on this task with it (sunna#181), always: there is no checkbox. A
 * review still waiting is waived ahead, when it becomes ready. Unwaive
 * takes it back. The approval, which names the revision it approves, is
 * on the document's screen.
 */
function WaiveReview({ task, a, ahead, held = false }: { task: number; a: QueueActivity; ahead: boolean; held?: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [note, setNote] = useDraft(draftKey('work', 'waive', task, a.act_id));
  const waive = () =>
    void act.run(
      () =>
        qa.queueMove(task, a.act_id, 'decide', { outcome: 'waived', note, waive_rest: true }).then(() => {
          setNote('');
          return ahead ? `${actName(a)} is waived ahead: it goes when it becomes ready, and your later reviews on this task with it.` : `${actName(a)} is waived, and your later reviews on this task with it.`;
        }),
      QUEUE,
    );
  return (
    <div className={css.column}>
      <TextArea cite label="A note for the waiver (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button type="button" className={css.secondary} disabled={act.busy || held} onClick={waive}>
          Waive
        </button>
        <span className={css.meta}>{ahead ? 'Waived when it becomes ready, with your later reviews on this task.' : 'Waives this and your later reviews on this task.'} A waiver approves nothing; you can unwaive it.</span>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/**
 * Unwaive (sunna#184): her waiver taken back. A waived review opens
 * again for her to decide (refused, naming what, when later work has
 * finished on it); one waived ahead just waits with no waiver; either
 * way her later reviews on the task are no longer waived.
 */
function UnwaiveReview({ task, a, ahead }: { task: number; a: QueueActivity; ahead: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const unwaive = () =>
    void act.run(() => qa.queueMove(task, a.act_id, 'unwaive', {}).then(() => (ahead ? `${actName(a)} is no longer waived ahead.` : `${actName(a)} is unwaived: it is yours to decide again.`)), QUEUE);
  return (
    <div className={css.column}>
      <div className={css.row}>
        <button type="button" className={css.secondary} disabled={act.busy} onClick={unwaive}>
          Unwaive
        </button>
        <span className={css.meta}>{ahead ? 'Waived ahead: it is waived when it becomes ready.' : 'Waived.'} Unwaive takes it back, and stops waiving your later reviews on this task.</span>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/**
 * Waive all my reviews (sunna#184): the viewer's standing waiver set from
 * the task, every review of theirs on it waived now or as it becomes
 * ready; held, Unwaive all withdraws it, leaving those already waived.
 */
function WaiveMine({ task, standing }: { task: number; standing: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const toggle = () =>
    void act.run(
      () =>
        standing
          ? qa.queueWithdrawWaiver(task).then(() => 'Your later reviews on this task are no longer waived; those already waived stay waived, each unwaived on its own page.')
          : qa.queueStandWaiver(task).then(() => 'Your reviews on this task are waived, now and as each becomes ready.'),
      QUEUE,
    );
  return (
    <section className={css.card} aria-label="Your reviews">
      <div className={css.row}>
        <button type="button" className={css.secondary} disabled={act.busy} onClick={toggle}>
          {standing ? 'Unwaive all my reviews' : 'Waive all my reviews'}
        </button>
        <span className={css.meta}>{standing ? 'Your reviews on this task are waived as each becomes ready.' : 'Waives every review of yours on this task, now and as each becomes ready.'}</span>
      </div>
      <Said said={act.said} />
    </section>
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
