import { useState, type ReactNode } from 'react';
import type { QueueOverview, QueueTask, QueueTaskPage } from '../../api/types';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAction } from '../state/useAction';
import { holdersOf, inputWords, nameOf, priorityWords, REORDER_REASON, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import { workHref, workPath } from './workRoutes';


/** The levels as a priority control's options, after its first, No priority. */
export function PriorityOptions() {
  return <>
    <option value="none">No priority</option>
    {[1,2,3,4,5].map(p => <option key={p} value={p}>{priorityWords(p)}</option>)}
  </>;
}

export function Classification({ task, labels, names, page = false }: { task: QueueTask; labels: QueueOverview['labels']; names: Names; page?: boolean }) {
  const m = task.mark;
  const { space } = useQueueSpace();
  const priority = priorityWords(task.priority);
  return <>
    {space.kind === 'house' && page && <span className={css.meta}>{priority ? 'Priority ' + priority : 'no priority'}</span>}
    {!!task.labels?.length && <span className={css.meta}>{task.labels.map(l => labels?.[l]?.retired ? l + ' (retired)' : l).join(' · ')}</span>}
    {space.kind === 'house' && !page && priority && <span className={css.meta}>{priority}</span>}
    {task.batch_rule && <span className={css.note}>Matches {task.batch_rule}</span>}
    <WaitingOnInput task={task} names={names}/>
    {m && <aside style={{ borderInlineStart: '4px solid #d79a23', padding: '8px 12px', background: '#d79a231c' }}>
      <strong>Questionable · {nameOf(names,m.marker)} asks {nameOf(names,m.answerer)}</strong>
      <p>{m.question}</p>
      {m.concerns.map(c => <p key={c.at}>{nameOf(names,c.by)} · {c.concern}</p>)}
      {m.referral && <p>{m.referral.by && nameOf(names,m.referral.by)} recommends {m.referral.recommendation} · {m.referral.outcome} {m.referral.note}</p>}
      {m.merges.map(f => <p key={f.pr}>{f.pr} merged at {f.sha} into {f.base ?? 'main'} while questionable</p>)}
    </aside>}
  </>;
}

/**
 * Waiting on input (client#61): the server's entries for the task
 * (sunna/queue#48), each naming who it waits on and linking where it is
 * answered: a question to its page, triage to Triage, a mark to the task.
 * Nothing when it waits on no one.
 */
export function WaitingOnInput({ task, names }: { task: QueueTask; names: Names }) {
  const entries = task.input ?? [];
  if (entries.length === 0) return null;
  const href = (e: (typeof entries)[number]) =>
    e.kind === 'question' && e.question ? workHref(workPath.questions({ task: task.number, state: 'open' }))
      : e.kind === 'triage' || e.kind === 'spin_off' ? workHref(workPath.triage())
      : workHref(workPath.task(task.number));
  return <span className={css.meta} role="status" aria-label={`Task #${task.number} is waiting on input`}>
    <strong>Waiting on input</strong>
    {entries.map((e, i) => <span key={i}> · <a href={href(e)}>{inputWords(e, names)}</a></span>)}
  </span>;
}

export function TaskClassification({ page, overview: q, names }: { page: QueueTaskPage; overview: QueueOverview; names: Names }) {
  const {api,key,space} = useQueueSpace();
  const act = useAction(key);
  const [restored,setRestored] = useState<Restored>();
  const [move,setMove] = useState('');
  const [words,setWords] = useState('');
  const [answerer,setAnswerer] = useState('');
  const [outcome,setOutcome] = useState('');
  const [kind,setKind] = useState('');
  const [recommendation,setRecommendation] = useState('drop');
  const t = page.task;
  const m = t.mark;
  const witness = q.me.startsWith('witness:');
  const house = space.kind === 'house';
  const owner = t.owner === q.me || witness;
  const holder = page.layers.flat().some(a => holdersOf(q.me).includes(a.assignee));
  const run = (action: string, args: object) => void act.run(async () => {
    await api.queueAction({action, task: t.number, ...args});
    setMove(''); setWords(''); setOutcome(''); setKind('');
  });
  const submit = () => {
    if (move === 'mark') return run(move,{question: words,...(answerer ? {answerer} : {})});
    if (move === 'mark_concern') return run(move,{concern: words});
    if (move === 'mark_withdraw') return run(move,{reason: words});
    if (move === 'mark_refer') return run(move,{recommendation,note: words,...(recommendation === 'revise' ? {outcome} : {})});
    run('mark_answer',{answer: move,note: words,...(move === 'proceed_revised' ? {outcome,class: kind} : {})});
  };
  const option = (id: string,title: string) => <button type="button" className={css.secondary} onClick={() => {setMove(id);setWords('');act.clear();}}>{title}</button>;
  const restore = () => void act.run(async () => { setRestored(await api.queueAction<Restored>({action: 'restore', task: t.number})); });
  return <div className={css.column}>
    <Classification task={t} labels={q.labels} names={names} page/>
    {house && page.priority?.offered && <select aria-label="Priority" value={t.priority ?? 'none'} disabled={act.busy} onChange={e => run('task_priority',{priority: e.target.value})}>
      <PriorityOptions/>
    </select>}
    {house && t.status === 'dropped' && page.restore && (page.restore.offered
      ? <div className={css.column}>
          <p className={css.note}>{t.triage === 'dropped' || t.triage === 'withdrawn'
            ? 'Restore brings it back to triage, attached to nothing, to be decided again; what its drop released stays released.'
            : 'Restore brings it back loose at the bottom of the backlog; what its drop released stays released.'}</p>
          <button type="button" className={css.primary} disabled={act.busy} onClick={restore}>Restore</button>
        </div>
      : <p className={css.note}>Not restored: {page.restore.reason}</p>)}
    {restored && <RestoredLines r={restored}/>}
    {(owner || holder) && <div className={css.row}>
      {Object.entries(q.labels ?? {}).map(([label,info]) => {
        const has = t.labels?.includes(label);
        if (info.retired && !has) return null;
        return <button key={label} type="button" className={css.secondary} title={info.meaning} disabled={act.busy} onClick={() => run('task_labels',{[has ? 'remove' : 'add']:[label]})}>{has ? 'Remove' : 'Add'} {label}</button>;
      })}
    </div>}
    {t.status === 'open' && <div className={css.row}>
      {!m ? option('mark','Mark questionable') : <>
        {option('mark_concern','Add a concern')}
        {m.marker === q.me && option('mark_withdraw','Withdraw')}
        {m.answerer === q.me && <>
          {option('proceed','Proceed')}
          {owner && option('proceed_revised','Proceed, revised')}
          {owner && option('drop','Drop')}
          {option('mark_refer','Refer')}
        </>}
      </>}
    </div>}
    {move && <div className={css.column}>
      {move === 'mark' && <select aria-label="Answerer" value={answerer} onChange={e => setAnswerer(e.target.value)}>
        <option value="">A witness</option>{q.members.map(x => <option key={x.assignee} value={x.assignee}>{x.name}</option>)}
      </select>}
      {move === 'mark_refer' && <select aria-label="Recommendation" value={recommendation} onChange={e => setRecommendation(e.target.value)}>
        <option value="drop">Recommend dropping</option><option value="revise">Recommend revising</option>
      </select>}
      {move === 'proceed_revised' && <select aria-label="Class" value={kind} onChange={e => setKind(e.target.value)}>
        <option value="">Choose a class</option><option value="clarification">Clarification · keep approvals</option><option value="change">Change · restart work and cancel active steps</option>
      </select>}
      {(move === 'proceed_revised' || (move === 'mark_refer' && recommendation === 'revise')) && <Field label="Revised outcome" value={outcome} onChange={e => setOutcome(e.target.value)}/>}
      <Field label={move === 'mark' ? 'Question' : move === 'mark_concern' ? 'Concern' : 'Reason'} value={words} onChange={e => setWords(e.target.value)}/>
      <button type="button" disabled={!words.trim() || act.busy} className={css.primary} onClick={submit}>Confirm {move.replaceAll('_',' ')}</button>
      {option('','Cancel')}
    </div>}
    <Said said={act.said}/>
  </div>;
}

type Wait = {on: number; to?: number; reason?: string | null; why?: string};
type Restored = {task: number; into?: string; released?: number[]; waits_stand?: Wait[]; waits_cleared?: Wait[]; waits_moved?: Wait[]};

/** What a restore says (sunna/queue#19): where it came back, what its drop released, and its own waits. */
function RestoredLines({ r }: { r: Restored }) {
  return <div className={css.column} role="status">
    <p>Restored #{r.task}{r.into === 'triage' ? ', back in triage, attached to nothing' : ''}.</p>
    {!!r.released?.length && <p>Its drop released {r.released.map(n => '#' + n).join(', ')}, which stay released.</p>}
    {r.waits_stand?.map(w => <p key={'s' + w.on}>Still waits on #{w.on}{w.reason ? ': ' + w.reason : ''}</p>)}
    {r.waits_cleared?.map(w => <p key={'c' + w.on}>No longer waits on #{w.on}: {w.why}</p>)}
    {r.waits_moved?.map(w => <p key={'m' + w.on}>Waits on #{w.to} in place of #{w.on}, folded into it</p>)}
  </div>;
}

type Preview = {preview: string; add: QueueTask[]; remove: QueueTask[]; held: QueueTask[]};
/** A new batch's make button says why it is off until a preview of the current rule and position is read (the server refuses a missing or stale one). */
const MAKE_REASON = 'batch-make-reason';
/**
 * A rule batch's rule, preview and save. Editing one (batch) folds under Manage batch and saves as Save rule; a new one is always open and
 * ends in Make the batch beside the caller's options and cancel, disabled with its reason until the current rule has been previewed.
 */
export function BatchControls({batch,rule='',name,top,open,done,locked=false,options,cancel}: {batch?: number;rule?: string;name?: string;top?: boolean;open?: boolean;done?: () => void;locked?: boolean;options?: ReactNode;cancel?: ReactNode}) {
  const {api,key} = useQueueSpace();
  const act = useAction(key);
  const [text,setText] = useState(rule);
  const [note,setNote] = useState('');
  const [read_,setRead] = useState<Preview & {rule: string; position?: string}>();
  const args = batch ? {batch} : {position: top ? 'top' : 'bottom'};
  // A preview holds only for the rule and position it was read with.
  const preview = read_ && read_.rule === text && read_.position === (args as {position?: string}).position ? read_ : undefined;
  const setPreview = (p?: Preview) => setRead(p && {...p, rule: text, position: (args as {position?: string}).position});
  // Under a Backlog filter a batch's Manage batch stays, disabled with the reason, and opens nothing (screen:next-house).
  if (locked) return <details open={false}><summary aria-disabled="true" aria-describedby={REORDER_REASON} onClick={e => e.preventDefault()}>Manage batch</summary></details>;
  const read = async () => setPreview(await api.queueAction<Preview>({action:'batch_preview',rule:text,...args}));
  const save = () => void act.run(async () => {
    try {
      await api.queueAction({action: batch ? 'batch_edit':'batch_make',rule:text,preview:preview?.preview,...args,...(batch ? {} : {open,...(name ? {name} : {})})});
      setPreview(undefined); done?.();
    } catch (e) {
      setPreview(undefined);
      throw e;
    }
  });
  const body = <>
    {(!batch || rule) && <div className={css.column}>
      <Field label="Rule" placeholder="label = bug AND project = tools" value={text} onChange={e => {setText(e.target.value);}}/>
      <button type="button" disabled={act.busy || !text} className={css.secondary} onClick={() => void act.run(read)}>Preview</button>
      {preview && <>
        {(['add','remove','held'] as const).map(k => <p key={k}>{k} · {preview[k].map(t => '#'+t.number+' '+t.title+(t.batch ? ' (Batch '+t.batch+')':'')).join(', ') || 'none'}</p>)}
        {batch && <button type="button" className={css.primary} disabled={act.busy} onClick={save}>Save rule</button>}
      </>}
    </div>}
    {!batch && <>
      {options}
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || !preview} aria-describedby={preview ? undefined : MAKE_REASON} onClick={save}>Make the batch</button>
        {cancel}
      </div>
      {!preview && <span id={MAKE_REASON} className={css.note}>{text.trim() ? 'Preview the rule first' : 'Write a rule first'}</span>}
    </>}
    {batch && <div className={css.row}>
      <Field label="Deletion note" value={note} onChange={e => setNote(e.target.value)}/>
      <button type="button" className={css.secondary} disabled={!note.trim() || act.busy} onClick={() => void act.run(async () => {await api.queueAction({action:'batch_delete',batch,note});})}>Delete batch</button>
    </div>}
    <Said said={act.said}/>
  </>;
  return batch ? <details><summary>Manage batch</summary>{body}</details> : <div className={css.column}>{body}</div>;
}
