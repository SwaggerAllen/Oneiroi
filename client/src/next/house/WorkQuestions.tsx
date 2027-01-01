import { QueueCopy } from './SpaceCopy';
import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router';
import type { QueueOverview, QueueQuestionListed, QueueQuestionStatus } from '../../api/types';
import * as css from '../settings/settings.css';
import { decisionWords, nameOf, oldestFirst, openFor, QUESTION_STATUSES, since, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { workHref, workPath } from './workRoutes';

/**
 * Work's Questions (client#34, sunna#197): questions as such, from the
 * questions read, filtered by who answers them, their task, and their
 * status, open, answered, withdrawn or superseded (the query holds them);
 * never skipped, since a question is no activity. Each row says the
 * decision asked, who answers it, its task and its citation (its asking
 * step's), and how long it has been open (or since it closed), and opens
 * the question's page. Closed questions stay here, under their status;
 * they are never Records.
 */
export function WorkQuestions({ overview: q, names }: { overview: QueueOverview; names: Names }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const [params, setParams] = useSearchParams();
  const task = Number(params.get('task')) || undefined;
  const who = params.get('who') || null;
  const state: QueueQuestionStatus = QUESTION_STATUSES.find((s) => s === params.get('state')) ?? 'open';
  const set = (k: string, v: string | null) => {
    const next = new URLSearchParams(params);
    if (v) next.set(k, v);
    else next.delete(k);
    setParams(next, { replace: true });
  };
  const read = useQuery({
    queryKey: [...QUEUE, 'questions', task ?? null, who, state],
    queryFn: () => qa.queueQuestions({ answerer: who, task, status: [state] }),
  });
  const rows = oldestFirst(read.data ?? []);
  return (
    <>
      <div className={w.top}>
        <h1 className={w.pageTitle}>Questions</h1>
      </div>
      <div className={w.segmented} role="group" aria-label="Status">
        {QUESTION_STATUSES.map((s) => (
          <button key={s} type="button" className={w.segment} aria-pressed={state === s} onClick={() => set('state', s === 'open' ? null : s)}>
            {STATUS_LABEL[s]}
          </button>
        ))}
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
      {read.isPending && <p className={css.note}>Reading…</p>}
      {read.isError && <p className={css.refused}>The questions could not be read.</p>}
      {read.data && rows.length === 0 && <p className={css.note}>No {state} questions here.</p>}
      {rows.length > 0 && (
        <ul className={w.docs} aria-label="Questions">
          {rows.map((x) => (
            <li key={`${x.task}/${x.citation}`} className={w.docRow}><QueueCopy kind="question" target={x.citation} />
              <div className={w.docMain}>
                <a className={css.linkButton} href={workHref(workPath.activity(x.task, x.citation))}>
                  {decisionWords(x)}
                </a>
                <span className={w.meta}>
                  {nameOf(names, x.answerer)} answers · #{x.task}
                  {x.title ? ` ${x.title}` : ''} · {x.citation} · {ageLine(x)}
                </span>
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

const STATUS_LABEL: Record<QueueQuestionStatus, string> = { open: 'Open', answered: 'Answered', withdrawn: 'Withdrawn', superseded: 'Superseded' };

/** How long it has been open, or since when it closed. */
function ageLine(x: QueueQuestionListed): string {
  if (x.status === 'open') return `open ${openFor(x)}`;
  const at = x.status === 'answered' ? (x.answered_at ?? x.closed_at) : x.closed_at;
  return `${x.status} ${since(at ?? x.asked_at)} ago`;
}
