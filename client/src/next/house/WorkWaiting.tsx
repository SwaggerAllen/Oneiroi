import { useQuery } from '@tanstack/react-query';
import type { QueueCard, QueueLaterCard, QueueOverview } from '../../api/types';
import * as css from '../settings/settings.css';
import { nameOf, type Names } from './queueText';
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
  const { now, later } = waiting.data;
  return (
    <>
      <section aria-label={nowTitle}>
        <h2 className={css.subheading}>
          {nowTitle} · {now.length}
        </h2>
        {now.length === 0 ? (
          <p className={css.note}>Nothing now.</p>
        ) : (
          <ul className={w.docs}>
            {now.map((c) => (
              <Row key={`${c.task}/${c.act}`} card={c} detail={c.type === 'question' ? 'a question to answer' : c.view} />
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
        <a className={css.linkButton} href={workHref(workPath.activity(c.task, c.act))}>
          {c.act} {c.type === 'question' ? (c.decision ?? c.name ?? c.type) : (c.name ?? c.type)}
        </a>
        <span className={w.meta}>
          #{c.task} {c.task_title} · {detail}
        </span>
      </div>
    </li>
  );
}
