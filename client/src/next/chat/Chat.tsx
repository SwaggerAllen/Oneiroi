import { CopyCitation } from '../shell/CopyCitation';
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';
import { useQuery } from '@tanstack/react-query';
import { api, whyFailed } from '../../api/client';
import { MailThreadCard } from '../inbox/Mail';
import { mailThreads, wokeFor } from '../inbox/mailThreads';
import { residentsKey } from '../state/keys';
import { useSubject } from '../state/resident';
import type { Message } from '../../api/types';
import { toolSummary } from './page';
import { ScrollArea, type Edges } from '../shell/ScrollArea';
import { elapsed, useNow, usePresence } from '../shell/presence';
import type { Citation } from './cite';
import * as css from './chat.css';
import { Markdown, UseCitations } from './Markdown';
import { FirstDay } from './FirstDay';
import { Navigator } from './Navigator';
import { creditRefusal, failureRef, failureWords } from './outbox';
import { TurnTools } from './TurnTools';
import { ToolCallList, ToolLine } from './ToolCall';
import { callNumbers } from './toolCalls';
import { Reacts } from './Reacts';
import { useReacts } from './useReacts';
import { useChat, type ChatSession } from './useChat';
import { DomainChip } from './DomainChip';
import { declaredDomains, domainBreaks } from './domains';
import { mailKey } from '../inbox/keys';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { soulKey } from '../soul/keys';
import { composerRefusal, useRuntime } from '../shell/runner';
import { draftKey, useDraft } from '../state/drafts';
import { CitePlus } from '../shell/picker/CitePlus';

const READ_KEY = 'oneiroi.next.read.';

function readMark(key: string): string | null {
  try {
    return localStorage.getItem(READ_KEY + key);
  } catch {
    return null;
  }
}

function saveReadMark(key: string, cursor: string) {
  try {
    localStorage.setItem(READ_KEY + key, cursor);
  } catch {
    // nothing kept: the unread rule just starts over next visit
  }
}

function hhmm(iso: string): string {
  const d = new Date(iso);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

/**
 * A session of hers other than her main chat drawn by this chat (a task
 * session, client#43): the session itself, and the few things its screen
 * has that her main chat does not, or lacks that it has (her first day,
 * the navigator, the domain chip and the server's read mark are her main
 * chat's).
 */
export interface SessionChat extends ChatSession {
  /** Its unsent message's key. */
  draft: string;
  /** Whether it takes a message from the viewer: without, no box. */
  writable: boolean;
  /** Above the conversation, scrolling with it. */
  head?: ReactNode;
  /** Under the conversation. */
  foot?: ReactNode;
  /** Beside the box: what it is, or is not. */
  aside?: ReactNode;
  /** Said when nothing has been said in it yet. */
  empty?: string;
  placeholder?: string;
}

export function Chat({
  residentId,
  residentName,
  onCite,
  jump: searchJump,
  session,
}: {
  residentId: string;
  residentName: string;
  onCite: (c: Citation) => void;
  /** A turn to open at, from search: taken when it is this conversation's. */
  jump?: { session: string; turn: string } | null;
  /** Another of her sessions, drawn here; without, her main chat. */
  session?: SessionChat;
}) {
  const chat = useChat(residentId, session);
  // Work draws the same conversation under Work's subject. The turn
  // still belongs to its resident, whose slug Boot has already read.
  const residents = useQuery({ queryKey: residentsKey(), queryFn: api.residents, enabled: !!session });
  const subject = useSubject();
  const scopeReason = !session ? undefined : residents.isPending ? 'Reading residents…' : residents.isError ? "Couldn't read residents — " + whyFailed(residents.error) : undefined;
  const slug = session ? residents.data?.find(r => r.id === residentId)?.slug ?? '' : subject.slug;
  const reacts = useReacts(residentId, chat.key);
  const presence = usePresence();
  const scroller = useRef<HTMLDivElement>(null);
  const [atBottom, setAtBottom] = useState(true);
  const [atTop, setAtTop] = useState(false);
  const [readMarkAt, setReadMarkAt] = useState<string | null>(null);
  const [opened, setOpened] = useState(false);
  // The unsent message outlives the tab and the subject (client#31): kept by her id.
  const [draft, setDraft] = useDraft(session ? session.draft : draftKey(residentId, 'chat'));
  const heightBefore = useRef<number | null>(null);
  const [placeAt, setPlaceAt] = useState<string | null>(null);
  const jumpTarget = useRef<string | null>(null);
  // A failed turn whose calls are open under its row (kumbukumbu#258).
  const [failedCalls, setFailedCalls] = useState<string | null>(null);
  // Each tool line's number among its turn's tool lines: the call it opens.
  const numbers = useMemo(() => callNumbers(chat.messages), [chat.messages]);

  // Where the reader left off, read once the session is known: the
  // divider stays there for this visit. What has been seen moves on as
  // the reader does (the witness, 2026-11-17: "N new" ran tens behind,
  // since the count read the mark the visit opened with and never the
  // one scrolling saved).
  const [seenAt, setSeenAt] = useState<string | null>(null);
  useEffect(() => {
    if (!chat.key) return;
    const mark = readMark(chat.key);
    setReadMarkAt(mark);
    setSeenAt(mark);
  }, [chat.key]);

  const after = useCallback(
    // A thread reply is unread in its thread alone (kumbukumbu#146).
    (m: Message, mark: string | null) => m.role === 'assistant' && !m.thread && m.cursor !== undefined && mark !== null && chat.compareCursor(m.cursor, mark) > 0,
    [chat],
  );
  const firstUnread = chat.messages.findIndex((m) => after(m, readMarkAt));
  const unreadCount = chat.messages.filter((m) => after(m, seenAt)).length;

  // Seen: any message whose top has been on screen, scrolled past or in
  // view, not only the bottom reached. Kept for the next visit too.
  const markSeen = useCallback(
    (cursor: string | null | undefined) => {
      if (!cursor || !chat.key) return;
      setSeenAt((seen) => {
        if (seen !== null && chat.compareCursor(cursor, seen) <= 0) return seen;
        saveReadMark(chat.key as string, cursor);
        // The server's mark too (gaia#58): the workspace counts agree on every device. Those count her main chat.
        const m = chat.messages.find((x) => x.cursor === cursor);
        if (m?.sent_at && !session) void api.markRead(residentId, m.sent_at).catch(() => undefined);
        return cursor;
      });
    },
    [chat, residentId, session],
  );

  // Opening: land on the first unread message, or at the bottom.
  useLayoutEffect(() => {
    if (opened || !chat.ready || !scroller.current) return;
    const target = firstUnread >= 0 ? scroller.current.querySelector('[data-unread-rule]') : null;
    if (target) target.scrollIntoView({ block: 'center' });
    else scroller.current.scrollTop = scroller.current.scrollHeight;
    setOpened(true);
  }, [opened, chat.ready, firstUnread]);

  // At the bottom: what is there has been read, and new words follow.
  useEffect(() => {
    if (!atBottom || !opened) return;
    markSeen(chat.newestCursor);
  }, [atBottom, opened, chat.newestCursor, markSeen]);

  // Scrolling: the last message whose top is above the view's bottom.
  useEffect(() => {
    const el = scroller.current;
    if (!el || !opened) return;
    const onScroll = () => {
      const bottom = el.getBoundingClientRect().bottom;
      const seen = [...el.querySelectorAll<HTMLElement>('[data-cursor]')].filter((n) => n.getBoundingClientRect().top < bottom).pop();
      markSeen(seen?.dataset.cursor);
    };
    onScroll();
    el.addEventListener('scroll', onScroll, { passive: true });
    return () => el.removeEventListener('scroll', onScroll);
  }, [opened, chat.messages.length, markSeen]);

  useLayoutEffect(() => {
    const el = scroller.current;
    if (!el || !opened) return;
    if (heightBefore.current !== null) {
      // Older messages went in above: keep the reader's place.
      el.scrollTop += el.scrollHeight - heightBefore.current;
      heightBefore.current = null;
    } else if (atBottom) {
      el.scrollTop = el.scrollHeight;
    }
  }, [chat.messages, chat.stream, chat.pending.length, opened, atBottom]);

  // Reaching the top pages back.
  useEffect(() => {
    if (!atTop || !opened || !chat.more || chat.loadingOlder) return;
    heightBefore.current = scroller.current?.scrollHeight ?? null;
    void chat.loadOlder();
  }, [atTop, opened, chat]);

  // Reaching the bottom of a jump's window reads on (kumbukumbu#96).
  useEffect(() => {
    if (!atBottom || !opened || !chat.windowed?.moreAfter || chat.loadingNewer) return;
    void chat.loadNewer();
  }, [atBottom, opened, chat]);

  // The reader's place for the navigator's ring: the first message at the top.
  useEffect(() => {
    const el = scroller.current;
    if (!el) return;
    const onScroll = () => {
      const top = el.getBoundingClientRect().top;
      const first = [...el.querySelectorAll<HTMLElement>('[data-at]')].find((n) => n.getBoundingClientRect().bottom > top);
      setPlaceAt(first?.dataset.at ?? null);
    };
    onScroll();
    el.addEventListener('scroll', onScroll, { passive: true });
    return () => el.removeEventListener('scroll', onScroll);
  }, [chat.messages.length]);

  // After a jump, bring the anchor into view.
  useLayoutEffect(() => {
    const anchor = jumpTarget.current;
    if (!anchor || !scroller.current) return;
    // The window's own anchor first (a jump by time names no turn), then the turn.
    const at = chat.windowed?.anchor;
    const node =
      (at ? scroller.current.querySelector(`[data-cursor="${CSS.escape(at)}"]`) : null) ??
      scroller.current.querySelector(`[data-turn="${CSS.escape(anchor)}"]`);
    if (node) {
      node.scrollIntoView({ block: 'center' });
      jumpTarget.current = null;
    }
  }, [chat.messages, chat.windowed]);

  const jumpTo = (anchor: string) => {
    jumpTarget.current = anchor;
    setAtBottom(false);
    // A place this conversation does not hold (a bookmark made in another
    // session) stays where the reader is rather than failing loudly.
    chat.jumpTo(anchor).catch(() => {
      jumpTarget.current = null;
    });
  };

  const jumpSession = searchJump?.session;
  const jumpTurn = searchJump?.turn;
  useEffect(() => {
    if (jumpTurn && jumpSession && jumpSession === chat.key) jumpTo(jumpTurn);
    // A jump is taken once, when it arrives or the conversation is known.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [jumpSession, jumpTurn, chat.key]);

  const onEdges = useCallback((e: Edges) => {
    setAtBottom(!e.bottom);
    setAtTop(!e.top);
  }, []);

  const jump = () => {
    const el = scroller.current;
    if (!el) return;
    if (chat.windowed) {
      chat.toNewest();
      setAtBottom(true);
      return;
    }
    // To the first message not yet seen, below where the reader is; else the bottom.
    const next = chat.messages.find((m) => after(m, seenAt))?.cursor;
    const target = next ? el.querySelector(`[data-cursor="${CSS.escape(next)}"]`) : null;
    if (target && unreadCount > 0) target.scrollIntoView({ block: 'start', behavior: 'smooth' });
    else el.scrollTo({ top: el.scrollHeight, behavior: 'smooth' });
  };

  const openCite = onCite;

  const touch = useTouch();

  // The domain picked for the next message (kumbukumbu#72): undefined
  // carries the conversation's current one.
  const [picked, setPicked] = useState<string | null | undefined>(undefined);
  const breaks = useMemo(() => domainBreaks(chat.messages), [chat.messages]);
  // Only the domains the agreement declares (kumbukumbu#90): a dropdown, never free text.
  const agreement = useQuery({ queryKey: soulKey(residentId, 'agreement'), queryFn: () => api.agreement(residentId) });
  const known = useMemo(() => declaredDomains(agreement.data?.domains, chat.domainNow), [agreement.data, chat.domainNow]);

  // Her runner away and her witness chose not to accept meanwhile (brain#158): the composer says so and sends nothing.
  const runtime = useRuntime(residentId);
  const refusal = composerRefusal(runtime.data, residentName);

  const submit = () => {
    const text = draft.trim();
    if (!text || refusal) return;
    setDraft('');
    void chat.send(text, undefined, picked);
    setPicked(undefined);
    setAtBottom(true);
  };

  // On a keyboard, Enter sends and Shift+Enter breaks the line. On a
  // touch screen Enter is the only way to break a line, so it does that,
  // and the arrow sends.
  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing && !touch) {
      e.preventDefault();
      submit();
    }
  };

  // The box grows with what is written, up to its max height, then scrolls.
  const box = useRef<HTMLTextAreaElement>(null);
  useLayoutEffect(() => {
    const el = box.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${el.scrollHeight + (el.offsetHeight - el.clientHeight)}px`;
  }, [draft]);

  const now = useNow(chat.stream !== null);
  // Her presence is her main chat's; another session's step is its own.
  const at: { state: string; detail?: string; since?: number } = session ? (chat.step ?? { state: 'idle' }) : presence;
  const stepLabel = at.state === 'tool' ? `TOOL · ${at.detail ?? ''}` : at.state === 'thinking' ? 'THINKING' : 'WRITING';
  const answering = chat.stream !== null && chat.pending.some((p) => p.ref === chat.stream?.turnRef);
  const streamView = chat.stream && (
    <div className={css.hers} data-live="true" aria-live="polite">
      <div className={css.step}>
        <span>{stepLabel}</span>
        <span>{at.since !== undefined ? elapsed(now - at.since) : ''}</span>
      </div>
    </div>
  );

  return (
    <div className={css.column}>
      <div style={{ flex: 1, minHeight: 0, minWidth: 0, display: 'flex' }}>
      <ScrollArea scrollRef={scroller} onEdges={onEdges} label={`Conversation with ${residentName}`}>
        <div className={css.list}>
          {session?.head}
          {chat.more && <div className={css.older}>{chat.loadingOlder ? 'Reading back…' : '·'}</div>}
          {!chat.more && !session && <FirstDay residentId={residentId} residentName={residentName} />}
          {/* A refusal shows no words: the server's answer is all there is to say. */}
          {session && chat.readFailed && <p className={css.system}>Its words could not be read here.</p>}
          {session?.empty && chat.ready && chat.messages.length === 0 && chat.pending.length === 0 && <p className={css.system}>{session.empty}</p>}
          {chat.messages.map((m, i) => (
            <MessageView
              key={m.cursor ?? `${m.turn_ref}-${i}`}
              m={m}
              slug={slug}
              scopeReason={scopeReason}
              unreadRule={i === firstUnread}
              domainRule={breaks.has(i) ? (breaks.get(i) ?? 'common room') : null}
              onCite={openCite}
              residentId={residentId}
              callNumber={numbers.get(i)}
              reacts={
                chat.key && (m.role === 'user' || m.role === 'assistant') ? (
                  <Reacts
                    residentId={residentId}
                    sessionKey={chat.key}
                    turnRef={m.turn_ref}
                    residentName={residentName}
                    canReact={m.role === 'assistant'}
                    reacts={(reacts.get(m.turn_ref) ?? []).filter((r) => (m.role === 'assistant' ? r.by === 'witness' : r.by === 'resident'))}
                    extra={
                      m.role === 'assistant' ? (
                        <TurnTools residentId={residentId} sessionKey={chat.key} turnRef={m.turn_ref} residentName={residentName} domain={m.domain?.slug ?? null} onRetag={chat.tagTurn} />
                      ) : undefined
                    }
                  />
                ) : null
              }
            />
          ))}
          {/* The working line sits under the message it answers (the
              witness, 2026-11-17); a wake's, after the list. Her words are
              not streamed into it (2026-11-21): the reply lands whole. */}
          {chat.stream && !answering && streamView}
          {chat.windowed?.moreAfter && (
            <div className={css.older}>
              {chat.loadingNewer ? 'Reading on…' : (
                <button type="button" className={css.linkButton} onClick={() => void chat.loadNewer()}>
                  Read on
                </button>
              )}
            </div>
          )}
          {chat.unanswered.map((f) => (
            <div key={`failed-${f.turn_ref}`} className={css.failedTurn} role="status">
              <span>
                {residentName} couldn't answer · {new Date(f.failed_at).toLocaleString([], { weekday: 'short', hour: 'numeric', minute: '2-digit' })}
              </span>
              <span className={css.failedReason}>
                {creditRefusal(f.reason) ? 'OpenRouter is out of credits. ' : ''}
                {failureWords(f.reason)}
              </span>
              <span style={{ display: 'flex', gap: 12 }}>
                {creditRefusal(f.reason) && (
                  <a className={css.linkButton} href="https://openrouter.ai/settings/credits" target="_blank" rel="noreferrer">
                    Add credits
                  </a>
                )}
                <button type="button" className={css.linkButton} onClick={() => void chat.retryFailure(f.turn_ref)}>
                  {creditRefusal(f.reason) ? 'Topped up? Run it again' : 'Run it again'}
                </button>
                <button type="button" className={css.linkButton} onClick={() => void chat.dismissFailure(f.turn_ref)}>
                  Dismiss
                </button>
                <button type="button" className={css.linkButton} aria-expanded={failedCalls === f.turn_ref} onClick={() => setFailedCalls(failedCalls === f.turn_ref ? null : f.turn_ref)}>
                  Tool calls
                </button>
              </span>
              {failedCalls === f.turn_ref && <ToolCallList residentId={residentId} turnRef={f.turn_ref} />}
              {chat.failureSaid[f.turn_ref] && <span className={css.failedReason}>{chat.failureSaid[f.turn_ref]}</span>}
            </div>
          ))}
          {chat.pending.map((p) => (
            <Fragment key={p.ref}>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <div className={css.mine} style={{ opacity: p.state === 'sending' || p.state === 'unsent' ? 0.7 : 1 }}>
                {p.text}
              </div>
              {p.state === 'failed' || p.state === 'unsent' ? (
                <div className={css.failed}>
                  {p.state === 'failed' ? (creditRefusal(p.error) ? 'No reply: OpenRouter is out of credits' : p.error ? `No reply: ${failureWords(p.error)}` : 'No reply came') : 'Not sent'}
                  {p.state === 'failed' ? (
                    // A turn that ran and failed is the server's record, the
                    // bell's entry too (brain#143): run again or dismissed
                    // there, once, never sent again under its ref.
                    <>
                      <button type="button" className={css.linkButton} onClick={() => void chat.retryFailure(failureRef(p))}>
                        Run it again
                      </button>
                      <button type="button" className={css.linkButton} onClick={() => void chat.dismissFailure(failureRef(p))}>
                        Dismiss
                      </button>
                      {chat.failureSaid[failureRef(p)] && <span>{chat.failureSaid[failureRef(p)]}</span>}
                    </>
                  ) : (
                    <>
                      <button type="button" className={css.linkButton} onClick={() => void chat.send(p.text, p.ref)}>
                        Send again
                      </button>
                      <button type="button" className={css.linkButton} onClick={() => chat.discard(p.ref)}>
                        Remove
                      </button>
                    </>
                  )}
                </div>
              ) : (
                <div className={css.pendingLine}>
                  {p.state === 'queued' ? 'queued' : p.state === 'sending' ? 'sending' : ''}
                  {(p.state === 'queued' || p.state === 'sending') && (
                    <button type="button" className={css.linkButton} onClick={() => chat.discard(p.ref)} aria-label="Remove this message from the screen">
                      Remove
                    </button>
                  )}
                </div>
              )}
            </div>
            {chat.stream?.turnRef === p.ref && streamView}
            </Fragment>
          ))}
          {session?.foot}
        </div>
      </ScrollArea>
      {!session && <Navigator residentId={residentId} placeAt={placeAt} onJump={jumpTo} />}
      </div>

      {(!atBottom || chat.windowed) && (
        <button type="button" className={css.jump} onClick={jump}>
          {chat.windowed ? '↓ Back to now' : unreadCount > 0 ? `↓ ${unreadCount} new` : '↓'}
        </button>
      )}

      {chat.key && !session && <DomainChip now={chat.domainNow} known={known} picked={picked} onPick={setPicked} />}
      {(!session || session.writable) && refusal && (
        <p className={css.runnerAway} role="status">
          {refusal}
        </p>
      )}
      {(!session || session.writable) && (
      <form
        className={css.composer}
        onSubmit={(e) => {
          e.preventDefault();
          submit();
        }}
      >
        <CitePlus target={box} value={draft} onChange={setDraft} />
        <textarea
          ref={box}
          className={css.input}
          rows={1}
          enterKeyHint={touch ? 'enter' : 'send'}
          value={draft}
          aria-label={`Message ${residentName}`}
          placeholder={chat.working ? `Queue a message for ${residentName}` : (session?.placeholder ?? `Say something to ${residentName}`)}
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={onKey}
        />
        {chat.working && !draft.trim() ? (
          <button type="button" className={css.stopButton} aria-label={`Stop ${residentName}'s turn`} onClick={() => void chat.stop()}>
            <span className={css.stopSquare} />
          </button>
        ) : (
          <button type="submit" className={css.sendButton} aria-label="Send" disabled={!draft.trim() || !!refusal}>
            <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden>
              <path d="M5 12h13M13 6l6 6-6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
          </button>
        )}
      </form>
      )}
      {session?.writable && session.aside && <div className={css.system}>{session.aside}</div>}
    </div>
  );
}

/** A thread's name as her chat says it: its path without the `threads/` folder. */
const threadName = (path: string) => path.replace(/^threads\//, '');
/** A reply's first words, on one line. */
const firstWords = (text: string) => {
  const one = text.replace(/\s+/g, ' ').trim();
  return one.length > 80 ? `${one.slice(0, 80)}…` : one;
};

export function MessageView({
  m,
  slug,
  scopeReason,
  unreadRule,
  domainRule,
  onCite,
  reacts,
  residentId,
  callNumber,
}: {
  m: Message;
  slug?: string;
  scopeReason?: string;
  unreadRule: boolean;
  domainRule: string | null;
  onCite: (c: Citation) => void;
  reacts: ReactNode;
  /** With callNumber, a tool line opens its call (kumbukumbu#258). */
  residentId?: string;
  /** A tool message's number among its turn's tool messages, from 1. */
  callNumber?: number;
}) {
  const unread = unreadRule ? (
    <div className={css.unread} data-unread-rule>
      <span className={css.unreadLabel}>NEW SINCE {hhmm(m.sent_at)}</span>
    </div>
  ) : null;
  // Where the transcript moves into another domain (kumbukumbu#72).
  const rule = (
    <>
      {unread}
      {domainRule && (
        <div className={css.domainRule} data-domain-rule={domainRule}>
          — {domainRule} —
        </div>
      )}
    </>
  );

  const copy = <CopyCitation scope={slug} scopeReason={scopeReason} kind="transcript" target={m.turn_ref && m.session_key ? `${m.session_key}/${m.turn_ref}` : null} />;
  if (m.role === 'user') {
    return (
      <>
        {rule}
        <div className={css.mine} data-turn={m.turn_ref} data-cursor={m.cursor} data-at={m.instant_inferred ? undefined : m.sent_at}>
          {m.content}{copy}
        </div>
        <div style={{ alignSelf: 'flex-end' }}>{reacts}</div>
      </>
    );
  }
  if (m.role === 'assistant' && m.thread) {
    // A reply that is also in a thread (kumbukumbu#146): shown read, one
    // line (its thread and first words), opening in full on a tap.
    return (
      <>
        {rule}
        <div style={{ display: 'flex', gap: 6 }}>
          {copy}
          <details className={css.threadReply} data-turn={m.turn_ref} data-cursor={m.cursor} data-thread={m.thread.thread}>
            <summary className={css.threadReplySummary}>
              ↳ In {threadName(m.thread.thread)}: {firstWords(m.content)}
            </summary>
            <div className={css.hers}>
              <Markdown text={m.content} onCite={onCite} />
              <UseCitations citations={m.use_citations} onCite={onCite} />
              <div className={css.meta}>
                {m.instant_inferred ? 'time unknown' : hhmm(m.sent_at)}
                {reacts}
              </div>
            </div>
          </details>
        </div>
      </>
    );
  }
  if (m.role === 'assistant') {
    return (
      <>
        {rule}
        <div className={css.hers} data-turn={m.turn_ref} data-cursor={m.cursor} data-at={m.instant_inferred ? undefined : m.sent_at}>
          <Markdown text={m.content} onCite={onCite} />
          <UseCitations citations={m.use_citations} onCite={onCite} />
          <div className={css.meta}>
            {m.instant_inferred ? 'time unknown' : hhmm(m.sent_at)}
            {reacts}
          </div>
          {copy}
        </div>
      </>
    );
  }
  if (m.role === 'tool') {
    const { line } = toolSummary(m.content);
    if (residentId && callNumber !== undefined) {
      return <ToolLine residentId={residentId} turnRef={m.turn_ref} number={callNumber} line={line} title={m.content.slice(0, 400)} className={css.tool} />;
    }
    return <div className={css.tool} title={m.content.slice(0, 400)}>↳ {line}</div>;
  }
  const woke = wokeFor(m.content);
  if (woke) return <WokeMail numbers={woke} fallback={m.content} onCite={onCite} />;
  return <div className={css.system}>{m.content.slice(0, 200)}</div>;
}

/**
 * A letter wake in the chat, as its mail thread (the witness, 2026-11-19:
 * grouped as in the mail tab): the same card, each letter saying plainly
 * who it is from, her answer in the thread under it.
 */
function WokeMail({ numbers, fallback, onCite }: { numbers: number[]; fallback: string; onCite: (citation: Citation) => void }) {
  const { id } = useSubject();
  // Other sessions' letters settle their use-citations after the letter's write notice.
  const letters = useQuery({ queryKey: mailKey(id, 'letters'), queryFn: () => api.letters(id), refetchInterval: PUSHED_FALLBACK_MS });
  if (!letters.data) return <div className={css.system}>{fallback.slice(0, 200)}</div>;
  const threads = mailThreads(letters.data).filter((t) => t.letters.some((l) => numbers.includes(l.number)));
  if (threads.length === 0) return <div className={css.system}>{fallback.slice(0, 200)}</div>;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }} aria-label="Letters this wake carried">
      {threads.map((t) => (
        <MailThreadCard key={t.root} thread={t} all={letters.data} classify onCite={onCite} />
      ))}
    </div>
  );
}

/** Whether the main pointer is a finger: a phone or tablet, where Enter must break the line. */
function useTouch(): boolean {
  const query = '(pointer: coarse)';
  const [touch, setTouch] = useState(() => typeof window !== 'undefined' && !!window.matchMedia?.(query).matches);
  useEffect(() => {
    const list = window.matchMedia?.(query);
    if (!list) return;
    const change = () => setTouch(list.matches);
    list.addEventListener('change', change);
    return () => list.removeEventListener('change', change);
  }, []);
  return touch;
}
