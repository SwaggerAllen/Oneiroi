import { CopyCitation } from '../shell/CopyCitation';
import { threadId } from '../shell/copy';
import { SpaceCopy } from './SpaceCopy';
import { draftKey, useDraft } from '../state/drafts';
import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState, type RefObject } from 'react';
import { api, RequestFailed, type HouseDoc, type HousePost, type HouseRoundThread, type HouseThreadSummary, type HouseWorking } from '../../api/client';
import * as chat from '../chat/chat.css';
import * as tabCss from '../chat/chatTab.css';
import { Composer } from './Composer';
import { useStuckToBottom } from './stuck';
import { Markdown, UseCitations } from '../chat/Markdown';
import { ScrollArea } from '../shell/ScrollArea';
import { HOUSE, TURNS, WORKING, when } from './keys';
import { HOUSE_SPACE, shelfKey, spaceApi, spaceRoot, threadKeyIn, useWorkspaceLive, type Space } from './space';
import * as css from './threads.css';
import { useHouseLive } from './workRoutes';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { meKey, unreadKey } from '../state/keys';
import { useAction } from '../state/useAction';
import { PostReacts } from './PostReacts';
import { reactsOn, type PostRef } from './houseReacts';
import { LoadFailed } from '../ui/parts';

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
  const first = shelf.data?.pages[0];
  const closed = first && 'notice' in first ? first : null;
  useHouseLive(house && first ? ('notice' in first ? first.contract.household_id : first.household_id) : null);
  useWorkspaceLive(space);
  const working = useWorking(house);
  // Unread by thread (seshat#96, #97): a count on each card, and a line
  // for any thread the list has not loaded yet (the witness, 2026-11-20:
  // "I've got 2 messages in the household that are unread and I can't
  // seem to find them").
  const unreadRead = useQuery({ queryKey: unreadKey(), queryFn: api.unread, enabled: house });
  const unread = unreadRead.data?.house?.threads ?? {};
  // Who is in each thread's rounds (the witness, 2026-11-20: "an indicator
  // of who's still opted in to a thread"); nothing on the sheet.
  const rounds = useQuery({ queryKey: TURNS, queryFn: api.householdTurns, refetchInterval: PUSHED_FALLBACK_MS, enabled: house }).data?.round_threads ?? [];
  const [open, setOpen] = useState<string | null>(null);
  const { scroll, list } = useStuckToBottom();
  if (closed) return <p className={chat.system}>{closed.notice}</p>;
  // The shelf comes newest first; the conversation reads down to now.
  // A task's threads and its work document threads are Work's (seshat#128, client#34): the server leaves them out, and so does the house here.
  const threads = (shelf.data?.pages ?? [])
    .flatMap((p) => ('notice' in p ? [] : p.threads.map((t) => ({ ...t, commit: p.commit, slug: p.slug }))))
    .filter((t) => !house || !t.thread_kind || t.thread_kind === 'house')
    .reverse();

  const unloaded = Object.entries(unread).filter(([path, n]) => n > 0 && !threads.some((t) => t.path === path)).reduce((sum, [, n]) => sum + n, 0);
  const elsewhere = working.filter((w) => w.thread === null || !threads.some((t) => t.path === w.thread));

  const opened = threads.find((t) => t.path === open) ?? null;
  return (
    <div className={tabCss.tab}>
      <div className={chat.column}>
        {house && <MentionsLine />}
        {/* A read that failed is said, never shown as an empty house or an endless "Reading…"; what was read before stays. */}
        {shelf.isError && shelf.data && (
          <LoadFailed what={house ? 'The house' : 'The workspace'} error={shelf.error} onReload={() => shelf.refetch()} stale className={chat.system} buttonClassName={chat.linkButton} />
        )}
        {unreadRead.isError && (
          <LoadFailed what="Unread counts" error={unreadRead.error} onReload={() => unreadRead.refetch()} stale={!!unreadRead.data} className={chat.system} buttonClassName={chat.linkButton} />
        )}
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
            {shelf.isError && !shelf.data && (
              <LoadFailed what={house ? 'The house' : 'The workspace'} error={shelf.error} onReload={() => shelf.refetch()} className={chat.system} buttonClassName={chat.linkButton} />
            )}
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
        <HouseComposer opened={opened} onPosted={setOpen} onClose={() => setOpen(null)} space={space} />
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
  t: HouseThreadSummary & { slug: string | null; commit?: string | null };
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
        {!open && <CopyCitation scope={space.kind + '/' + (t.slug ?? '')} kind="thread" target={threadId(t.path)} pin={t.commit} />}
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

/**
 * Who takes turns in a thread's rounds, who opted out of them, and who is
 * suspended for failed wakes; a stop for failed wakes reads apart from
 * one for silence (gaia#78, seshat#167).
 */
function InRounds({ rounds }: { rounds: HouseRoundThread }) {
  const inside = rounds.opted_in ?? [];
  const suspended = rounds.suspended ?? [];
  return (
    <span className={chat.meta} aria-label="Who is in this thread's rounds">
      <span>{inside.length > 0 ? `in: ${inside.join(', ')}` : 'nobody in its rounds'}</span>
      {rounds.opted_out.length > 0 && <span>out: {rounds.opted_out.join(', ')}</span>}
      {suspended.length > 0 && <span>suspended: {suspended.join(', ')} (wakes failing)</span>}
      {rounds.stopped && <span>{rounds.stop_reason === 'wakes_failed' ? 'stopped: wakes failing' : 'rounds stopped'}</span>}
    </span>
  );
}

/**
 * One thread of a space read whole, as the Chat opens it in place
 * (seshat#119): a succession's step thread mounts it over its workspace,
 * pushed on its channel. Writing in it is the mounting screen's.
 */
export function ThreadView({ space, path, work, onJump }: { space: Space; path: string; work?: Work; onJump?: (thread: string) => void }) {
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  useWorkspaceLive(space);
  return <Opened path={path} accountId={me.data?.account_id} space={space} work={work} onJump={onJump} />;
}

/** A thread under Work (client#34): its unread marks are Work's, `work:<household>`, apart from the house's. */
export type Work = { household: string };

/** One thread, in place: its trunk, each reply as a message, a ballot's vote. */
function Opened({ path, accountId, space, work, onJump }: { path: string; accountId?: string; space: Space; work?: Work; onJump?: (thread: string) => void }) {
  // The author's session may settle use-citations after the thread's write notice.
  const doc = useQuery({ queryKey: threadKeyIn(space, path), queryFn: () => spaceApi(space).read(path), refetchInterval: PUSHED_FALLBACK_MS });
  // A succession's step thread opens at its first entry: before it, nothing is there.
  if (doc.isError)
    return <p className={chat.system}>{doc.error instanceof RequestFailed && doc.error.status === 404 ? 'Nothing here yet.' : 'The thread could not be read.'}</p>;
  if (!doc.data) return <p className={chat.system}>Reading the thread…</p>;
  return <Body space={space} doc={doc.data} path={path} accountId={accountId} house={space.kind === 'house' && !work} work={work} onJump={onJump} />;
}

type Unread = Awaited<ReturnType<typeof api.unread>>;

/** Later than a mark, by the clock, not the string: the two carry different precisions. */
const after = (at: unknown, mark: string | null) => mark !== null && typeof at === 'string' && Date.parse(at) > Date.parse(mark);

/** Who wrote a reply: the entry's own word (task #50), else its meta's. */
const byKind = (p: HousePost) => p.by_kind ?? p.meta.by_kind;

function Body({ space, doc, path, accountId, house, work, onJump }: { space: Space; doc: HouseDoc; path: string; accountId?: string; house: boolean; work?: Work; onJump?: (thread: string) => void }) {
  // Where this thread was read up to, as it opened (seshat#97): taken
  // once, before opening marks it read. Null when nothing in it is unread.
  const queries = useQueryClient();
  const [since] = useState(() => {
    const u = queries.getQueryData<Unread>(unreadKey());
    // Work's threads keep Work's marks (client#34), the house's the house's.
    const marks = work ? u?.work : u?.house;
    return marks?.threads[path] ? (marks.seen?.[path] ?? null) : null;
  });
  const mine = (p: HousePost) => byKind(p) === 'witness' && p.meta.by_id === accountId;
  // A platform line or a link line is never unread (seshat#130, #131).
  const quiet = (p: HousePost) => byKind(p) === 'platform' || byKind(p) === 'link';
  // Reacts (seshat#160, #161): a post's show under it; a post with an
  // author not you, in a house thread (never a task's or a work
  // document's), takes yours. Whose posts are yours waits on who you are.
  const reactable = house && doc.thread_kind === 'house' && !!accountId;
  const canReact = (p: HousePost) => reactable && !quiet(p) && !!p.meta.by_id && p.meta.by_id !== accountId;
  const reactsUnder = (p: HousePost, post: PostRef) => <PostReacts thread={path} post={post} reacts={reactsOn(doc.reacts, post)} canReact={canReact(p)} />;
  const replyNumber = (r: HousePost) => {
    const n = Number(r.meta.reply);
    return Number.isInteger(n) && n > 0 ? n : null;
  };
  const replies = doc.replies ?? [];
  // The first unread: the trunk when the whole thread is new, else the
  // first reply by someone else after the mark.
  const fresh = since === null ? null : after(doc.trunk?.meta.posted_at, since) ? 'trunk' : (replies.find((r) => !mine(r) && !quiet(r) && after(r.meta.at, since))?.path ?? null);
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
    const subject = work ? `work:${work.household}` : house ? 'house' : null;
    if (subject && typeof newest === 'string')
      void api
        .markRead(subject, newest, path)
        .then(() => queries.invalidateQueries({ queryKey: unreadKey() }))
        .catch(() => undefined);
  }, [house, work, newest, path, queries]);
  const b = doc.ballot;
  const posted = doc.doc ?? null;
  const drafts = replies.filter((r) => r.meta.draft === 'changed');
  const latest = drafts[drafts.length - 1];
  // A reply on a document post says when it answers an earlier draft (seshat#83).
  const earlier = (r: HousePost) => !!posted?.commit && !!r.meta.doc_commit && r.meta.doc_commit !== posted.commit;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div><SpaceCopy header space={space} kind="thread" target={threadId(doc.path)} pin={doc.commit} /></div>
      {fresh === 'trunk' && <New at={start} />}
      {doc.trunk && (
        <>
          <Words body={doc.trunk.body} />
          {byKind(doc.trunk) === 'resident' && <UseCitations citations={doc.trunk.use_citations} />}
        </>
      )}
      {doc.trunk && reactsUnder(doc.trunk, 'trunk')}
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
        <div key={r.path}>
          {space.kind === 'house' && <SpaceCopy space={space} kind="thread" target={replyNumber(r) ? threadId(doc.path) + '/' + replyNumber(r) : null} pin={doc.commit} />}
          {fresh === r.path && <New at={start} />}
          <ThreadReply r={r} mine={mine(r)} fresh={after(r.meta.at, since)} earlier={earlier(r)} onJump={onJump} />
          {byKind(r) !== 'link' && replyNumber(r) !== null && reactsUnder(r, replyNumber(r) as number)}
        </div>
      ))}
      <div ref={end} />
    </div>
  );
}

/** The same words and byline in a whole thread and the task feed. */
export function ThreadReply({ r, mine, fresh, earlier, onJump }: { r: HousePost; mine: boolean; fresh: boolean; earlier?: boolean; onJump?: (thread: string) => void }) {
  if (byKind(r) === 'link') return <LinkLine r={r} onJump={onJump} />;
  if (r.meta.draft === 'changed' || byKind(r) === 'platform') return <p id={anchor(r.path)} className={chat.system}>{r.body.trim()}</p>;
  if (mine) return <div className={chat.mine}>{r.body.trim()}</div>;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
      <span className={chat.meta}>
        <span>{r.meta.by}</span>
        <span>{when(r.meta.at)}</span>
        {fresh && <span className={css.pill}>new</span>}
        {r.meta.vote && <span>votes {r.meta.vote}</span>}
        {r.meta.in_reply_to && <span>answering #{r.meta.in_reply_to}</span>}
        {earlier && <span>on an earlier draft</span>}
      </span>
      <Words body={r.body} />
      {byKind(r) === 'resident' && <UseCitations citations={r.use_citations} />}
    </div>
  );
}

/**
 * A link line (seshat#130): a post in one of the task's work document
 * threads, as one line, its author, document and first words, with a
 * jump to the post; never unread.
 */
function LinkLine({ r, onJump }: { r: HousePost; onJump?: (thread: string) => void }) {
  const link = r.link;
  if (!link) return <p className={chat.system}>{r.body.trim()}</p>;
  return (
    <p className={chat.system} style={{ textAlign: 'left' }} aria-label={`${link.author} in ${link.doc}`}>
      {link.author} in {link.doc}: {link.first_words}{' '}
      {onJump && (
        <button type="button" className={chat.linkButton} onClick={() => onJump(link.thread)}>
          Jump to it ›
        </button>
      )}
    </p>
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
      {open && (
        <>
          <Words body={doc.content} />
          <UseCitations citations={doc.use_citations} />
        </>
      )}
    </div>
  );
}

const anchor = (path: string) => `draft-${path.replace(/[^a-z0-9]+/gi, '-')}`;

export function Words({ body }: { body: string }) {
  return (
    <div className={chat.prose}>
      <Markdown text={body.trim()} onCite={() => undefined} />
    </div>
  );
}

function Vote({ path }: { path: string }) {
  const vote = useAction([...HOUSE]);
  const cast = (v: 'yes' | 'no') => void vote.run(() => api.householdVote(path, v, '').then(() => `voted ${v}`));
  return (
    <div style={{ display: 'flex', gap: 16, alignItems: 'center' }}>
      <span className={chat.meta}>Your vote</span>
      <button type="button" className={chat.linkButton} disabled={vote.busy} onClick={() => cast('yes')}>
        Yes
      </button>
      <button type="button" className={chat.linkButton} disabled={vote.busy} onClick={() => cast('no')}>
        No
      </button>
      {vote.said && <span className={chat.meta}>{vote.said.text}</span>}
    </div>
  );
}

/**
 * The house's use of the one composer (client#18): no thread open, a
 * title and words post a new one; one open, its title is gone and the
 * words reply in it. No Send to: sending to one resident is a
 * succession's alone.
 */
function HouseComposer({ opened, onPosted, onClose, space }: { opened: HouseThreadSummary | null; onPosted: (path: string) => void; onClose: () => void; space: Space }) {
  // Drafts by space and thread (client#31): a reply waits in its thread, a new thread's words and title in the space.
  const where = space.kind === 'house' ? 'house' : space.residentId;
  const [title, setTitle] = useDraft(draftKey(where, 'thread-title'));
  const writes = spaceApi(space);
  // The server's note on a mention that woke nobody is said under the box (client#68).
  const send = (words: string) =>
    (opened
      ? writes.reply(opened.path, words).then((r) => ({ path: opened.path, note: r.note }))
      : writes.post({ title: title.trim(), content: words }).then((p) => ({ path: p.path, note: p.note }))
    ).then(({ path, note }) => {
      setTitle('');
      onPosted(path);
      return note;
    });
  return (
    <Composer
      label={opened ? 'Reply in the thread' : 'Start a thread'}
      wordsLabel={opened ? 'Your reply' : "The thread's first words"}
      placeholder={opened ? `Reply in “${opened.title}”` : space.kind === 'house' ? 'Its first words, for the whole house' : 'Its first words, for her roster'}
      sendLabel={opened ? 'Reply' : 'Post the thread'}
      send={send}
      keys={[[...spaceRoot(space)]]}
      ready={opened !== null || title.trim() !== ''}
      draft={draftKey(where, 'thread', opened?.path ?? 'new')}
      // The house's threads offer the mention list; a succession's, where mentions do nothing, none (client#62).
      mentions={space.kind === 'house' ? { kind: 'house' } : undefined}
      head={
        !opened && (
          <input className={chat.input} style={{ minHeight: 40, padding: '9px 14px' }} value={title} maxLength={120} onChange={(e) => setTitle(e.target.value)} placeholder="A new thread's title" aria-label="A new thread's title" />
        )
      }
      aside={
        opened && (
          <button type="button" className={chat.linkButton} onClick={onClose}>
            Close “{opened.title}” for a new thread
          </button>
        )
      }
    />
  );
}
