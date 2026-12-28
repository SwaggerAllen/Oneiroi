import { useState } from 'react';
import type { QueueOverview, QueueTask, QueueTaskPage } from '../../api/types';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAction } from '../state/useAction';
import { holdersOf, nameOf, REORDER_REASON, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';

export function Classification({ task, labels, names }: { task: QueueTask; labels: QueueOverview['labels']; names: Names }) {
  const m = task.mark;
  return <>
    {!!task.labels?.length && <span className={css.meta}>{task.labels.map(l => labels?.[l]?.retired ? l + ' (retired)' : l).join(' · ')}</span>}
    {task.batch_rule && <span className={css.note}>Matches {task.batch_rule}</span>}
    {m && <aside style={{ borderInlineStart: '4px solid #d79a23', padding: '8px 12px', background: '#d79a231c' }}>
      <strong>Questionable · {nameOf(names,m.marker)} asks {nameOf(names,m.answerer)}</strong>
      <p>{m.question}</p>
      {m.concerns.map(c => <p key={c.at}>{nameOf(names,c.by)} · {c.concern}</p>)}
      {m.referral && <p>{m.referral.by && nameOf(names,m.referral.by)} recommends {m.referral.recommendation} · {m.referral.outcome} {m.referral.note}</p>}
      {m.merges.map(f => <p key={f.pr}>{f.pr} merged at {f.sha} into {f.base ?? 'main'} while questionable</p>)}
    </aside>}
  </>;
}

export function TaskClassification({ page, overview: q, names }: { page: QueueTaskPage; overview: QueueOverview; names: Names }) {
  const {api,key} = useQueueSpace();
  const act = useAction(key);
  const [move,setMove] = useState('');
  const [words,setWords] = useState('');
  const [answerer,setAnswerer] = useState('');
  const [outcome,setOutcome] = useState('');
  const [kind,setKind] = useState('');
  const [recommendation,setRecommendation] = useState('drop');
  const t = page.task;
  const m = t.mark;
  const owner = t.owner === q.me || q.me.startsWith('witness:');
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
  return <div className={css.column}>
    <Classification task={t} labels={q.labels} names={names}/>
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

type Preview = {preview: string; add: QueueTask[]; remove: QueueTask[]; held: QueueTask[]};
export function BatchControls({batch,rule='',name,top,open,done,locked=false}: {batch?: number;rule?: string;name?: string;top?: boolean;open?: boolean;done?: () => void;locked?: boolean}) {
  const {api,key} = useQueueSpace();
  const act = useAction(key);
  const [text,setText] = useState(rule);
  const [note,setNote] = useState('');
  const [preview,setPreview] = useState<Preview>();
  const args = batch ? {batch} : {position: top ? 'top' : 'bottom'};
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
  return <details open={!batch}><summary>{batch ? 'Manage batch' : 'Rule and preview'}</summary>
    {(!batch || rule) && <div className={css.column}>
      <Field label="Rule" placeholder="label = bug AND project = tools" value={text} onChange={e => {setText(e.target.value);setPreview(undefined);}}/>
      <button type="button" disabled={act.busy || !text} className={css.secondary} onClick={() => void act.run(read)}>Preview</button>
      {preview && <>
        {(['add','remove','held'] as const).map(k => <p key={k}>{k} · {preview[k].map(t => '#'+t.number+' '+t.title+(t.batch ? ' (Batch '+t.batch+')':'')).join(', ') || 'none'}</p>)}
        <button type="button" className={css.primary} disabled={act.busy} onClick={save}>Save rule</button>
      </>}
    </div>}
    {batch && <div className={css.row}>
      <Field label="Deletion note" value={note} onChange={e => setNote(e.target.value)}/>
      <button type="button" className={css.secondary} disabled={!note.trim() || act.busy} onClick={() => void act.run(async () => {await api.queueAction({action:'batch_delete',batch,note});})}>Delete batch</button>
    </div>}
    <Said said={act.said}/>
  </details>;
}
