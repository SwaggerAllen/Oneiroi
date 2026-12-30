import { useQueries, useQuery, useQueryClient } from '@tanstack/react-query';
import { Fragment, useCallback, type ReactNode } from 'react';
import { api, type HousePost, type TaskSessionEntry, type TaskWorkerEntry, type WorkThreads } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import { Chat } from '../chat/Chat';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { Markdown } from '../chat/Markdown';
import { ScrollArea } from '../shell/ScrollArea';
import * as css from '../settings/settings.css';
import { draftKey } from '../state/drafts';
import { sessionSlot } from '../state/generations';
import { taskSessions, thread as threadKey, when } from './keys';
import { actName } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { workHref, workPath } from './workRoutes';

type Lock = 'not_agreed' | 'opened_before_consent' | 'other_witness';

/** What a locked entry says in its message box's place (client#180): that the session exists, never its words. */
const LOCKED: Record<Lock, string> = {
  not_agreed: 'She has not agreed to her witness reading her work sessions. It exists; its words are hers.',
  opened_before_consent: 'This session opened before she agreed to her witness reading her work sessions. It exists; its words are hers.',
  other_witness: 'Another witness looks after her. The session exists; its words are not shown here.',
};

/**
 * What an entry with no session says (client#180, sunna/work#5): there is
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

/** The line every task session's message box carries (client#180): what it is not. */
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
 * A task's sessions under it in Work's Chat (client#180): one entry for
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
 * A task's session open in Work's Chat (client#180): a resident's whose
 * words he may read, or who has none yet and may take his first message,
 * drawn as her main chat is; any other entry, and the worker's, as the
 * lines saying what there is. `who` is a resident's id or `worker`.
 */
export function WorkSession({ overview: q, task, who, threads, onBack }: { overview: QueueOverview; task: number; who: string; threads?: WorkThreads; onBack: () => void }) {
  const read = useQuery({ queryKey: taskSessions(task), queryFn: () => api.householdTaskSessions(task) });
  const title = threads?.tasks.find((t) => t.number === task)?.title ?? q.tasks.find((t) => t.number === task)?.title ?? null;
  const entry = who === 'worker' ? null : (read.data?.residents.find((r) => r.resident_id === who) ?? null);
  const worker = who === 'worker' ? (read.data?.worker ?? null) : null;
  const name = entry?.name ?? worker?.name ?? '';
  const head = (
    <>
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
    </>
  );
  if (entry && asChat(entry)) {
    return (
      <div className={tabCss.tab}>
        <TaskChat overview={q} task={task} entry={entry} head={head} />
      </div>
    );
  }
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        <ScrollArea label={name || 'A task session'}>
          <div className={chat.list}>
            {head}
            {read.isPending && <p className={chat.system}>Reading the task's sessions…</p>}
            {read.isError && <p className={chat.system}>The task's sessions could not be read.</p>}
            {read.data && !entry && !worker && <p className={chat.system}>{who === 'worker' ? 'This task has no worker.' : 'She has no entry on this task.'}</p>}
            {entry && <ResidentSession entry={entry} />}
            {worker && read.data && <WorkerView task={task} worker={worker} residents={read.data.residents} threads={threads} />}
          </div>
        </ScrollArea>
      </div>
    </div>
  );
}

/** Whether her session draws as a conversation: its words his to read, or none yet and his first message may open it. */
const asChat = (e: TaskSessionEntry) => (e.state === 'none' ? boxFor(e) : e.readable && !!e.session_key);

/** Where the server does not let the viewer read her session: only that it exists, or, with none yet, that there is none; no read is asked for. */
function ResidentSession({ entry }: { entry: TaskSessionEntry }) {
  const lock = lockOf(entry);
  if (entry.state === 'none' || !entry.session_key) return <p className={chat.system}>{NONE[entry.writable ? 'writable' : (lock ?? 'closed')]}</p>;
  return <p className={chat.system}>{lock ? LOCKED[lock] : 'This session exists; its words are not shown here.'}</p>;
}

/**
 * Her task session as her main chat is drawn (client#180): the chat's own
 * conversation and send, its outbox showing his message at once, her
 * working line under it and her reply landing in place, a failed send or
 * turn named with the way to run it again, earlier messages paged in as
 * he reads up. Around it the task's own pieces: the back bar and title,
 * the line saying what the box is not, with none yet his first send
 * opening her session (sunna/work#5) once, the key it gave kept, and, made
 * private while open (sunna/work#3), its words dropped and the entry read
 * again. It stays mounted as the entry turns open, so what the box holds
 * and what it said stay with it.
 */
function TaskChat({ overview: q, task, entry, head }: { overview: QueueOverview; task: number; entry: TaskSessionEntry; head: ReactNode }) {
  const queries = useQueryClient();
  const resident = entry.resident_id;
  const open = useCallback(async () => {
    const { key } = await api.householdTaskSessionOpen(task, resident);
    // The task's sessions read again: an entry that had none turns open.
    void queries.invalidateQueries({ queryKey: taskSessions(task) });
    return key;
  }, [queries, task, resident]);
  const onLocked = useCallback(() => void queries.invalidateQueries({ queryKey: taskSessions(task) }), [queries, task]);
  const writable = boxFor(entry);
  const her = entry.name ?? 'her';
  return (
    <Chat
      residentId={resident}
      residentName={her}
      onCite={() => undefined}
      session={{
        key: entry.session_key ?? null,
        slot: sessionSlot(resident, `task/${task}`),
        open,
        onLocked,
        draft: draftKey('work', 'session', `${task}/${resident}`),
        writable,
        head: (
          <>
            {head}
            {entry.state === 'none' && <p className={chat.system}>{NONE.writable}</p>}
          </>
        ),
        foot: (
          <>
            {entry.state === 'closed' && <p className={chat.system}>The task is closed: its sessions read, and take no message.</p>}
            {entry.state === 'open' && !entry.writable && <p className={chat.system}>You can read this session; it takes no message from you.</p>}
          </>
        ),
        aside: <Waiting overview={q} task={task} />,
        empty: entry.state === 'none' ? undefined : 'Nothing said in it yet.',
        placeholder: `Talk with ${her} about #${task}`,
      }}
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
 * The task's worker (client#180, sunna/coder#3): its state and its posts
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
