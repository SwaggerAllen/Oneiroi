import { threadId } from '../shell/copy';
import { SpaceCopy } from './SpaceCopy';
import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router';
import { draftKey } from '../state/drafts';
import { api, RequestFailed, type WorkThreadSummary, type WorkThreads } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { ScrollArea } from '../shell/ScrollArea';
import * as css from '../settings/settings.css';
import { Composer } from './Composer';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { useAction } from '../state/useAction';
import { HOUSE, taskRounds, when, WORK_THREADS } from './keys';
import { threadOf } from './queueText';
import { useQueueSpace } from './queueSpace';
import { HOUSE_SPACE } from './space';
import * as threadCss from './threads.css';
import { TaskThread } from './TaskThread';
import { ThreadView } from './Threads';
import { SessionRows, WorkSession } from './WorkSession';
import * as w from './work.css';
import { useWorkNav, workHref, workPath } from './workRoutes';

/** Whose (client#34, #35): Everyone, Mine and each other member, as the backlog has it; null is everyone. */
export function WhoseFilter({ overview: q, value, onChange }: { overview: QueueOverview; value: string | null; onChange: (who: string | null) => void }) {
  const members = q.members.filter((m) => m.assignee !== q.me);
  return (
    <div className={w.segmented} role="group" aria-label="Whose">
      <button type="button" className={w.segment} aria-pressed={value === null} onClick={() => onChange(null)}>
        Everyone
      </button>
      <button type="button" className={w.segment} aria-pressed={value === q.me} onClick={() => onChange(q.me)}>
        Mine
      </button>
      {members.map((m) => (
        <button key={m.assignee} type="button" className={w.segment} aria-pressed={value === m.assignee} onClick={() => onChange(m.assignee)}>
          {m.name}
        </button>
      ))}
    </div>
  );
}

/**
 * Work's Chat (client#34; seshat#128 to #133): each task's one thread and
 * its work document threads, listed under the task, narrowed by task,
 * project, whose and unread only (the query holds them). A thread opens
 * at `#/work/chat/<its path>`, a task's with its history (client#80), with the house's
 * composer replying in it; its unread marks are Work's own. In a task's
 * thread a person's post starts or joins its round and `@T` mentions reach
 * the task's sessions (seshat/turns#2, #3); the composer offers the
 * mention list (client#62), still points to the step's question form for
 * a decision, and shows the server's note when a mention woke nobody.
 */
export function WorkChat({ overview: q, thread, session = null }: { overview: QueueOverview; thread: string | null; session?: { task: number; who: string } | null }) {
  const [params, setParams] = useSearchParams();
  const nav = useWorkNav();
  const filter = {
    task: Number(params.get('task')) || null,
    project: params.get('project') || null,
    who: params.get('who') || null,
    unread: params.get('unread') === '1',
  };
  const set = (k: string, v: string | null) => {
    const next = new URLSearchParams(params);
    if (v) next.set(k, v);
    else next.delete(k);
    setParams(next, { replace: true });
  };
  const threads = useQuery({ queryKey: [...WORK_THREADS, filter], queryFn: () => api.householdWorkThreads(filter) });
  // The filters go with a thread opened, so its way back keeps them.
  const listParams = new URLSearchParams(params);
  listParams.delete('events');
  const query = listParams.size ? `?${listParams}` : '';
  const open = (path: string) => nav(`${workPath.chat(path)}${query}`);
  if (session) return <WorkSession overview={q} task={session.task} who={session.who} threads={threads.data} onBack={() => nav(`chat${query}`)} />;
  if (thread) return <OpenThread events={params.get('events') === '1'} overview={q} path={thread} data={threads.data} onBack={() => nav(`chat${query}`)} onJump={open} />;
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        <ScrollArea label="Work's threads">
          <div className={css.page} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <h1 className={w.pageTitle}>Chat</h1>
            <WhoseFilter overview={q} value={filter.who} onChange={(v) => set('who', v)} />
            <div className={w.segmented} role="group" aria-label="Filters">
              <select className={w.select} aria-label="Task" value={filter.task ?? ''} onChange={(e) => set('task', e.target.value || null)}>
                <option value="">Task: all</option>
                {q.tasks
                  .filter((t) => !t.archived_at)
                  .map((t) => (
                    <option key={t.number} value={t.number}>
                      #{t.number} {t.title}
                    </option>
                  ))}
              </select>
              <select className={w.select} aria-label="Project" value={filter.project ?? ''} onChange={(e) => set('project', e.target.value || null)}>
                <option value="">Project: all</option>
                {q.projects.map((p) => (
                  <option key={p.slug} value={p.slug}>
                    {p.name}
                  </option>
                ))}
              </select>
              <label className={w.meta}>
                <input type="checkbox" checked={filter.unread} onChange={(e) => set('unread', e.target.checked ? '1' : null)} /> Unread only
              </label>
            </div>
            {threads.isPending && <p className={chat.system}>Reading Work's threads…</p>}
            {threads.isError && <p className={chat.system}>Work's threads could not be read.</p>}
            {threads.data && threads.data.tasks.length === 0 && <p className={chat.system}>No task threads here.</p>}
            {threads.data?.tasks.map((t) => (
              <section key={t.number} className={css.card} aria-label={`Task #${t.number} threads`}>
                <a className={w.taskLink} href={workHref(workPath.task(t.number))}>
                  #{t.number} · {t.title} ›
                </a>
                <ul className={w.docs}>
                  <ThreadRow commit={threads.data?.commit} t={t.thread} onOpen={() => open(t.thread.path)} />
                  {/* Beside the task's thread, its sessions and its worker (client#43). */}
                  <SessionRows task={t.number} onOpen={(who) => nav(`${workPath.session(t.number, who)}${query}`)} />
                  {t.doc_threads.map((th) => (
                    <ThreadRow commit={threads.data?.commit} key={th.path} t={th} onOpen={() => open(th.path)} />
                  ))}
                </ul>
              </section>
            ))}
          </div>
        </ScrollArea>
      </div>
    </div>
  );
}

function ThreadRow({ t, onOpen, commit }: { commit?: string | null; t: WorkThreadSummary; onOpen: () => void }) {
  return (
    <li className={w.docRow}>
      <SpaceCopy space={HOUSE_SPACE} kind="thread" target={t.last_at ? threadId(t.path) : null} pin={commit} />
      <div className={w.docMain}>
        <button type="button" className={css.linkButton} style={{ alignSelf: 'flex-start', textAlign: 'left' }} onClick={onOpen}>
          {t.thread_kind === 'task' ? "The task's thread" : (t.doc ?? t.title)}
        </button>
        <span className={w.meta}>
          {t.replies === 1 ? '1 post' : `${t.replies} posts`}
          {t.last_at ? ` · ${when(t.last_at)}` : ''}
        </span>
      </div>
      {t.unread > 0 && <span className={threadCss.badge}>{t.unread} new</span>}
    </li>
  );
}

function OpenThread({ overview: q, path, data, onBack, onJump, events }: { events: boolean; overview: QueueOverview; path: string; data?: WorkThreads; onBack: () => void; onJump: (thread: string) => void }) {
  const at = threadOf(path, data);
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        <ScrollArea label={at.title}>
          <div className={chat.list}>
            <div className={w.top}>
              <button type="button" className={css.back} onClick={onBack}>
                ‹ Chat
              </button>
              {at.task && (
                <a className={w.taskLink} href={workHref(workPath.task(at.task))}>
                  {at.title} ›
                </a>
              )}
            </div>
            {at.kind === 'task' && at.task ? (
              <TaskThread key={`${q.me}:${path}:${events}`} overview={q} task={at.task} path={path} events={events} onJump={onJump} />
            ) : (
              <ThreadView space={HOUSE_SPACE} path={path} work={{ household: q.household_id }} onJump={onJump} />
            )}
          </div>
        </ScrollArea>
        {at.task && q.me.startsWith('witness:') && <RoundLine task={at.task} thread={path} />}
        <Composer
          label="Reply in the thread"
          wordsLabel="Your reply"
          placeholder={`Reply in “${at.title}”`}
          sendLabel="Reply"
          // The first reply to a task's thread not yet opened opens it (seshat#128); a mention there that woke nobody comes back with the server's note.
          send={(words) => api.householdReply(path, words).then((r) => r.note)}
          keys={[[...HOUSE]]}
          draft={draftKey('work', 'thread', path)}
          mentions={at.task ? { kind: 'task', task: at.task } : undefined}
          aside={at.kind === 'task' && at.task ? <AskWithQuestion task={at.task} /> : undefined}
        />
      </div>
    </div>
  );
}

/**
 * The round running in this thread, a quiet line over the composer, and
 * the witness's stop (seshat/turns#2): the turn already out still runs,
 * and nothing follows it. The witness's alone, as the route is. Read again
 * on the household's notices (a thread written), as Work's Chat is; a
 * round that ends on a quiet pass writes nothing, so the slow poll is its
 * fallback. Stopped already, the refusal only reads the rounds again.
 */
export function RoundLine({ task, thread }: { task: number; thread: string }) {
  const key = taskRounds(task);
  const rounds = useQuery({ queryKey: key, queryFn: () => api.householdTaskRounds(task), refetchInterval: PUSHED_FALLBACK_MS });
  const act = useAction(key);
  const round = rounds.data?.rounds.find((r) => r.thread === thread);
  if (!round) return null;
  const stop = () =>
    void act.run(() =>
      api.householdTaskRoundStop(task, thread).then(
        () => undefined,
        (e: unknown) => {
          if (e instanceof RequestFailed && e.status === 422 && e.error?.kind === 'sunna_task_round_none') return;
          throw e;
        },
      ),
    );
  return (
    <div className={chat.system} style={{ display: 'flex', gap: 12, justifyContent: 'center', padding: '0 16px' }} role="group" aria-label="The round">
      <span>A round is running (pass {round.pass}).</span>
      <button type="button" className={chat.linkButton} onClick={stop} disabled={act.busy}>
        Stop the round
      </button>
      {act.said?.refused && <span role="status">{act.said.text}</span>}
    </div>
  );
}

/**
 * In a task's thread, beside its mentions (seshat/turns#3): a decision is
 * asked with "Ask with a queue question", linking to the question form on
 * the task's step in its open layer (its page), else the task's page.
 */
export function AskWithQuestion({ task }: { task: number }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const page = useQuery({ queryKey: [...QUEUE, 'task', task], queryFn: () => qa.queueTask(task) });
  const step = page.data?.layers.flat().find((a) => a.type !== 'question' && (a.view === 'ready' || a.view === 'active'));
  return (
    <a className={chat.linkButton} href={workHref(step ? workPath.activity(task, step.act_id) : workPath.task(task))}>
      Ask with a queue question
    </a>
  );
}
