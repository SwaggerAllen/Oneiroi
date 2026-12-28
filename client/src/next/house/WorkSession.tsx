import { useQueries, useQuery, useQueryClient } from '@tanstack/react-query';
import { Fragment, useEffect, useRef, useState } from 'react';
import { api, type HousePost, type TaskSessionEntry, type TaskWorkerEntry, type WorkThreads } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import { MessageView } from '../chat/Chat';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { sessionsKey } from '../chat/keys';
import { Markdown } from '../chat/Markdown';
import { newRef } from '../chat/outbox';
import { useLive } from '../live/context';
import { ScrollArea } from '../shell/ScrollArea';
import * as css from '../settings/settings.css';
import { draftKey } from '../state/drafts';
import { Composer } from './Composer';
import { taskSessions, thread as threadKey, when } from './keys';
import { actName } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { workHref, workPath } from './workRoutes';

type Lock = 'not_agreed' | 'opened_before_consent' | 'other_witness';

/** What a locked entry says in its message box's place (client#43): that the session exists, never its words. */
const LOCKED: Record<Lock, string> = {
  not_agreed: 'She has not agreed to her witness reading her work sessions. It exists; its words are hers.',
  opened_before_consent: 'This session opened before she agreed to her witness reading her work sessions. It exists; its words are hers.',
  other_witness: 'Another witness looks after her. The session exists; its words are not shown here.',
};

/**
 * What an entry with no session says (client#43, sunna/work#5): there is
 * none, so nothing says one exists; where his message may open it, that
 * his first message does, and where it may not, the check that says no.
 */
const NONE: Record<Lock | 'writable' | 'closed', string> = {
  writable: 'No session yet. Your first message opens it.',
  not_agreed: 'No session yet. She has not agreed to her witness reading her work sessions, so one opened now would be hers alone: no message to her goes from here.',
  opened_before_consent: 'No session yet.',
  other_witness: 'No session yet. Another witness looks after her: no message to her goes from here.',
  closed: 'No session yet. The task is closed: it takes no message.',
};

const lockOf = (e: TaskSessionEntry): Lock | null => (e.locked_reason ? e.locked_reason : null);

/** Whether the server lets the viewer write to her (sunna/work#5): to her open session he reads, or, with none yet, a first message that opens it. */
const boxFor = (e: TaskSessionEntry) => e.writable && (e.state === 'none' || (e.state === 'open' && e.readable && !!e.session_key));

/** The line every task session's message box carries (client#43): what it is not. */
const TALK_HERE = 'Talk here. Decide on the step.';

const WORKER_STATE: Record<TaskWorkerEntry['state'], string> = { working: 'working', released: 'released', lost: 'lost' };

/** The resident's handle in a mention, from her worker's name (`Lily's coder` → `Lily`). */
const coderMention = (task: number, worker: TaskWorkerEntry, residents: TaskSessionEntry[]) => {
  const her = residents.find((r) => r.resident_id === worker.resident_id)?.name ?? worker.name.replace(/'s coder$/, '');
  return `@T${task}-${her}-coder`;
};

function entryMeta(e: TaskSessionEntry): string {
  if (e.state === 'none') return 'no session yet';
  if (!e.readable) return 'words private';
  if (e.state === 'closed' || !e.writable) return 'read only';
  return 'open';
}

/**
 * A task's sessions under it in Work's Chat (client#43): one entry for
 * each resident on the task, then its worker's where it has one, read
 * from the task's sessions route. A locked entry is listed too: that the
 * session exists is no secret, its words are.
 */
export function SessionRows({ task, onOpen }: { task: number; onOpen: (who: string) => void }) {
  const read = useQuery({ queryKey: taskSessions(task), queryFn: () => api.householdTaskSessions(task) });
  if (!read.data) return null;
  const { residents, worker } = read.data;
  return (
    <>
      {residents.map((e) => (
        <li key={e.resident_id} className={w.docRow}>
          <div className={w.docMain}>
            <button type="button" className={css.linkButton} style={{ alignSelf: 'flex-start', textAlign: 'left' }} onClick={() => onOpen(e.resident_id)}>
              {e.name}
            </button>
            <span className={w.meta}>{entryMeta(e)}</span>
          </div>
        </li>
      ))}
      {worker && (
        <li className={w.docRow}>
          <div className={w.docMain}>
            <button type="button" className={css.linkButton} style={{ alignSelf: 'flex-start', textAlign: 'left' }} onClick={() => onOpen('worker')}>
              {worker.name}
            </button>
            <span className={w.meta}>{WORKER_STATE[worker.state]}</span>
          </div>
        </li>
      )}
    </>
  );
}

/**
 * A task's session open in Work's Chat (client#43): drawn as Work's other
 * chats are, its conversation and, where the server says the viewer may
 * write, the composer. `who` is a resident's id or `worker`.
 */
export function WorkSession({ overview: q, task, who, threads, onBack }: { overview: QueueOverview; task: number; who: string; threads?: WorkThreads; onBack: () => void }) {
  const read = useQuery({ queryKey: taskSessions(task), queryFn: () => api.householdTaskSessions(task) });
  const title = threads?.tasks.find((t) => t.number === task)?.title ?? q.tasks.find((t) => t.number === task)?.title ?? null;
  const entry = who === 'worker' ? null : (read.data?.residents.find((r) => r.resident_id === who) ?? null);
  const worker = who === 'worker' ? (read.data?.worker ?? null) : null;
  const name = entry?.name ?? worker?.name ?? '';
  const writable = !!entry && boxFor(entry);
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        <ScrollArea label={name || 'A task session'}>
          <div className={chat.list}>
            <div className={w.top}>
              <button type="button" className={css.back} onClick={onBack}>
                ‹ Chat
              </button>
              <a className={w.taskLink} href={workHref(workPath.task(task))}>
                #{task}
                {title ? ` · ${title}` : ''} ›
              </a>
            </div>
            {name && <h1 className={w.pageTitle}>{name}</h1>}
            {read.isPending && <p className={chat.system}>Reading the task's sessions…</p>}
            {read.isError && <p className={chat.system}>The task's sessions could not be read.</p>}
            {read.data && !entry && !worker && <p className={chat.system}>{who === 'worker' ? 'This task has no worker.' : 'She has no entry on this task.'}</p>}
            {entry && <ResidentSession task={task} entry={entry} />}
            {worker && read.data && <WorkerView task={task} worker={worker} residents={read.data.residents} threads={threads} />}
          </div>
        </ScrollArea>
        {entry && writable && <SessionBox overview={q} task={task} entry={entry} />}
      </div>
    </div>
  );
}

/** Her session's words where the server lets the viewer read them; otherwise only that it exists, or, with none yet, that there is none; no read is asked for. */
function ResidentSession({ task, entry }: { task: number; entry: TaskSessionEntry }) {
  const lock = lockOf(entry);
  const none = <p className={chat.system}>{NONE[entry.writable ? 'writable' : (lock ?? 'closed')]}</p>;
  if (entry.state === 'none') return none;
  if (!entry.readable) return <p className={chat.system}>{lock ? LOCKED[lock] : 'This session exists; its words are not shown here.'}</p>;
  if (!entry.session_key) return none;
  return (
    <>
      <Transcript task={task} residentId={entry.resident_id} sessionKey={entry.session_key} />
      {entry.state === 'closed' && <p className={chat.system}>The task is closed: its sessions read, and take no message.</p>}
      {entry.state === 'open' && !entry.writable && <p className={chat.system}>You can read this session; it takes no message from you.</p>}
    </>
  );
}

const PAGE = 60;

/** The session's transcript through the conversation's own read, its messages drawn as the chat draws them, live on its channel. */
function Transcript({ task, residentId, sessionKey }: { task: number; residentId: string; sessionKey: string }) {
  const [limit, setLimit] = useState(PAGE);
  const key = sessionsKey(residentId, 'work', sessionKey);
  const page = useQuery({ queryKey: [...key, limit], queryFn: () => api.transcriptPage(residentId, sessionKey, limit) });
  const queries = useQueryClient();
  const live = useLive();
  useEffect(() => {
    if (!live) return undefined;
    const again = () => void queries.invalidateQueries({ queryKey: key });
    const quiet = () => undefined;
    // Made private while open (sunna/work#3): her words leave the cache at once, and the task's sessions read again, so the entry turns locked.
    const locked = () => {
      // Reset, not removed: the open read forgets its words now and asks again, which the server refuses.
      void queries.resetQueries({ queryKey: key });
      void queries.invalidateQueries({ queryKey: taskSessions(task) });
    };
    return live.session(residentId, sessionKey, { joined: again, started: quiet, status: quiet, turn: again, settled: again, failed: again, locked });
    // The key is the resident's and the session's: those two are the dependencies.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [live, task, residentId, sessionKey, queries]);
  // A refusal shows no words: the server's answer is all there is to say.
  if (page.isError) return <p className={chat.system}>Its words could not be read here.</p>;
  if (!page.data) return <p className={chat.system}>Reading the session…</p>;
  const { messages, more } = page.data;
  return (
    <>
      {more && (
        <button type="button" className={chat.linkButton} style={{ alignSelf: 'center' }} onClick={() => setLimit(limit + PAGE)}>
          Earlier messages
        </button>
      )}
      {messages.length === 0 && <p className={chat.system}>Nothing said in it yet.</p>}
      {messages.map((m) => (
        <MessageView key={m.cursor} m={m} unreadRule={false} domainRule={null} onCite={() => undefined} reacts={null} />
      ))}
    </>
  );
}

/**
 * The composer under a session the viewer may write to (client#43,
 * sunna/work#5): the conversation's message route, and the line saying
 * what it is not. With no session yet, the first send opens hers on the
 * task, then sends; the key the open gave is kept, so a send that fails
 * after it leaves his words in the box and the next goes to that session
 * without opening another. It stays mounted as the entry turns open, so
 * what the box holds and what it said stay with it.
 */
function SessionBox({ overview: q, task, entry }: { overview: QueueOverview; task: number; entry: TaskSessionEntry }) {
  const opened = useRef<string | null>(null);
  const keyOf = async (): Promise<string> => {
    if (entry.session_key) return entry.session_key;
    if (opened.current) return opened.current;
    const { key } = await api.householdTaskSessionOpen(task, entry.resident_id);
    opened.current = key;
    return key;
  };
  // The ref is read only when sending; the box reads again what the entry's key names.
  const sessionKey = entry.session_key;
  return (
    <Composer
      label={`Talk with ${entry.name}`}
      wordsLabel="Your message"
      placeholder={`Talk with ${entry.name} about #${task}`}
      sendLabel="Send"
      send={async (words) => {
        const key = await keyOf();
        await api.submit(entry.resident_id, key, words, newRef());
      }}
      // The task's sessions read again: an entry that had none turns open.
      keys={sessionKey ? [taskSessions(task), sessionsKey(entry.resident_id, 'work', sessionKey)] : [taskSessions(task)]}
      draft={draftKey('work', 'session', `${task}/${entry.resident_id}`)}
      aside={<Waiting overview={q} task={task} />}
    />
  );
}

/** "Talk here. Decide on the step.", with links to the task's steps and questions waiting on the viewer. */
export function Waiting({ overview: q, task }: { overview: QueueOverview; task: number }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const page = useQuery({ queryKey: [...QUEUE, 'task', task], queryFn: () => qa.queueTask(task) });
  const steps = (page.data?.layers.flat() ?? []).filter((a) => a.type !== 'question' && a.assignee === q.me && (a.view === 'ready' || a.view === 'active'));
  const asked = (page.data?.questions ?? []).filter((x) => x.status === 'open' && x.answerer === q.me);
  return (
    <span aria-label="Where decisions go" style={{ display: 'inline-flex', flexWrap: 'wrap', gap: 8, justifyContent: 'center' }}>
      <span>{TALK_HERE}</span>
      {steps.map((a) => (
        <a key={a.act_id} className={chat.linkButton} href={workHref(workPath.activity(task, a.act_id))}>
          {a.act_id} {actName(a)}
        </a>
      ))}
      {asked.map((x) => (
        <a key={x.citation} className={chat.linkButton} href={workHref(workPath.activity(task, x.citation))}>
          {x.citation}
        </a>
      ))}
    </span>
  );
}

/**
 * The task's worker (client#43, sunna/coder#3): its state and its posts
 * in the task's threads, those under its name, with no message box.
 */
function WorkerView({ task, worker, residents, threads }: { task: number; worker: TaskWorkerEntry; residents: TaskSessionEntry[]; threads?: WorkThreads }) {
  const t = threads?.tasks.find((x) => x.number === task);
  const paths = t ? [t.thread.path, ...t.doc_threads.map((d) => d.path)] : [`threads/work-task-${task}`];
  const reads = useQueries({ queries: paths.map((path) => ({ queryKey: threadKey(path), queryFn: () => api.householdRead(path) })) });
  const posts: { path: string; post: HousePost }[] = reads.flatMap((r, i) => (r.data?.replies ?? []).filter((p) => p.meta.by === worker.name).map((post) => ({ path: paths[i], post })));
  posts.sort((a, b) => (a.post.meta.at ?? '').localeCompare(b.post.meta.at ?? ''));
  return (
    <>
      <p className={chat.system}>
        {worker.name} · {WORKER_STATE[worker.state]}
        {worker.started_at ? ` · since ${when(worker.started_at)}` : ''}
      </p>
      <p className={chat.system}>
        It takes no message here: reach it with <code>{coderMention(task, worker, residents)}</code> in the task's thread.
      </p>
      {reads.some((r) => r.isPending) && <p className={chat.system}>Reading its posts…</p>}
      {reads.every((r) => !r.isPending) && posts.length === 0 && <p className={chat.system}>No posts of its yet.</p>}
      {posts.map(({ path, post }) => (
        <Fragment key={post.path}>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <span className={chat.meta}>
              <span>{post.meta.by}</span>
              <span>{when(post.meta.at)}</span>
              {path !== t?.thread.path && <span>{t?.doc_threads.find((d) => d.path === path)?.doc ?? path}</span>}
            </span>
            <div className={chat.prose}>
              <Markdown text={post.body.trim()} onCite={() => undefined} />
            </div>
          </div>
        </Fragment>
      ))}
    </>
  );
}
