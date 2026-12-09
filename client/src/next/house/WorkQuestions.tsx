import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router';
import type { QueueOverview } from '../../api/types';
import * as css from '../settings/settings.css';
import { nameOf, oldestFirst, since, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { workHref, workPath } from './workRoutes';

/**
 * Work's Questions (client#34, sunna#157): every queue question, filtered
 * by who answers it, its task, and open or answered (the query holds
 * them). Each row says the decision asked, who answers it, its task and
 * step, and how long it has been open (or when it was answered), and
 * opens the question's page. Answered questions stay here, under
 * Answered; they are never Records.
 */
export function WorkQuestions({ overview: q, names }: { overview: QueueOverview; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const [params, setParams] = useSearchParams();
  const task = Number(params.get('task')) || undefined;
  const who = params.get('who') || null;
  const state = params.get('state') === 'answered' ? 'answered' : 'open';
  const set = (k: string, v: string | null) => {
    const next = new URLSearchParams(params);
    if (v) next.set(k, v);
    else next.delete(k);
    setParams(next, { replace: true });
  };
  const view = state === 'open' ? ['ready', 'active'] : ['done'];
  const cards = useQuery({
    queryKey: [...QUEUE, 'questions', task ?? null, who, state],
    queryFn: () => qa.queueActivities({ type: 'question', task, who: who ?? 'anyone', view }),
  });
  const rows = oldestFirst((cards.data ?? []).filter((c) => c.type === 'question'));
  return (
    <>
      <div className={w.top}>
        <h1 className={w.pageTitle}>Questions</h1>
      </div>
      <div className={w.segmented} role="group" aria-label="Open or answered">
        <button type="button" className={w.segment} aria-pressed={state === 'open'} onClick={() => set('state', null)}>
          Open
        </button>
        <button type="button" className={w.segment} aria-pressed={state === 'answered'} onClick={() => set('state', 'answered')}>
          Answered
        </button>
      </div>
      <div className={w.segmented} role="group" aria-label="Filters">
        <select className={w.select} aria-label="Who answers" value={who ?? ''} onChange={(e) => set('who', e.target.value || null)}>
          <option value="">Who answers: anyone</option>
          {q.members.map((m) => (
            <option key={m.assignee} value={m.assignee}>
              {m.assignee === q.me ? 'you' : m.name}
            </option>
          ))}
        </select>
        <select className={w.select} aria-label="Task" value={task ?? ''} onChange={(e) => set('task', e.target.value || null)}>
          <option value="">Task: all</option>
          {q.tasks
            .filter((t) => !t.archived_at)
            .map((t) => (
              <option key={t.number} value={t.number}>
                #{t.number} {t.title}
              </option>
            ))}
        </select>
      </div>
      {cards.isPending && <p className={css.note}>Reading…</p>}
      {cards.isError && <p className={css.refused}>The questions could not be read.</p>}
      {cards.data && rows.length === 0 && <p className={css.note}>{state === 'open' ? 'No open questions here.' : 'No answered questions here.'}</p>}
      {rows.length > 0 && (
        <ul className={w.docs} aria-label="Questions">
          {rows.map((c) => (
            <li key={`${c.task}/${c.act}`} className={w.docRow}>
              <div className={w.docMain}>
                <a className={css.linkButton} href={workHref(workPath.activity(c.task, c.act))}>
                  {c.decision ?? c.name ?? c.act}
                </a>
                <span className={w.meta}>
                  {nameOf(names, c.assignee)} answers · #{c.task} {c.task_title}
                  {c.asks ? ` · beside ${c.asks}` : ''} · {state === 'open' ? `open ${since(c.ready_at)}` : `answered ${since(c.answered_at ?? c.updated_at)} ago`}
                </span>
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
