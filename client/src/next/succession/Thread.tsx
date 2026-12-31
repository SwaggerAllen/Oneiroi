import { threadId } from '../shell/copy';
import { SpaceCopy } from '../house/SpaceCopy';
import { draftKey } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { Preparation, Seat, StepEntry, Succession, ThreadRead, ThreadStep } from '../../api/types';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { Markdown, UseCitations } from '../chat/Markdown';
import { Composer } from '../house/Composer';
import { useWorkspaceLive } from '../house/space';
import { useStuckToBottom } from '../house/stuck';
import { Said } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { ScrollArea } from '../shell/ScrollArea';
import { meKey } from '../state/keys';
import { useSubject } from '../state/resident';
import { Chip, PageHead, Row, WhoReads } from './common';
import { hasNoThread, isMine, NO_THREAD, stepName, threadOf, when } from './logic';
import * as css from './succession.css';
import { successionKey, useGo, usePartyName, useThread, useWorkspace } from './hooks';

// A step's Chat tab (client#18, #20; canvas A1p4G9HEKioB7Md2LBtrfr,
// Chat and ChatTurn): the step's thread read as the house's threads
// read, its events a quiet line each and its words as messages, and the
// house's composer under it with Send to. The thread is the succession's
// own, never posted to the house: read by her, her panel and you.

const WHERE: Record<ThreadStep, string> = {
  judges: 'the judges',
  pool: 'the pool',
  questions: 'the questions',
  c0: 'C0',
  screening: 'screening',
  results: 'the results',
  evidence: 'her nomination',
  farewell: 'the farewell',
  outcome: 'the outcome',
};

/**
 * A step's Chat tab (client#23): its thread; for judging and the
 * encounter, which keep none, the server's why. Deliberation's Chat is
 * its own Thread tab and never comes here.
 */
export function StepChat({ step }: { step: string; s?: Succession }) {
  const thread = threadOf(step);
  if (!thread) return <NoThread step={step} why={null} />;
  if (NO_THREAD.includes(thread)) return <Silent step={step} thread={thread} />;
  return <ThreadChat step={thread as ThreadStep} />;
}

/** Judging's or the encounter's Chat, reached by its path though the bar greys it: the server's why. */
function Silent({ step, thread }: { step: string; thread: ThreadRead }) {
  const q = useThread(thread);
  return <NoThread step={step} why={hasNoThread(q.data) ? q.data.why : q.isPending ? null : 'This step has no thread.'} />;
}

/** A step with no thread (client#23): says so, in the server's words when it gave them, with the way to the step's own page. */
function NoThread({ step, why }: { step: string; why: string | null }) {
  const go = useGo();
  return (
    <ScrollArea label="Chat">
      <div className={css.page}>
        <PageHead title="Chat" kicker={stepName(step)} />
        <p className={css.aboutText}>{why ?? 'This step has no thread of its own.'}</p>
        <button type="button" className={settingsCss.linkButton} onClick={() => go(step === 'deliberation' ? 'deliberation/thread' : step)}>
          {step === 'deliberation' ? 'The room’s thread ›' : `${stepName(step) ?? 'The step'} ›`}
        </button>
      </div>
    </ScrollArea>
  );
}

function ThreadChat({ step }: { step: ThreadStep }) {
  const { id } = useSubject();
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const thread = useThread(step);
  const ws = useWorkspace();
  // Pushed on its workspace's channel too, while one is open (brain#145);
  // her own channel's step notice reads it again in any case.
  const workspaceId = ws.data?.workspace_id ?? null;
  useWorkspaceLive({ kind: 'succession', residentId: id, workspaceId });
  const { scroll, list } = useStuckToBottom();
  const answer = thread.data;
  const view = hasNoThread(answer) ? undefined : answer;
  const entries = view?.entries ?? [];
  const turn = view?.round?.turn ?? null;
  const open = view ? view.open !== false : false;
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        {view?.path && (
          <div>
            <SpaceCopy header space={{ kind: 'succession', residentId: id, workspaceId }} kind="thread" target={threadId(view.path)} pin={view.commit} />
          </div>
        )}
        {view?.readers && (
          <div className={css.readers}>
            <WhoReads readers={view.readers} />
          </div>
        )}
        <ScrollArea label="The thread" scrollRef={scroll}>
          <div ref={list} className={chat.list}>
            {thread.isPending && <p className={chat.system}>Reading the thread…</p>}
            {thread.isError && <p className={chat.system}>The thread could not be read.</p>}
            {hasNoThread(answer) && <p className={chat.system}>{answer.why}</p>}
            {view && entries.length === 0 && <p className={chat.system}>Nothing here yet.</p>}
            {entries.map((e) => (
              <Entry key={e.seq} e={e} me={me.data?.account_id} />
            ))}
            {turn && (
              <p className={chat.system} aria-live="polite">
                {turn.name}'s turn, since {when(turn.since)}
              </p>
            )}
          </div>
        </ScrollArea>
        {view && open && (
          <Composer
            label={`Send in ${WHERE[step]}`}
            wordsLabel="Your message"
            sendLabel="Send"
            placeholder={(to) => (to ? `To ${to.name}, in ${WHERE[step]}` : `Say something in ${WHERE[step]}`)}
            recipients={view.recipients ?? []}
            send={(words, to) => api.successionMessage(id, step, words, to).then(() => undefined)}
            keys={[successionKey(id, 'thread', step), successionKey(id, 'workspace')]}
            draft={draftKey(id, 'succession-thread', step)}
          />
        )}
        {view && !open && <p className={chat.system} style={{ padding: '8px 16px 12px' }}>This thread is closed: it takes no more messages.</p>}
      </div>
    </div>
  );
}

/** One entry of a step's thread, as the house's thread shows its posts. */
function Entry({ e, me }: { e: StepEntry; me: string | undefined }) {
  const mine = !!e.party && isMine(e.party, me);
  const who = mine ? 'You' : (e.by ?? 'Someone');
  const at = when(e.at);
  const citations = e.party?.startsWith('resident:') && <UseCitations citations={e.use_citations} />;
  switch (e.kind) {
    case 'event':
      return <p className={chat.system}>{`${e.text} · ${at}`}</p>;
    case 'skip':
      return <p className={chat.system}>{`${who} passed · ${at}`}</p>;
    case 'turn':
      // A turn given to one (an old private one says only that it was given).
      return (
        <div>
          <p className={chat.system}>{`${who} gave ${e.to ?? 'someone'} a turn${e.text ? `: ${e.text}` : ''} · ${at}`}</p>
          {e.text && citations}
        </div>
      );
    default:
      return mine ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4, alignItems: 'flex-end' }}>
          <span className={chat.meta}>
            <span>{at}</span>
            <span>You</span>
          </span>
          <div className={chat.mine}>{e.text.trim()}</div>
          {citations}
        </div>
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
          <span className={chat.meta}>
            <span>{who}</span>
            <span>{at}</span>
          </span>
          <div className={chat.prose}>
            <Markdown text={e.text.trim()} onCite={() => undefined} />
            {citations}
          </div>
        </div>
      );
  }
}

/**
 * Her set's close or her freeze, seat by seat (janus#48, #52): each
 * judge's mark on the version now, her waivers, and your own mark.
 */
export function Gate({ action, p }: { action: 'questions' | 'c0'; p: Preparation | undefined }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const seats: Seat[] = (action === 'questions' ? p?.question_seats : (p?.freeze_judges as Seat[] | undefined)) ?? [];
  const version = action === 'questions' ? p?.questions_version : p?.c0_version;
  const closed = action === 'questions' ? p?.questions_done_at : p?.c0_frozen_at;
  const mine = seats.find((s) => isMine(s.party, who.me));
  const ready = seats.filter((s) => s.ready).length;
  const mark = (yes: boolean) =>
    void act.run(() => api.successionReady(id, yes, action).then(() => (yes ? `Ready, on version ${version ?? ''}.` : 'Marked not yet.')), successionKey(id));
  if (closed) return null;
  return (
    <section className={settingsCss.cardWitness} aria-label={action === 'questions' ? 'Her set’s close' : 'Her freeze'}>
      <Row
        left={<strong>{action === 'questions' ? `Her set · version ${version ?? 0}` : `C0 · version ${version ?? 0}`}</strong>}
        right={<Chip kind={ready === seats.length && seats.length > 0 ? 'ok' : 'now'}>{`${ready} of ${seats.length} ready`}</Chip>}
      />
      <p className={settingsCss.note}>
        {action === 'questions'
          ? `Her set closes when every judge is ready on it as it stands, or ${name} waives one; the close is hers, once she has opened it to you.`
          : `Her freeze waits on her set closed and every judge ready on C0 as it stands, the day's shape included, or her waiver; it is hers.`}
      </p>
      {seats.map((s) => (
        <div key={s.party} className={css.seat}>
          <span>{isMine(s.party, who.me) ? 'You' : who.name(s.party)}</span>
          <Chip kind={s.ready ? 'ok' : s.state === 'invited' ? 'wait' : 'muted'}>
            {s.state === 'invited' ? 'invited, not answered' : s.waived ? 'waived' : s.mark === true ? 'ready' : s.mark === false ? 'not yet' : 'no mark'}
          </Chip>
        </div>
      ))}
      {mine && mine.state === 'in' && (
        <div className={settingsCss.row}>
          <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => mark(true)}>
            Ready on version {version ?? 0}
          </button>
          <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => mark(false)}>
            Not yet
          </button>
        </div>
      )}
      <Said said={act.said} />
    </section>
  );
}
