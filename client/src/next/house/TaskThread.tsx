import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Component, createRef, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { api, RequestFailed } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import * as chat from '../chat/chat.css';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { unreadKey } from '../state/keys';
import { thread, when, WORK_THREADS } from './keys';
import { useQueueSpace } from './queueSpace';
import { historyLine, pin, type Names } from './queueText';
import { after, arrivals, isMine, isNew, readMark, streamWindow, taskStream, type Entry, type Filter } from './taskStream';
import { threadId } from '../shell/copy';
import { HOUSE_SPACE } from './space';
import { SpaceCopy } from './SpaceCopy';
import { replyNumber } from './houseReacts';
import { ThreadReply, Words } from './Threads';
import * as css from './threads.css';
import * as w from './work.css';

type Props = { overview: QueueOverview; task: number; path: string; events: boolean; onJump: (thread: string) => void };
const filters = { all: 'All', posts: 'Posts only', events: 'Events only' };
const empty = { all: 'No entries on this task yet.', posts: 'No posts on this task yet.', events: 'No events on this task yet.' };
const button = `${w.segment} ${css.target}`;

/** A device preference, independent of the opening's filter and the account's read mark. */
function useOrder(viewer: string) {
  const key = `work:task-order:${viewer}`;
  const [newest, setNewest] = useState(() => {
    try {
      return localStorage.getItem(key) !== 'oldest';
    } catch {
      return true;
    }
  });
  const toggle = () => {
    setNewest(!newest);
    try {
      localStorage.setItem(key, newest ? 'oldest' : 'newest');
    } catch {
      // Storage disabled. Still honour this opening's choice.
    }
  };
  return { newest, toggle };
}

/** The two whole reads share their usual keys, so each notice refreshes the same data as on the task page and in Chat. */
export function TaskThread({ overview, task, path, events, onJump }: Props) {
  const { key, api: queue } = useQueueSpace();
  const page = useQuery({ queryKey: [...key, 'task', task], queryFn: () => queue.queueTask(task) });
  // As in ThreadView, the author's session can settle use-citations after its notice.
  const doc = useQuery({ queryKey: thread(path), queryFn: () => api.householdRead(path), refetchInterval: PUSHED_FALLBACK_MS });
  const unread = useQuery({ queryKey: unreadKey(), queryFn: api.unread });
  const [since, setSince] = useState<string | null | undefined>(undefined);
  if (since === undefined && !unread.isPending) setSince(unread.data?.work?.seen?.[path] ?? null);
  const [filter, setFilter] = useState<Filter>(events ? 'events' : 'all');
  const { newest, toggle } = useOrder(overview.me);
  const entries = useMemo(() => taskStream(doc.data, page.data?.history, filter), [doc.data, page.data?.history, filter]);
  const [view, setView] = useState(() => ({
    filter,
    heldHistory: false,
    heldThread: false,
    entries: null as Entry[] | null,
    oldest: null as Entry | null,
    changes: null as ReturnType<typeof arrivals> | null,
  }));
  // A 404 holds an empty thread, even while its next read is pending.
  const unopened = doc.error instanceof RequestFailed && doc.error.status === 404;
  const heldThread = view.heldThread || doc.data !== undefined || unopened;
  const heldHistory = view.heldHistory || page.data !== undefined;
  const firstRead = heldThread !== view.heldThread || heldHistory !== view.heldHistory;
  const pending = (doc.isPending || page.isPending) && (view.entries === null || (!page.data && !doc.data));
  // The first good read of either source opens a fresh window (client#82, client#84).
  const reset = firstRead || view.filter !== filter || view.entries === null;
  if (!pending && (reset || view.entries !== entries)) {
    setView({
      filter,
      heldHistory,
      heldThread,
      entries,
      oldest: streamWindow(entries, reset ? null : view.oldest, newest).oldest,
      changes: reset ? null : arrivals(view.entries ?? [], entries),
    });
  }
  const { drawn, remaining, next } = streamWindow(entries, view.oldest, newest);
  const jump = useRef<string | null>(null);
  useLayoutEffect(() => {
    if (!jump.current) return;
    const target = document.getElementById(jump.current);
    target?.focus({ preventScroll: true });
    target?.scrollIntoView?.({ block: 'center' });
    jump.current = null;
  });
  const go = (entry: Entry) => {
    jump.current = entry.id;
    setView({ ...view, oldest: drawn.some((e) => e.id === entry.id) ? view.oldest : entry });
  };

  const queries = useQueryClient();
  const mark = pending || doc.isError || doc.isFetching || since === undefined ? null : readMark(doc.data, drawn, since, overview.me);
  const sent = useRef<string | null>(null);
  const household = overview.household_id;
  useEffect(() => {
    if (!mark || (sent.current && !after(mark, sent.current))) return;
    sent.current = mark;
    void api.markRead(`work:${household}`, mark, path).then(() => {
      void queries.invalidateQueries({ queryKey: unreadKey() });
      void queries.invalidateQueries({ queryKey: WORK_THREADS });
      void queries.invalidateQueries({ queryKey: [...key, 'task', task], refetchType: 'none' });
    }).catch(() => {
      if (sent.current === mark) sent.current = null;
    });
  }, [mark, household, path, queries, task, key]);

  const threadFailed = doc.isError && (doc.data || !unopened);
  const failed = page.isError || threadFailed;
  const missingBoth = page.isError && threadFailed && !page.data && !doc.data;
  const retry = () => {
    if (page.isError) void page.refetch();
    if (threadFailed) void doc.refetch();
  };
  const names = { ...Object.fromEntries(overview.members.map((m) => [m.assignee, m.name])), [overview.me]: 'you' };
  const older = remaining > 0 && <button type="button" className={button} onClick={() => setView({ ...view, oldest: next })}>Load older ({remaining})</button>;

  // Copy citation (client#70 to #72): the whole thread in the header and each reply on its row, at the commit of the thread read in hand; with none held, no control.
  const held = doc.data;
  return (
    <>
      {held && (
        <div>
          <SpaceCopy header space={HOUSE_SPACE} kind="thread" target={threadId(held.path)} pin={held.commit} />
        </div>
      )}
      <div className={w.segmented} role="group" aria-label="Task thread">
        {(Object.keys(filters) as Filter[]).map((f) => (
          <button type="button" className={button} key={f} aria-pressed={filter === f} onClick={() => setFilter(f)}>{filters[f]}</button>
        ))}
        <button type="button" className={button} onClick={toggle}>{newest ? 'Newest first' : 'Oldest first'}</button>
      </div>
      <Anchored key={`${filter}:${newest}`}>
        {pending && <p className={chat.system}>Reading the task…</p>}
        {failed && (
          <div role="alert">
            {missingBoth ? "The thread and the task's history couldn't be read." : (
              <>
                {page.isError && <p>{page.data ? "The task's history is stale." : "The task's history couldn't be read: events are missing here."}</p>}
                {threadFailed && <p>{doc.data ? 'The thread is stale.' : "The thread couldn't be read: posts and the platform's lines are missing."}</p>}
              </>
            )}
            <button type="button" className={button} onClick={retry}>Retry</button>
          </div>
        )}
        {!missingBoth && !pending && (
          <>
            <div aria-live="polite" className={w.meta}>
              {view.changes && <Changes changes={view.changes} go={go} />}
            </div>
            {!failed && !drawn.length && <p className={chat.system}>{empty[filter]}</p>}
            {!newest && older}
            <div role="feed" aria-label="Task entries" className={css.feed}>
              {drawn.map((entry) => (
                <article className={css.article} key={entry.id} id={entry.id} tabIndex={-1}>
                  <Item entry={entry} names={names} since={since ?? null} me={overview.me} onJump={onJump} thread={held ? { id: threadId(held.path), commit: held.commit } : null} />
                </article>
              ))}
            </div>
            {newest && older}
          </>
        )}
      </Anchored>
    </>
  );
}

function Changes({ changes, go }: { changes: ReturnType<typeof arrivals>; go: (entry: Entry) => void }) {
  const n = changes.fresh.length;
  return (
    <>
      {n > 0 && <div key={changes.fresh[0].id}>{n === 1 ? '1 new entry' : `${n} new entries`}</div>}
      {changes.earlier.map((e) => (
        <div key={e.id}>
          1 earlier entry arrived: {e.kind === 'history' ? [e.row.act_id ?? 'task', e.row.what, e.row.outcome].filter(Boolean).join(' ') : e.post.meta.by} · {when(e.at)}{' '}
          <button type="button" className={`${chat.linkButton} ${css.target}`} onClick={() => go(e)}>Jump to it</button>
        </div>
      ))}
      {changes.replaced.map((e) => e.kind === 'history' && <div key={`matched:${e.id}`}>The platform's line for {e.row.act_id ?? 'the task'} is now shown as its event.</div>)}
    </>
  );
}

/** A history event has no copy control (client#70); the trunk has none of its own, as in the house's threads. */
function Item({ entry, names, since, me, onJump, thread }: { entry: Entry; names: Names; since: string | null; me: string; onJump: Props['onJump']; thread: { id: string; commit?: string | null } | null }) {
  const pill = isNew(entry, since) && <span className={css.pill}>new</span>;
  if (entry.kind === 'history') {
    const h = entry.row;
    // The step tag supplies historyLine's leading act id.
    const words = historyLine({ ...h, act_id: null }, names);
    const token = h.pin ? pin(h.pin) : '';
    const at = token ? words.indexOf(token) : -1;
    return (
      <div className={css.event}>
        <time dateTime={h.at} className={w.meta}>{when(h.at)}</time> <span className={css.tag}>{h.act_id ?? 'task'}</span>{' '}
        {at < 0 ? words : <>{words.slice(0, at)}<span className={css.token}>{token}</span>{words.slice(at + token.length)}</>} {pill}
      </div>
    );
  }
  const post = entry.post;
  if (entry.kind === 'trunk') return <Words body={post.body} />;
  const n = replyNumber(post);
  return (
    <>
      {thread && <SpaceCopy space={HOUSE_SPACE} kind="thread" target={n ? `${thread.id}/${n}` : null} pin={thread.commit} />}
      <ThreadReply r={post} mine={isMine(post, me)} fresh={after(entry.at, since)} onJump={onJump} />
      {pill && <div className={chat.system}>{pill}</div>}
    </>
  );
}

/** React's snapshot runs before it moves any articles, unlike an effect. */
class Anchored extends Component<{ children: ReactNode }> {
  root = createRef<HTMLDivElement>();

  getSnapshotBeforeUpdate() {
    const scroller = this.root.current?.closest('[role="region"]');
    if (!scroller) return null;
    const bounds = scroller.getBoundingClientRect();
    for (const node of this.root.current!.querySelectorAll('article')) {
      const rect = node.getBoundingClientRect();
      if (rect.bottom > bounds.top && rect.top < bounds.bottom) return { scroller, node, top: rect.top };
    }
    return null;
  }

  componentDidUpdate(_props: unknown, _state: unknown, anchor: ReturnType<Anchored['getSnapshotBeforeUpdate']>) {
    if (anchor?.node.isConnected) anchor.scroller.scrollTop += anchor.node.getBoundingClientRect().top - anchor.top;
  }

  render() {
    return <div ref={this.root} className={css.feed}>{this.props.children}</div>;
  }
}
