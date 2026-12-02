import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Fragment, useEffect, useLayoutEffect, useRef, useState, type RefObject } from 'react';
import { api, RequestFailed, type HouseDoc, type HousePost, type HouseRoundThread, type HouseThreadSummary, type HouseWorking } from '../../api/client';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { Markdown } from '../chat/Markdown';
import { ScrollArea } from '../shell/ScrollArea';
import { BEATS, HOUSE, WORKING, when } from './keys';
import { HOUSE_SPACE, shelfKey, spaceApi, spaceRoot, threadKeyIn, useWorkspaceLive, type Space } from './space';
import * as css from './threads.css';
import { useHouseLive } from './workRoutes';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { meKey, unreadKey } from '../state/keys';

/**
 * The house's Chat (screen:next-house; the witness, 2026-11-16: "more like
 * the chat ui"): its threads as the conversation's messages are, oldest at
 * the top and the newest by the composer, each opening in place to its
 * trunk and every reply. The composer stays at the bottom: a title and
 * words start a thread; with one open, the words alone reply in it. Your
 * posts keep the household's rules (seshat#68, #69). It opens at the
 * bottom, the newest, and stays there while you are there; a resident
 * answering a thread shows under it as "<her> is thinking…" (seshat#90).
 * Threads come last updated last (seshat#97), so a reply brings its
 * thread down to the composer; an open thread's header stays at the top
 * while it scrolls, and it opens at its first unread post. The mentions
 * line sits above the list, always in view.
 *
 * `space` (seshat#118): a succession's workspace mounts the same screen
 * over its own threads (its posts, C0's copies' talk); the house's
 * machinery, rounds, ballots, mentions, who is thinking and the unread
 * marks, is the house's alone and shows there only.
 */
export function Threads({ space = HOUSE_SPACE }: { space?: Space } = {}) {
  const house = space.kind === 'house';
  const reads = spaceApi(space);
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const shelf = useInfiniteQuery({
    queryKey: shelfKey(space),
    queryFn: ({ pageParam }) => reads.shelf(pageParam),
    initialPageParam: 0,
    getNextPageParam: (last) => last.next ?? undefined,
  });
  // Live on the household's channel (seshat#109), or the succession's
  // workspace's (brain#145): a thread written reads the shelf, the open
  // thread and the unread counts again; nothing polls them.
  useHouseLive(house ? shelf.data?.pages[0]?.household_id : null);
  useWorkspaceLive(space);
  const working = useWorking(house);
  // Unread by thread (seshat#96, #97): a count on each card, and a line
  // for any thread the list has not loaded yet (the witness, 2026-11-20:
  // "I've got 2 messages in the household that are unread and I can't
  // seem to find them").
  const unread = useQuery({ queryKey: unreadKey(), queryFn: api.unread, enabled: house }).data?.house?.threads ?? {};
  // Who is in each thread's rounds (the witness, 2026-11-20: "an indicator
  // of who's still opted in to a thread"); nothing under the beats.
  const rounds = useQuery({ queryKey: BEATS, queryFn: api.householdBeats, refetchInterval: PUSHED_FALLBACK_MS, enabled: house }).data?.round_threads ?? [];
  const [open, setOpen] = useState<string | null>(null);
  const { scroll, list } = useStuckToBottom();
  // The shelf comes newest first; the conversation reads down to now.
  const threads = (shelf.data?.pages ?? []).flatMap((p) => p.threads).reverse();

  const unloaded = Object.entries(unread).filter(([path, n]) => n > 0 && !threads.some((t) => t.path === path)).reduce((sum, [, n]) => sum + n, 0);
  const elsewhere = working.filter((w) => w.thread === null || !threads.some((t) => t.path === w.thread));

  const opened = threads.find((t) => t.path === open) ?? null;
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        {house && <MentionsLine />}
        <ScrollArea label="Threads" scrollRef={scroll}>
          <div ref={list} className={chat.list}>
            {unloaded > 0 && (
              <p className={chat.system}>
                {unloaded === 1 ? '1 unread post is' : `${unloaded} unread posts are`} in {shelf.hasNextPage ? 'earlier threads, not loaded yet' : 'threads not listed here'}.
              </p>
            )}
            {shelf.hasNextPage && (
              <button type="button" className={chat.linkButton} style={{ alignSelf: 'center' }} onClick={() => void shelf.fetchNextPage()}>
                Earlier threads
              </button>
            )}
            {shelf.isPending && <p className={chat.system}>{house ? 'Reading the house…' : 'Reading the workspace…'}</p>}
            {shelf.isError && <p className={chat.system}>{house ? 'The house could not be read.' : 'The workspace could not be read.'}</p>}
            {shelf.data && threads.length === 0 && <p className={chat.system}>No threads yet. Start one below.</p>}
            {threads.map((t) => (
              <ThreadCard
                key={t.path}
                t={t}
                open={open === t.path}
                accountId={me.data?.account_id}
                unread={unread[t.path] ?? 0}
                rounds={rounds.find((r) => r.thread === t.path)}
                working={working.filter((w) => w.thread === t.path)}
                onToggle={() => setOpen(open === t.path ? null : t.path)}
                space={space}
              />
            ))}
            {elsewhere.length > 0 && <Thinking working={elsewhere} />}
          </div>
        </ScrollArea>
        <Composer opened={opened} onPosted={setOpen} onClose={() => setOpen(null)} space={space} />
      </div>
    </div>
  );
}

/**
 * Who in the house is working now (seshat#90), read every few seconds;
 * when one finishes, the house is read again so her answer shows.
 */
function useWorking(house: boolean): HouseWorking[] {
  const queries = useQueryClient();
  // Polled on purpose: who is mid-turn is process state, not an event in
  // the log, so no notice announces it. The house's alone.
  const q = useQuery({ queryKey: WORKING, queryFn: api.householdWorking, refetchInterval: 5_000, enabled: house });
  const working = q.data?.working ?? EMPTY;
  const before = useRef<HouseWorking[]>([]);
  useEffect(() => {
    const done = before.current.filter((b) => !working.some((w) => w.resident_id === b.resident_id && w.thread === b.thread));
    before.current = working;
    if (done.length > 0) void queries.invalidateQueries({ queryKey: [...HOUSE] });
  }, [working, queries]);
  return working;
}

const EMPTY: HouseWorking[] = [];

/** "Lily is thinking…", one line for each resident at work there. */
function Thinking({ working }: { working: HouseWorking[] }) {
  return (
    <p className={chat.system} aria-live="polite" style={{ textAlign: 'left' }}>
      {working.map((w) => `${w.name ?? 'A resident'} is thinking…`).join(' ')}
    </p>
  );
}

/**
 * The list opens at its bottom and stays there while the reader is
 * there: whatever grows it (a thread read in, the mentions line, a
 * resident starting to think) keeps the newest in view. Scrolled up, it
 * is left where the reader put it.
 */
function useStuckToBottom(): { scroll: RefObject<HTMLDivElement | null>; list: RefObject<HTMLDivElement | null> } {
  const scroll = useRef<HTMLDivElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const stuck = useRef(true);
  useEffect(() => {
    const el = scroll.current;
    const inner = list.current;
    if (!el || !inner) return;
    const onScroll = () => {
      stuck.current = el.scrollHeight - el.scrollTop - el.clientHeight < 48;
    };
    el.addEventListener('scroll', onScroll, { passive: true });
    el.scrollTop = el.scrollHeight;
    if (typeof ResizeObserver === 'undefined') return () => el.removeEventListener('scroll', onScroll);
    const observer = new ResizeObserver(() => {
      if (stuck.current) el.scrollTop = el.scrollHeight;
    });
    observer.observe(inner);
    return () => {
      observer.disconnect();
      el.removeEventListener('scroll', onScroll);
    };
  }, []);
  return { scroll, list };
}

function ThreadCard({
  t,
  open,
  accountId,
  unread,
  rounds,
  working,
  onToggle,
  space,
}: {
  t: HouseThreadSummary;
  open: boolean;
  accountId?: string;
  unread: number;
  rounds?: HouseRoundThread;
  working: HouseWorking[];
  onToggle: () => void;
  space: Space;
}) {
  const ballot = t.ballot ? (t.ballot.closed_at ? `ballot #${t.ballot.number} ${t.ballot.passed ? 'carried' : 'failed'}` : `ballot #${t.ballot.number} open`) : null;
  return (
    <div className={chat.hers} data-live={open || undefined}>
      <div className={css.head} data-open={open || undefined}>
        <button type="button" className={css.toggle} onClick={onToggle} aria-expanded={open}>
          <span className={chat.meta}>
            <span>{t.by}</span>
            <span>{when(t.last_reply_at ?? t.posted_at)}</span>
            <span>{t.replies === 1 ? '1 reply' : `${t.replies} replies`}</span>
            {ballot && <span>{ballot}</span>}
            {unread > 0 && <span className={css.badge}>{unread} new</span>}
          </span>
          <span style={{ fontWeight: 600, fontSize: 16 }}>
            {open ? '▾ ' : '▸ '}
            {t.title}
          </span>
          {rounds && <InRounds rounds={rounds} />}
        </button>
        {open && (
          <button type="button" className={css.close} onClick={onToggle} aria-label={`Close “${t.title}”`}>
            Close ✕
          </button>
        )}
      </div>
      {open && <Opened path={t.path} accountId={accountId} space={space} />}
      {working.length > 0 && <Thinking working={working} />}
      {open && space.kind === 'house' && <MuteThread path={t.path} />}
    </div>
  );
}

/** Who takes turns in a thread's rounds, and who opted out of them. */
function InRounds({ rounds }: { rounds: HouseRoundThread }) {
  const inside = rounds.opted_in ?? [];
  return (
    <span className={chat.meta} aria-label="Who is in this thread's rounds">
      <span>{inside.length > 0 ? `in: ${inside.join(', ')}` : 'nobody in its rounds'}</span>
      {rounds.opted_out.length > 0 && <span>out: {rounds.opted_out.join(', ')}</span>}
      {rounds.stopped && <span>rounds stopped</span>}
    </span>
  );
}

/**
 * One thread of a space read whole, as the Chat opens it in place
 * (seshat#119): a succession's step thread mounts it over its workspace,
 * pushed on its channel. Writing in it is the mounting screen's.
 */
export function ThreadView({ space, path }: { space: Space; path: string }) {
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  useWorkspaceLive(space);
  return <Opened path={path} accountId={me.data?.account_id} space={space} />;
}

/** One thread, in place: its trunk, each reply as a message, a ballot's vote. */
function Opened({ path, accountId, space }: { path: string; accountId?: string; space: Space }) {
  const doc = useQuery({ queryKey: threadKeyIn(space, path), queryFn: () => spaceApi(space).read(path) });
  // A succession's step thread opens at its first entry: before it, nothing is there.
  if (doc.isError)
    return <p className={chat.system}>{doc.error instanceof RequestFailed && doc.error.status === 404 ? 'Nothing here yet.' : 'The thread could not be read.'}</p>;
  if (!doc.data) return <p className={chat.system}>Reading the thread…</p>;
  return <Body doc={doc.data} path={path} accountId={accountId} house={space.kind === 'house'} />;
}

type Unread = Awaited<ReturnType<typeof api.unread>>;

/** Later than a mark, by the clock, not the string: the two carry different precisions. */
const after = (at: unknown, mark: string | null) => mark !== null && typeof at === 'string' && Date.parse(at) > Date.parse(mark);

function Body({ doc, path, accountId, house }: { doc: HouseDoc; path: string; accountId?: string; house: boolean }) {
  // Where this thread was read up to, as it opened (seshat#97): taken
  // once, before opening marks it read. Null when nothing in it is unread.
  const queries = useQueryClient();
  const [since] = useState(() => {
    const house = queries.getQueryData<Unread>(unreadKey())?.house;
    return house?.threads[path] ? (house.seen?.[path] ?? null) : null;
  });
  const mine = (p: HousePost) => p.meta.by_kind === 'witness' && p.meta.by_id === accountId;
  const replies = doc.replies ?? [];
  // The first unread: the trunk when the whole thread is new, else the
  // first reply by someone else after the mark.
  const fresh = since === null ? null : after(doc.trunk?.meta.posted_at, since) ? 'trunk' : (replies.find((r) => !mine(r) && after(r.meta.at, since))?.path ?? null);
  // Opened: at the first unread, or the newest when nothing is unread;
  // as replies arrive after that, the newest.
  const end = useRef<HTMLDivElement>(null);
  const start = useRef<HTMLDivElement>(null);
  const opened = useRef(false);
  const count = replies.length;
  useEffect(() => {
    if (!opened.current && fresh !== null) start.current?.scrollIntoView?.({ block: 'start' });
    else end.current?.scrollIntoView?.({ block: 'end' });
    opened.current = true;
  }, [count, fresh]);
  // Open is read (gaia#58, seshat#96): up to its newest post, on every device.
  // The newest by the clock, not the string: "…00.5Z" sorts before
  // "…00Z", and a mark set short of a reply left it unread for good.
  const newest = [doc.trunk?.meta.posted_at, ...(doc.replies ?? []).map((r) => r.meta.at)]
    .filter((x): x is string => typeof x === 'string' && !Number.isNaN(Date.parse(x)))
    .reduce<string | undefined>((a, b) => (a === undefined || Date.parse(b) > Date.parse(a) ? b : a), undefined);
  useEffect(() => {
    // The unread marks are the house's (gaia#58); a succession's thread keeps none.
    if (house && typeof newest === 'string')
      void api
        .markRead('house', newest, path)
        .then(() => queries.invalidateQueries({ queryKey: unreadKey() }))
        .catch(() => undefined);
  }, [house, newest, path, queries]);
  const b = doc.ballot;
  const posted = doc.doc ?? null;
  const drafts = replies.filter((r) => r.meta.draft === 'changed');
  const latest = drafts[drafts.length - 1];
  // A reply on a document post says when it answers an earlier draft (seshat#83).
  const earlier = (r: HousePost) => !!posted?.commit && !!r.meta.doc_commit && r.meta.doc_commit !== posted.commit;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      {fresh === 'trunk' && <New at={start} />}
      {doc.trunk && <Words body={doc.trunk.body} />}
      {posted && <PostedDoc doc={posted} />}
      {latest && (
        <button
          type="button"
          className={chat.linkButton}
          style={{ alignSelf: 'flex-start' }}
          onClick={() => document.getElementById(anchor(latest.path))?.scrollIntoView?.({ block: 'start' })}
        >
          Skip to the latest draft's discussion
        </button>
      )}
      {b && (
        <p className={chat.system}>
          Ballot #{b.number}: {b.closed_at ? `${b.passed ? 'carried' : 'failed'} ${when(b.closed_at)}` : `open until ${when(b.closes_at)}`} · {b.yes} yes, {b.no} no of {b.members}
        </p>
      )}
      {house && b && !b.closed_at && <Vote path={path} />}
      {replies.map((r) => (
        <Fragment key={r.path}>
          {fresh === r.path && <New at={start} />}
          {r.meta.draft === 'changed' ? (
            <p id={anchor(r.path)} className={chat.system}>
              {r.body.trim()}
            </p>
          ) : mine(r) ? (
            <div className={chat.mine}>
              {r.body.trim()}
            </div>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <span className={chat.meta}>
                <span>{r.meta.by}</span>
                <span>{when(r.meta.at)}</span>
                {after(r.meta.at, since) && <span className={css.pill}>new</span>}
                {r.meta.vote && <span>votes {r.meta.vote}</span>}
                {r.meta.in_reply_to && <span>answering #{r.meta.in_reply_to}</span>}
                {earlier(r) && <span>on an earlier draft</span>}
              </span>
              <Words body={r.body} />
            </div>
          )}
        </Fragment>
      ))}
      <div ref={end} />
    </div>
  );
}

/** Where the unread begins; scrolled to with room for the sticky header above it. */
function New({ at }: { at: RefObject<HTMLDivElement | null> }) {
  return (
    <div ref={at} className={css.fresh} style={{ scrollMarginTop: 72 }} role="separator" aria-label="Unread from here">
      New
    </div>
  );
}

const MENTIONS = [...HOUSE, 'mentions'];

/**
 * Your mentions (seshat#86): a post naming you (@your name, or @all)
 * pushes to your devices unless you muted the house or that thread.
 */
function MentionsLine() {
  const queries = useQueryClient();
  const mentions = useQuery({ queryKey: MENTIONS, queryFn: api.householdMentions });
  const mute = useMutation({
    mutationFn: (muted: boolean) => api.householdMute(null, muted),
    onSuccess: (m) => queries.setQueryData(MENTIONS, m),
  });
  if (!mentions.data) return null;
  const muted = mentions.data.house;
  return (
    <div className={css.bar}>
      <span title="A post naming you (@your name, or @all) pushes to your devices.">{muted ? 'Mentions of you are muted.' : 'Mentions of you (@name, @all) notify you.'}</span>
      <button type="button" className={chat.linkButton} disabled={mute.isPending} onClick={() => mute.mutate(!muted)}>
        {muted ? 'Hear them' : 'Mute them'}
      </button>
    </div>
  );
}

function MuteThread({ path }: { path: string }) {
  const queries = useQueryClient();
  const mentions = useQuery({ queryKey: MENTIONS, queryFn: api.householdMentions });
  const mute = useMutation({
    mutationFn: (muted: boolean) => api.householdMute(path, muted),
    onSuccess: (m) => queries.setQueryData(MENTIONS, m),
  });
  if (!mentions.data) return null;
  const own = mentions.data.threads[path];
  const muted = own ?? mentions.data.house;
  return (
    <button type="button" className={chat.linkButton} style={{ alignSelf: 'flex-start' }} disabled={mute.isPending} onClick={() => mute.mutate(!muted)}>
      {muted ? 'Hear mentions in this thread' : 'Mute mentions in this thread'}
    </button>
  );
}

/** The document a document post is on, at its latest draft (seshat#83). */
function PostedDoc({ doc }: { doc: NonNullable<HouseDoc['doc']> }) {
  const [open, setOpen] = useState(true);
  if (!doc.present) return <p className={chat.system}>{doc.path} is no longer in the house.</p>;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, borderLeft: '2px solid currentColor', paddingLeft: 12 }}>
      <button type="button" className={chat.linkButton} style={{ alignSelf: 'flex-start' }} onClick={() => setOpen(!open)} aria-expanded={open}>
        {open ? '▾' : '▸'} {doc.path}
        {doc.commit ? `, draft ${doc.commit.slice(0, 12)}` : ''}
      </button>
      {open && <Words body={doc.content} />}
    </div>
  );
}

const anchor = (path: string) => `draft-${path.replace(/[^a-z0-9]+/gi, '-')}`;

function Words({ body }: { body: string }) {
  return (
    <div className={chat.prose}>
      <Markdown text={body.trim()} onCite={() => undefined} />
    </div>
  );
}

function Vote({ path }: { path: string }) {
  const queries = useQueryClient();
  const vote = useMutation({
    mutationFn: (v: 'yes' | 'no') => api.householdVote(path, v, ''),
    onSuccess: () => queries.invalidateQueries({ queryKey: [...HOUSE] }),
  });
  return (
    <div style={{ display: 'flex', gap: 16, alignItems: 'center' }}>
      <span className={chat.meta}>Your vote</span>
      <button type="button" className={chat.linkButton} disabled={vote.isPending} onClick={() => vote.mutate('yes')}>
        Yes
      </button>
      <button type="button" className={chat.linkButton} disabled={vote.isPending} onClick={() => vote.mutate('no')}>
        No
      </button>
      {vote.isSuccess && <span className={chat.meta}>voted {vote.variables}</span>}
      {vote.error && <span className={chat.meta}>{vote.error.message}</span>}
    </div>
  );
}

/**
 * The composer, fixed at the bottom as the chat's is: placeholders say
 * what each field is. No thread open: a title and words post a new one.
 * One open: its title is gone, and the words reply in it.
 */
function Composer({ opened, onPosted, onClose, space }: { opened: HouseThreadSummary | null; onPosted: (path: string) => void; onClose: () => void; space: Space }) {
  const queries = useQueryClient();
  const [title, setTitle] = useState('');
  const [words, setWords] = useState('');
  const writes = spaceApi(space);
  const send = useMutation({
    mutationFn: () =>
      opened ? writes.reply(opened.path, words.trim()).then(() => opened.path) : writes.post({ title: title.trim(), content: words.trim() }).then((p) => p.path),
    onSuccess: (path) => {
      setTitle('');
      setWords('');
      onPosted(path);
      void queries.invalidateQueries({ queryKey: [...spaceRoot(space)] });
    },
  });
  const ready = words.trim() !== '' && (opened !== null || title.trim() !== '');
  // The box grows with what is written, up to its max height, then scrolls, as the chat's does.
  const box = useRef<HTMLTextAreaElement>(null);
  useLayoutEffect(() => {
    const el = box.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${el.scrollHeight + (el.offsetHeight - el.clientHeight)}px`;
  }, [words]);
  return (
    <>
      {(send.error || opened) && (
        <div className={chat.system} style={{ display: 'flex', gap: 12, justifyContent: 'center', padding: '0 16px' }}>
          {send.error ? <span>{send.error.message}</span> : null}
          {opened && (
            <button type="button" className={chat.linkButton} onClick={onClose}>
              Close “{opened.title}” for a new thread
            </button>
          )}
        </div>
      )}
      <form
        className={chat.composer}
        aria-label={opened ? 'Reply in the thread' : 'Start a thread'}
        onSubmit={(e) => {
          e.preventDefault();
          if (ready) send.mutate();
        }}
      >
        <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 6 }}>
          {!opened && (
            <input className={chat.input} style={{ minHeight: 40, padding: '9px 14px' }} value={title} maxLength={120} onChange={(e) => setTitle(e.target.value)} placeholder="A new thread's title" aria-label="A new thread's title" />
          )}
          <textarea
            ref={box}
            className={chat.input}
            rows={1}
            value={words}
            onChange={(e) => setWords(e.target.value)}
            placeholder={opened ? `Reply in “${opened.title}”` : space.kind === 'house' ? 'Its first words, for the whole house' : 'Its first words, for her roster'}
            aria-label={opened ? 'Your reply' : "The thread's first words"}
          />
        </div>
        <button type="submit" className={chat.sendButton} aria-label={opened ? 'Reply' : 'Post the thread'} disabled={!ready || send.isPending}>
          <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden>
            <path d="M5 12h13M13 6l6 6-6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
          </svg>
        </button>
      </form>
    </>
  );
}
