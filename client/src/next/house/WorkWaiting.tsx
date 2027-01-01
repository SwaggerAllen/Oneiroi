import { QueueCopy } from './SpaceCopy';
import { useQuery } from '@tanstack/react-query';
import type { QueueCard, QueueLaterCard, QueueOverview, QueueQuestionListed } from '../../api/types';
import * as css from '../settings/settings.css';
import { decisionWords, nameOf, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { workHref, workPath } from './workRoutes';

/**
 * Work's waiting view (sunna#191, brain#174; screen:next-house): for one
 * member, Mine or a named one, the two groups. *Needs my decision or
 * action now* is the only group counted, the bell's; *Will come to me
 * later* is shown, each row with what it waits behind (`until`), and
 * never counted. It sits in Backlog, above the backlog, driven by the
 * same whose-work filter (a reading, raised in PR #224); Everyone shows
 * none, and the backlog keeps its per-row words.
 *
 * Open questions the member answers are counted once, as questions
 * (sunna#197): from the waiting read's own `questions`, never from
 * activity rows.
 */
export function WorkWaiting({ overview: q, names, who }: { overview: QueueOverview; names: Names; who: string }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const waiting = useQuery({ queryKey: [...QUEUE, 'waiting', who], queryFn: () => qa.queueWaiting(who) });
  const mine = who === q.me;
  const name = nameOf(names, who);
  const nowTitle = mine ? 'Needs my decision or action now' : `Needs ${name}'s decision or action now`;
  const laterTitle = mine ? 'Will come to me later' : `Will come to ${name} later`;
  if (waiting.isPending) return <p className={css.note}>Reading what waits…</p>;
  if (!waiting.data) return <p className={css.refused}>What waits could not be read.</p>;
  // A question is no activity: any question row is left out, and each open question counted once from the read's `questions`.
  const now = waiting.data.now.filter((c) => c.type !== 'question');
  const later = waiting.data.later.filter((c) => c.type !== 'question');
  const questions = (waiting.data.questions ?? []).filter((x) => x.status === 'open');
  const marks = waiting.data.marks ?? [];
  const count = marks.length + now.length + questions.length;
  return (
    <>
      <section aria-label={nowTitle}>
        <h2 className={css.subheading}>
          {nowTitle} · {count}
        </h2>
        {count === 0 ? (
          <p className={css.note}>Nothing now.</p>
        ) : (
          <ul className={w.docs}>
            {marks.map(({number,title,mark}) => <li key={number} className={w.docRow}>
              <a href={workHref(workPath.task(number))}>Questionable #{number} {title} · {mark && nameOf(names,mark.marker)} · {mark?.question} {mark?.concerns.map(c => c.concern).join(' · ')}</a>
            </li>)}
            {questions.map((x) => (
              <QuestionRow key={`${x.task}/${x.citation}`} question={x} />
            ))}
            {now.map((c) => (
              <Row key={`${c.task}/${c.act}`} card={c} detail={c.view} />
            ))}
          </ul>
        )}
      </section>
      <section aria-label={laterTitle}>
        {/* Shown, never counted (sunna#191): no number on this group. */}
        <h2 className={css.subheading}>{laterTitle}</h2>
        {later.length === 0 ? (
          <p className={css.note}>Nothing later.</p>
        ) : (
          <ul className={w.docs}>
            {later.map((c: QueueLaterCard) => (
              <Row key={`${c.task}/${c.act}`} card={c} detail={`after ${c.until}`} />
            ))}
          </ul>
        )}
      </section>
    </>
  );
}

function Row({ card: c, detail }: { card: QueueCard | QueueLaterCard; detail: string }) {
  return (
    <li className={w.docRow}>
      <div className={w.docMain}>
        <QueueCopy kind="step" target={c.act} /><a className={css.linkButton} href={workHref(workPath.activity(c.task, c.act))}>
          {c.act} {c.name ?? c.type}
        </a>
        <span className={w.meta}>
          #{c.task} {c.task_title} · {detail}
        </span>
      </div>
    </li>
  );
}

function QuestionRow({ question: x }: { question: QueueQuestionListed }) {
  return (
    <li className={w.docRow}>
      <div className={w.docMain}>
        <QueueCopy kind="question" target={x.citation} /><a className={css.linkButton} href={workHref(workPath.activity(x.task, x.citation))}>
          {x.citation} {decisionWords(x)}
        </a>
        <span className={w.meta}>
          #{x.task} {x.title} · a question to answer
        </span>
      </div>
    </li>
  );
}
