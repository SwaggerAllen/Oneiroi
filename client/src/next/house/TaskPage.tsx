import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { QueueActivity, QueueEditEntry, QueueMove, QueueOverview, QueueTaskPage, QueueTaskWait } from '../../api/types';
import { Confirm, Field, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { actName, historyLine, mergeGate, waivedLine, documentRows, outOfRuns, runNowLine, runsHolding, drawLayers, forkNote, fromLine, GATED, glyph, isPrCitation, LETS, holderChoices, mayAsk, nameOf, pin, preferredAnswerer, prReviewsAfter, questionsFor, stepWords, rearranged, replacedDocument, roleChoices, since, takesPr, TYPES, wantsPr, type DrawnLayer, type Names } from './queueText';
import { OwnLayerMove, ReopenFinished } from './OwnLayer';
import { AttachPr, MergeWaiting } from './AttachPr';
import { AnswerQuestion, AskQuestion, Lineage, NoteTask, QuestionsBeside } from './Questions';
import * as w from './work.css';
import { useQueueSpace } from './queueSpace';
import { useWorkNav, workPath } from './workRoutes';
import { WorkBack } from './WorkBack';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { settingsKey } from '../settings/keys';


const useTaskPage = (number: number) => {
  const { key: QUEUE, api: qa } = useQueueSpace();
  return useQuery({ queryKey: [...QUEUE, 'task', number], queryFn: () => qa.queueTask(number) });
};

/** A holder's chip: "you" in your colour, anyone else in theirs. */
export function Who({ assignee, names, me }: { assignee: string; names: Names; me: string }) {
  return <span className={assignee === me ? w.whoMe : w.who}>{nameOf(names, assignee)}</span>;
}

// A waived review is done, never approved (sunna#180): its box says waived.
const stateWord = (view: string, waived?: boolean) => (view === 'done' ? (waived ? 'waived' : 'done ✓') : view);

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
 * A task's page (the queue mocks' Task): its documents first (each with
 * its role, an empty slot "not yet", and Add a document), then its
 * layers drawn, where it came from, and New activity; what waits on it,
 * its history, and Drop.
 */
export function TaskPage({ number, names, overview }: { number: number; names: Names; overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const nav = useWorkNav();
  const page = useTaskPage(number);
  const act = useAct();
  const [note, setNote] = useDraft(draftKey('work', 'task', number, 'note'));
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const { task, layers, waits_on: waitsOn, waiting_tasks: waitingTasks, history }: QueueTaskPage = page.data;
  const mine = task.owner === overview.me || overview.me.startsWith('witness:');
  const mayEdit = task.status === 'open' && mine;
  const mayArchive = mine && !task.archived_at;
  return (
    <>
      <WorkBack parent="" />
      <span className={w.meta}>
        #{task.number} · {task.project}
        {task.status !== 'open' && !task.closed ? ` · ${task.status}` : ''}
      </span>
      <h1 className={w.pageTitle}>{task.title}</h1>
      {/* What happened to it, each note from its own event (sunna#147). */}
      {task.closed && <p className={css.text}>{task.closed}</p>}
      <p className={css.text}>{task.outcome}</p>
      <p className={css.meta}>
        Owner {nameOf(names, task.owner)} · {fromLine(task)}
      </p>
      <Lineage page={page.data} />
      <TaskWaits task={task.number} waitsOn={waitsOn} overview={overview} mayWait={mayEdit} />
      <TaskDocuments number={task.number} documents={task.documents ?? []} layers={layers} mayEdit={task.status === 'open'} />
      {/* Waive all my reviews (sunna#184): shown to a holder of a review on the task while it is open. */}
      {task.status === 'open' && layers.flat().some((a) => a.type === 'review' && a.assignee === overview.me) && (
        <WaiveMine task={task.number} standing={(page.data.waivers ?? []).includes(overview.me)} />
      )}
      <section className={css.card} aria-label="Layers">
        <div className={w.top}>
          <h2 className={css.heading}>Layers</h2>
          {mayEdit && (
            <button type="button" className={css.secondary} onClick={() => nav(workPath.newActivity(task.number))}>
              New activity
            </button>
          )}
        </div>
        <LayersDrawn layers={drawLayers(layers, task.open_layer)} names={names} me={overview.me} onOpen={(id) => nav(workPath.activity(task.number, id))} />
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
      {mayArchive && (
        <div className={css.row}>
          <Field label={mayEdit ? 'Why it is dropped or archived' : 'Why it is archived'} value={note} onChange={(e) => setNote(e.target.value)} />
          {mayEdit && <Confirm label="Drop the task" confirm="Drop it? What waits on it is released." disabled={act.busy || !note.trim()} onConfirm={() => void act.run(() => qa.queueDrop(task.number, note).then(() => (setNote(''), `Task #${task.number} dropped.`)), QUEUE)} />}
          {/* Archive (sunna#120): for a task made by mistake; dropped first if open, then out of every list. */}
          <Confirm
            label="Archive"
            confirm={task.status === 'open' ? 'Archive it as made by mistake? It is dropped, what waits on it is released, and it leaves every list.' : 'Archive it as made by mistake? It leaves every list.'}
            disabled={act.busy || !note.trim()}
            onConfirm={() => void act.run(() => qa.queueArchive(task.number, note).then(() => (setNote(''), `Task #${task.number} archived.`)), QUEUE)}
          />
        </div>
      )}
      <Said said={act.said} />
    </>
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

/** A task's documents (sunna#91): each opens the document screen; an attached one can go; a new one is added by citation with its role. */
function TaskDocuments({ number, documents, layers, mayEdit }: { number: number; documents: NonNullable<QueueTaskPage['task']['documents']>; layers: QueueActivity[][]; mayEdit: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const nav = useWorkNav();
  const act = useAct();
  const [adding, setAdding] = useState(false);
  // A document changed for another (2026-11-23): its row's key, and the new citation.
  const [changing, setChanging] = useState<string | null>(null);
  const [replacement, setReplacement] = useState('');
  const change = (d: { key: string; role: string; citation: string | null; attached: boolean }) => {
    const next = replacement.trim();
    void act.run(async () => {
      if (d.attached && d.citation) {
        await qa.queueAttachDocument(number, next, d.role);
        await qa.queueDetachDocument(number, d.citation);
      } else {
        const { arrangement, changed } = replacedDocument(layers, d.key, next);
        if (changed === 0) return 'Nothing pending works on it; started work keeps what it worked on.';
        await qa.queueEditLayers(number, arrangement, `the ${d.role} is ${next}, not ${d.citation}`);
      }
      setChanging(null);
      setReplacement('');
      return `The ${d.role} is ${next} now.`;
    }, QUEUE);
  };
  const [citation, setCitation] = useState('');
  const choices = roleChoices(documents);
  const [role, setRole] = useState('');
  const picked = choices.find((c) => c.role === role) ?? choices[0];
  const add = () =>
    void act.run(
      () =>
        (picked.fills ? qa.queueFillSlot(number, picked.role, citation.trim()) : qa.queueAttachDocument(number, citation.trim(), picked.role)).then(() => {
          setCitation('');
          setAdding(false);
          return `${citation.trim()} is on task #${number} as ${picked.fills ? `its ${picked.role}` : 'a source'}.`;
        }),
      QUEUE,
    );
  return (
    <section className={css.card} aria-label="Documents">
      <h2 className={css.heading}>Documents</h2>
      {documents.length === 0 && <p className={css.note}>No documents yet.</p>}
      <ul className={w.docs}>
        {documentRows(documents).map((d) => (
          <li key={d.key} className={w.docRow}>
            <div className={w.docMain}>
              {d.citation ? (
                <button type="button" className={css.linkButton} onClick={() => nav(workPath.doc(d.citation as string))}>
                  {d.citation}
                </button>
              ) : (
                <span className={w.docPath}>not yet: its activities fill it</span>
              )}
            </div>
            <span className={w.role}>{d.role}</span>
            {mayEdit && d.citation && changing !== d.key && (
              <button type="button" className={css.quiet} disabled={act.busy} onClick={() => {
                  setChanging(d.key);
                  setReplacement(d.citation ?? '');
                }}>
                Change
              </button>
            )}
            {mayEdit && d.attached && d.citation && (
              <button type="button" className={css.quiet} aria-label={`Detach ${d.citation}`} disabled={act.busy} onClick={() => void act.run(() => qa.queueDetachDocument(number, d.citation as string).then(() => `${d.citation} is off the task.`), QUEUE)}>
                ×
              </button>
            )}
            {changing === d.key && (
              <div className={css.column}>
                <Field label="The document it should be (house/<house>:doc/<path> for the house's)" value={replacement} onChange={(e) => setReplacement(e.target.value)} />
                <div className={css.row}>
                  <button type="button" className={css.primary} disabled={act.busy || !replacement.trim() || replacement.trim() === d.citation} onClick={() => change(d)}>
                    Change it
                  </button>
                  <button type="button" className={css.quiet} onClick={() => setChanging(null)}>
                    Cancel
                  </button>
                </div>
                {/* Said where it was asked (the witness, 2026-11-25: a refusal at the section's foot read as nothing happening). */}
                <Said said={act.said} />
              </div>
            )}
          </li>
        ))}
      </ul>
      {mayEdit &&
        (adding ? (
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
          </div>
        ))}
      {changing === null && !adding && <Said said={act.said} />}
    </section>
  );
}

/** Everyone an activity can be held by (holderChoices): an implement only by an attached Claude Code (sunna#117). The holder it has now stays listed. */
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

type Fields = { type: string; assignee: string; artifact: string; destination: string; action: string; optional: boolean; throwback: string; layer: number };

const fieldsOf = (a: QueueActivity, layer: number): Fields => ({
  type: a.type,
  assignee: a.assignee,
  artifact: a.artifact ?? '',
  destination: a.destination ?? '',
  action: a.action ?? '',
  optional: a.optional,
  throwback: a.throwback ?? '',
  layer,
});

const blank = (open: number): Fields => ({ type: '', assignee: '', artifact: '', destination: '', action: '', optional: false, throwback: '', layer: open });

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
  const answering = useAct();
  const [answer, setAnswer] = useDraft(draftKey('work', 'answer', number, actId));
  if (!page.data) return page.isError ? <p className={css.refused}>Task #{number} was not found.</p> : <p className={css.note}>Reading…</p>;
  const { task, layers, history } = page.data;
  const layer = layers.findIndex((l) => l.some((a) => a.act_id === actId));
  const a = layer >= 0 ? layers[layer].find((x) => x.act_id === actId) : undefined;
  if (!a) return <p className={css.refused}>Task #{number} has no activity {actId}.</p>;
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
        {stepWords(a, names) && <p className={css.note}>{stepWords(a, names)}</p>}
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
            <button type="button" className={css.primary} onClick={() => nav(workPath.doc(a.artifact as string))}>
              Review it
            </button>
          </div>
        )}
        {/* Her own review, waived from here, ahead too, and taken back (sunna#180, #181, #184); approving stays on its document's screen. */}
        {a.type === 'review' && mine && task.status === 'open' && (a.waived_by || waivedAhead) ? (
          <UnwaiveReview task={number} a={a} ahead={waivedAhead} />
        ) : (
          a.type === 'review' && mine && task.status === 'open' && (live || a.view === 'waiting') && !a.awaiting_merge && !a.approved_pin && <WaiveReview task={number} a={a} ahead={a.view === 'waiting'} />
        )}
        {/* A question is answered here (sunna#157): its finish, the answer its note. */}
        {a.type === 'question' && live && (
          <>
            <AnswerQuestion
              answerer={nameOf(names, a.assignee)}
              mine={mine}
              mayTakeOver={task.owner === overview.me || overview.me.startsWith('witness:')}
              busy={answering.busy}
              answer={answer}
              onAnswerChange={setAnswer}
              onAnswer={(text) => void answering.run(() => qa.queueMove(number, a.act_id, 'finish', { note: text }).then(() => (setAnswer(''), `${a.act_id} is answered; the answer goes back to ${a.asks ?? 'the step that asked'}.`)), QUEUE)}
              onTakeOver={() => void answering.run(() => qa.queueMove(number, a.act_id, 'assign', { assignee: overview.me, note: 'to answer it myself' }).then(() => `${a.act_id} is yours to answer.`), QUEUE)}
              // A resident answerer passes it to a witness (sunna#178); he sees her note.
              witnesses={a.assignee.startsWith('resident:') ? overview.members.filter((m) => m.kind === 'witness') : []}
              onPass={(witness, note) => void answering.run(() => qa.queueMove(number, a.act_id, 'route', { assignee: witness, note }).then(() => `${a.act_id} is with ${nameOf(names, witness)} now.`), QUEUE)}
              routed={a.routed ? { by: nameOf(names, a.routed.from), note: a.routed.note } : null}
            />
            <Said said={answering.said} />
          </>
        )}
        <Moves task={number} a={a} names={names} overview={overview} layers={layers} mayReopen={task.owner === overview.me || overview.me.startsWith('witness:')} taskOpen={task.status === 'open'} />
      </section>
      {/* Questions beside it, and asking one (sunna#157). */}
      {(questionsFor(layers, a.act_id).length > 0 || mayAsk(a, task, overview.me)) && (
        <section className={css.card} aria-label="Questions">
          <QuestionsBeside questions={questionsFor(layers, a.act_id)} names={names} />
          {mayAsk(a, task, overview.me) && (
            <AskQuestion
              members={overview.members}
              preferred={preferredAnswerer(a.assignee, task.owner, overview.members)}
              busy={ask.busy}
              onAsk={(answerer, decision) => void ask.run(() => qa.queueQuestion(number, a.act_id, answerer, decision).then((r) => `Asked as ${r.act}, beside ${a.act_id}.`), QUEUE)}
            />
          )}
          <Said said={ask.said} />
        </section>
      )}
      {mayEdit && <ActivityForm key={a.act_id} task={task} layers={layers} a={a} layer={layer} names={names} overview={overview} />}
      <section className={css.card} aria-label="History">
        <h2 className={css.heading}>History</h2>
        <History rows={history.filter((h) => h.act_id === a.act_id)} names={names} />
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
    const fields = {
      type: f.type,
      assignee: f.assignee,
      artifact: f.artifact.trim() || null,
      destination: review || gatedType ? f.destination.trim() || null : null,
      action: review ? f.action || null : null,
      optional: f.optional,
      throwback: review ? f.throwback || null : null,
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
                <button type="button" className={css.linkButton} style={{ fontSize: 13 }} onClick={() => nav(`template/${task.template}`)}>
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
/** Whether the viewer may take a ready step (sunna#80): its holder, anyone for an unknown one, her own Claude Code's, or the owner or a witness. */
function mayTake(a: QueueActivity, me: string, ownerOrWitness: boolean): boolean {
  return ownerOrWitness || a.assignee === me || a.assignee === 'unknown' || (me.startsWith('resident:') && a.assignee === `claude-code:${me.slice('resident:'.length)}`);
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
          <TextArea label="Why it waits, or why it no longer does" value={reason} onChange={(e) => setReason(e.target.value)} />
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

/** Where a Claude Code's step stands between its resident and it (sunna#117), or null. */
function handoffLine(a: QueueActivity, names: Names): string | null {
  if (!a.assignee.startsWith('claude-code:') || a.view !== 'ready') return null;
  const hers = nameOf(names, `resident:${a.assignee.slice('claude-code:'.length)}`);
  return a.handed_off ? `${hers} has handed it over; it waits on her Claude Code to take it.` : `Waiting on ${hers} to hand it to her Claude Code, in a run of her work line.`;
}

function Moves({ task, a, names, overview, layers, mayReopen, taskOpen }: { task: number; a: QueueActivity; names: Names; overview: QueueOverview; layers: QueueActivity[][]; mayReopen: boolean; taskOpen: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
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
  // Her Claude Code's step waits on her handoff (sunna#117); a witness may
  // hand it over for her.
  const awaitsHandoff = a.assignee.startsWith('claude-code:') && a.view === 'ready' && !a.handed_off;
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
            <TextArea label="Why" value={note} onChange={(e) => setNote(e.target.value)} />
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
          <TextArea label="Note, or the reason" value={note} onChange={(e) => setNote(e.target.value)} />
          {live && a.type !== 'review' && carriesTo.length > 0 && (
            <div className={css.column}>
              <Field label={`Its pull request, for ${carriesTo.join(', ')} (github:pr/<n> or its address)`} value={result} onChange={(e) => setResult(e.target.value)} placeholder="github:pr/179" />
              <span className={css.meta}>
                {result.trim() === ''
                  ? `${carriesTo.join(', ')} reviews the merge and names no pull request yet: give it here, or attach it there later.`
                  : isPrCitation(result.trim())
                    ? `Finishing attaches ${result.trim()} to ${carriesTo.join(', ')}.`
                    : `That is not a pull request: it finishes all the same, and ${carriesTo.join(', ')} will ask for the PR.`}
              </span>
            </div>
          )}
          {live && a.type !== 'review' && (
            <div className={css.row}>
              {a.type === 'promote-to-house' ? (
                <span className={css.note}>A promotion finishes when it is promoted.</span>
              ) : a.type === 'question' ? (
                <span className={css.note}>A question finishes by its answer, above.</span>
              ) : (
                <button type="button" className={css.primary} disabled={act.busy} onClick={() => move('finish', { note: note || undefined, result: result.trim() || undefined }, `${actName(a)} is done.`)}>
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
            <Confirm label="Skip" confirm="Skip it, with the note?" disabled={act.busy || !note.trim()} onConfirm={() => move('skip', { note }, `${actName(a)} skipped.`)} />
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
function WaiveReview({ task, a, ahead }: { task: number; a: QueueActivity; ahead: boolean }) {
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
      <TextArea label="A note for the waiver (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button type="button" className={css.secondary} disabled={act.busy} onClick={waive}>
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
