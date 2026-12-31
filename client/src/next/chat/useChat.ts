// The conversation's state (P1): the newest page from the query cache,
// so a change notice refreshes it; older pages paged in on demand. What
// is generating (the turn under way, the outbox holding every message the
// witness sends under its own ref until its turn lands, brain#45) lives
// outside the view, in the generations store, kept by the app-wide
// watcher (`live/generations.ts`) whichever workspace is on screen.

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { api, RequestFailed } from '../../api/client';
import type { Message } from '../../api/types';
import { failedFrom, loadOutbox, newRef, remove, settle, settledAway, stuck, update, underWay, type Outgoing } from './outbox';
import { compareCursor, mergeNewest, newestCursor } from './page';
import { useGeneration, useGenerations, type Step, type Stream } from '../state/generations';
import { eventsFor } from '../live/generations';
import { useLive } from '../live/context';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { chatKey, mainSessionKey } from './keys';
import { residentKey } from '../state/keys';

const PAGE = 40;

export type { Step, Stream };

/**
 * A session of hers other than her main chat, drawn by the same chat (a
 * task session, client#43): its key once it has one, the store's slot it
 * is held under, how a first message opens it when it has none yet, and
 * what happens when it is made private while open (sunna/work#3).
 */
export interface ChatSession {
  key: string | null;
  slot: string;
  open?: () => Promise<string>;
  onLocked?: () => void;
}

export function useChat(residentId: string, session?: ChatSession) {
  const queries = useQueryClient();

  const main = useQuery({
    queryKey: mainSessionKey(residentId),
    queryFn: () => api.mainSession(residentId),
    staleTime: Infinity,
    enabled: !session,
  });
  // A session with none yet: the key its first message's open gave, kept
  // so a send that fails after the open goes to it rather than opening another.
  const [opened, setOpened] = useState<string | null>(null);
  const openedRef = useRef<string | null>(null);
  const key = session ? (session.key ?? opened) : (main.data?.key ?? null);
  const slot = session ? session.slot : residentId;

  const newestKey = useMemo(() => chatKey(residentId, key, 'newest'), [residentId, key]);
  const newest = useQuery({
    queryKey: newestKey,
    queryFn: () => api.transcriptPage(residentId, key as string, PAGE),
    enabled: key !== null,
  });

  const [messages, setMessages] = useState<Message[]>([]);
  const [more, setMore] = useState(false);
  const [loadingOlder, setLoadingOlder] = useState(false);
  // What is generating: the store's, kept while this view is away.
  const generation = useGeneration(slot);
  const stream = generation.stream;
  const step = generation.step ?? null;
  const outbox = generation.outbox;
  const setOutbox = useCallback(
    (change: (o: Outgoing[]) => Outgoing[]) => useGenerations.getState().patch(slot, (g) => ({ outbox: change(g.outbox) })),
    [slot],
  );
  const outboxRef = useRef<Outgoing[]>([]);
  useEffect(() => {
    outboxRef.current = outbox;
  }, [outbox]);
  const pagedBack = useRef(false);
  // A jump far back (the navigator) reads a window around its anchor; the
  // newest page stops merging in until the reader returns to the end.
  const [windowed, setWindowed] = useState<{ anchor: string; moreAfter: boolean } | null>(null);

  // The newest page merged in whenever it is read again.
  useEffect(() => {
    if (!newest.data || windowed) return;
    setMessages((loaded) => mergeNewest(loaded, newest.data.messages));
    // Once older pages are in, whether more remain is theirs to say.
    if (!pagedBack.current) setMore(newest.data.more);
    // A turn's messages landing settle its outbox entries.
    const answered = new Set(newest.data.messages.map((m) => m.turn_ref));
    setOutbox((items) => settle(items, answered));
  }, [newest.data, windowed, setOutbox]);

  // Her main chat's key in the store, its outbox read back from this
  // browser, when the watcher has not set it yet (it persists from there).
  // A session opened by its first message already holds that message: it
  // stays, beside what this browser kept.
  useEffect(() => {
    if (!key || useGenerations.getState().by[slot]?.key === key) return;
    useGenerations.getState().patch(slot, (g) => {
      const kept = loadOutbox(key).filter((i) => !g.outbox.some((o) => o.ref === i.ref));
      return { key, outbox: g.key === null ? [...g.outbox, ...kept] : loadOutbox(key) };
    });
  }, [slot, key]);

  // A session other than her main chat is not the watcher's: joined here,
  // for as long as it is on screen, into its own slot. Made private while
  // open (sunna/work#3), its words leave at once: the loaded messages
  // here, the cached reads reset, not removed, so the open read asks again
  // and the server refuses it.
  const live = useLive();
  const isSession = !!session;
  const onLocked = session?.onLocked;
  const lockedRef = useRef(onLocked);
  const openSession = session?.open;
  const openRef = useRef(openSession);
  useEffect(() => {
    lockedRef.current = onLocked;
    openRef.current = openSession;
  }, [onLocked, openSession]);
  useEffect(() => {
    if (!isSession || !live || !key) return undefined;
    const locked = () => {
      setMessages([]);
      setMore(false);
      void queries.resetQueries({ queryKey: chatKey(residentId, key) });
      lockedRef.current?.();
    };
    return live.session(residentId, key, { ...eventsFor(residentId, key, queries, { slot, presence: false }), locked });
  }, [isSession, live, residentId, key, slot, queries]);

  const refreshNewest = useCallback(() => queries.invalidateQueries({ queryKey: newestKey }), [queries, newestKey]);

  const send = useCallback(
    async (text: string, ref = newRef(), domain?: string | null) => {
      const open = openRef.current;
      if (!text.trim() || (!key && !open)) return;
      const now = Date.now();
      // Sent again, it keeps the domain it was first sent in.
      const held = outboxRef.current.find((i) => i.ref === ref);
      const named = held ? held.domain : domain;
      setOutbox((o) =>
        o.some((i) => i.ref === ref)
          ? update(o, ref, { state: 'sending', triedAt: now })
          : [...o, { ref, text, state: 'sending', attempts: 0, sentAt: now, since: now, triedAt: now, ...(domain === undefined ? {} : { domain }) }],
      );
      try {
        // With none yet, his first message opens it (sunna/work#5), once.
        let to = key ?? openedRef.current;
        if (!to && open) {
          to = await open();
          openedRef.current = to;
          setOpened(to);
        }
        const taken = await api.submit(residentId, to as string, text, ref, named);
        if (taken.state === 'queued') setOutbox((o) => update(o, ref, { state: 'queued' }));
        if (taken.state === 'running') setOutbox((o) => update(o, ref, { state: 'running' }));
        // Taken before, here or by a process a restart ended: held as
        // queued, and the stuck check sends it again past the timeout.
        if (taken.state === 'duplicate') setOutbox((o) => update(o, ref, { state: 'queued' }));
      } catch (e) {
        setOutbox((o) => update(o, ref, { state: 'unsent', error: (e as Error).message, attempts: (o.find((i) => i.ref === ref)?.attempts ?? 0) + 1 }));
      }
    },
    [residentId, key, setOutbox],
  );

  // Every half minute, a message stuck past the server's turn timeout is
  // sent again under its own ref (see `stuck`).
  useEffect(() => {
    if (!key) return;
    const tick = setInterval(() => {
      for (const item of stuck(outboxRef.current)) void send(item.text, item.ref);
    }, 30_000);
    return () => clearInterval(tick);
  }, [key, send]);

  const discard = useCallback((ref: string) => setOutbox((o) => remove(o, ref)), [setOutbox]);

  // The conversation's current domain (kumbukumbu#72), as the newest page
  // reads it, and a turn renamed after the fact.
  const domainNow = newest.data?.session.domain ?? null;
  const tagTurn = useCallback(
    async (turnRef: string, domain: string | null) => {
      if (!key) return;
      await api.tagDomain(residentId, key, turnRef, domain);
      await refreshNewest();
    },
    [residentId, key, refreshNewest],
  );

  // The turns that failed and are not yet settled (brain#54, #88), read on
  // arrival and again on the conversation's change notice (a failure
  // recorded or settled, here or in the bell, is a conversation event),
  // with the slow fallback for a dropped socket: a failure broadcast
  // while the page was away still marks its message, one settled in the
  // bell leaves the chat (brain#143), and a scheduled turn's failure (a
  // check-in, with no message of his waiting) shows as a line of its own.
  const failuresKey = useMemo(() => residentKey(residentId, 'capture-failures'), [residentId]);
  const failures = useQuery({ queryKey: failuresKey, queryFn: () => api.captureFailures(residentId), enabled: !!key, refetchInterval: PUSHED_FALLBACK_MS });
  useEffect(() => {
    if (failures.data) setOutbox((o) => settledAway(failedFrom(o, failures.data), failures.data));
  }, [failures.data, setOutbox]);
  const unanswered = (failures.data ?? []).filter(
    (f) => f.session_key === key && !outbox.some((i) => i.ref === f.turn_ref || i.into === f.turn_ref) && !messages.some((m) => m.turn_ref === f.turn_ref && m.role === 'assistant'),
  );
  // One failure, two views (brain#143): the chat's line and the bell's
  // entry act on the one record, so either act settles both. What the
  // server answered is said beside the line, a refusal in its words (run
  // again already, or dismissed); the list reads again on the notice
  // that settling it sends, and the bell is pushed its own. An answer
  // that it was settled already means this list missed that notice (a
  // dropped socket), so it is read again then, once.
  const [failureSaid, setFailureSaid] = useState<Record<string, string>>({});
  const say = useCallback((turnRef: string, words: string) => setFailureSaid((s) => ({ ...s, [turnRef]: words })), []);
  const stale = useCallback(() => void queries.invalidateQueries({ queryKey: failuresKey }), [queries, failuresKey]);
  const dismissFailure = useCallback(
    async (turnRef: string) => {
      if (!key) return;
      try {
        const answer = await api.resolveFailure(residentId, key, turnRef, 'dismissed from the chat');
        if (answer?.already) {
          say(turnRef, answer.already === 'retried' ? 'Already run again.' : 'Already dismissed.');
          stale();
        }
        setOutbox((o) => o.filter((i) => i.ref !== turnRef && i.into !== turnRef));
      } catch (e) {
        say(turnRef, (e as Error).message);
      }
    },
    [residentId, key, say, stale, setOutbox],
  );
  // Run it again, as what it was (brain#89); once, whichever view asks:
  // the turn arrives on the channel.
  const retryFailure = useCallback(
    async (turnRef: string) => {
      try {
        const { started } = await api.retryFailure(residentId, turnRef);
        say(turnRef, `Started: ${started}.`);
        setOutbox((o) => o.filter((i) => i.ref !== turnRef && i.into !== turnRef));
      } catch (e) {
        say(turnRef, (e as Error).message);
        if (e instanceof RequestFailed && e.status === 409) stale();
      }
    },
    [residentId, say, stale, setOutbox],
  );

  const stop = useCallback(async () => {
    if (key) await api.stopTurn(residentId, key).catch(() => undefined);
  }, [residentId, key]);

  const loadOlder = useCallback(async () => {
    if (!key || loadingOlder || !more) return;
    const oldest = messages.find((m) => m.cursor)?.cursor;
    if (!oldest) return;
    setLoadingOlder(true);
    pagedBack.current = true;
    try {
      const page = await api.transcriptPage(residentId, key, PAGE, oldest);
      setMessages((loaded) => {
        const known = new Set(loaded.map((m) => m.cursor));
        return [...page.messages.filter((m) => !known.has(m.cursor)), ...loaded];
      });
      setMore(page.more);
    } finally {
      setLoadingOlder(false);
    }
  }, [residentId, key, loadingOlder, more, messages]);

  // Reading on past a jump's window (kumbukumbu#96): the next page after
  // its last message; when none remain, the window meets the newest and
  // the chat is live again.
  const [loadingNewer, setLoadingNewer] = useState(false);
  const loadNewer = useCallback(async () => {
    if (!key || !windowed?.moreAfter || loadingNewer) return;
    const last = [...messages].reverse().find((m) => m.cursor)?.cursor;
    if (!last) return;
    setLoadingNewer(true);
    try {
      const page = await api.transcriptAfter(residentId, key, last, PAGE);
      setMessages((loaded) => {
        const known = new Set(loaded.map((m) => m.cursor));
        return [...loaded, ...page.messages.filter((m) => !known.has(m.cursor))];
      });
      if (page.more) setWindowed((w) => (w ? { ...w, moreAfter: true } : w));
      else {
        pagedBack.current = false;
        setWindowed(null);
      }
    } finally {
      setLoadingNewer(false);
    }
  }, [residentId, key, windowed, loadingNewer, messages]);

  const jumpTo = useCallback(
    async (anchor: string) => {
      if (!key) return;
      const page = await api.transcriptAround(residentId, key, anchor, PAGE);
      pagedBack.current = true;
      setMessages(page.messages);
      setMore(page.more_before);
      setWindowed({ anchor: page.anchor ?? anchor, moreAfter: page.more_after });
    },
    [residentId, key],
  );

  const toNewest = useCallback(() => {
    pagedBack.current = false;
    setWindowed(null);
    if (newest.data) {
      setMessages(newest.data.messages);
      setMore(newest.data.more);
    }
  }, [newest.data]);

  const working = outbox.some((i) => underWay.includes(i.state)) || stream !== null;
  const pending = outbox.filter((i) => !messages.some((m) => m.turn_ref === i.ref || (i.into && m.turn_ref === i.into)));

  return {
    key,
    ready: newest.isSuccess,
    readFailed: newest.isError,
    step,
    messages,
    more,
    loadingOlder,
    loadOlder,
    loadingNewer,
    loadNewer,
    stream,
    pending,
    working,
    send,
    discard,
    domainNow,
    tagTurn,
    unanswered,
    dismissFailure,
    retryFailure,
    failureSaid,
    stop,
    jumpTo,
    toNewest,
    windowed,
    newestCursor: newestCursor(messages),
    compareCursor,
  };
}
