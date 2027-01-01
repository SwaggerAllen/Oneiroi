import { CopyCitation } from '../shell/CopyCitation';
import { documentParts, threadId } from '../shell/copy';
import { SpaceCopy } from './SpaceCopy';
import { HOUSE_SPACE } from './space';
import { WithCite } from '../shell/picker/CitePlus';
import { WithMentions } from './mentions/Mentions';
import { draftKey, useDraft } from '../state/drafts';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { api, RequestFailed, whyFailed, type DocThreadKind, type HouseDoc } from '../../api/client';
import type { ApiError, DocumentContext, QueueOverview, ResidentThread, ReviewBinding, ReviewControls as Holds, ReviewHold, QueueAction } from '../../api/types';
import { Markdown, UseCitations } from '../chat/Markdown';
import { DOC_CONTEXT, PUSHED_FALLBACK_MS } from '../live/notices';
import * as css from '../settings/settings.css';
import { HOUSE, thread as houseThreadKey, when } from './keys';
import { actName, lineDiff, sameCommit, isPrCitation, mergeGate, mergeWait, pinOf, placeOf, postKind, returnTargets, roleChoices, unpinned, wantsPr, withMd, workLayers, type Names, type Place } from './queueText';
import { AttachPr, MergeWaiting } from './AttachPr';
import { MergeFact, RangeDiff } from './MergePass';
import * as w from './work.css';
import { useHouseLive, useWorkNav, workHref, workPath } from './workRoutes';
import { WorkBack } from './WorkBack';
import { recordsKey } from '../records/keys';
import { meKey, residentKey } from '../state/keys';
import { useAction } from '../state/useAction';
import { ActionButton, ConfirmButton, Reasons } from './actions';
import { actionOf, firstMissing, NO_ACTIONS, reasonLines } from './actionList';

const QUEUE = [...HOUSE, 'queue'];

/** The context's key: the document's, and the review activity it was read for (client#41), so a bound read is never another's. */
const contextKey = (citation: string | null, review?: string | null) => [...DOC_CONTEXT, citation ? unpinned(citation) : '', ...(review ? [review] : [])];

/** The context read: for the one review activity named, when one is (sunna/queue#3). */
const readContext = (citation: string, review?: string | null) => (review ? api.documentContext(citation, review) : api.documentContext(citation));

/** What the document screen knows around a document (its threads, tasks, the review open for you); read again live. */
function useDocContext(citation: string | null, review?: string | null) {
  return useQuery({
    queryKey: contextKey(citation, review),
    queryFn: () => readContext(citation as string, review),
    enabled: !!citation,
    retry: false,
  });
}

/** A commit as the screen writes it: seven characters, never fewer. */
const short = (sha: string) => sha.slice(0, 7);

/**
 * A review the screen is bound to (client#41): its binding, the revision
 * opened (kept until Reread at head), the one shown (only once the read
 * answered it), the head when the read finds it past, and the reread.
 */
export interface Bound {
  review: string;
  binding: ReviewBinding;
  opened: string | null;
  shown: string | null;
  /** the review's own revision when it is no longer the one opened */
  moved: string | null;
  reread: () => void;
}

/** The house queue's overview, for the task picker and the house's channel; nothing when the caller is in no house. */
function useOverview() {
  return useQuery({ queryKey: QUEUE, queryFn: api.queue, retry: false });
}

/**
 * The one document screen (design/document-threads.md §5, the queue
 * mocks' Review, Record and RecordLoose): reached from Records, from a
 * task's documents and from a review. The document in the voice's serif,
 * its citation at its pin, the task it is part of (or Start a task / Add
 * to task), and a floating bar: its one thread, and a review of it open
 * for you.
 */
export function DocumentScreen({ citation, review = null, onBack }: { citation: string; review?: string | null; onBack: () => void }) {
  const place = placeOf(citation);
  const context = useDocContext(citation, review);
  const queries = useQueryClient();
  const residentId = context.data?.resident_id ?? null;
  // Opened for a review (client#41): that activity's binding alone; a hold means no review here.
  const binding = review ? (context.data?.binding ?? null) : null;
  const bound = !!binding && !binding.hold;
  // The revision opened: the address's commit when it names one (the card's), else the binding's, kept until Reread at head,
  // so nothing retargets the screen by itself. For an unpinned artifact the binding is the head now, which may have moved since the card.
  const [opened, setOpened] = useState<string | null>(null);
  const addressed = pinOf(citation);
  if (bound && binding.revision && opened === null) setOpened(addressed && !sameCommit(addressed, binding.revision) ? addressed : binding.revision);
  const revision = bound ? opened : addressed;
  const pinned = !!revision && (!bound || binding.readable);
  // Read only on its own page (client#184: another repository's pull request, an external page): nothing is read
  // here, and its decision is submitted at the revision opened, the one its activity's decision is checked against.
  const ownPage = bound && !binding.readable && binding.own_page && !!opened;
  // Bound but with nothing to read at a revision: nothing is read, rather than other words shown.
  const unread = bound && !pinned && !ownPage;
  const waits = !!review && !context.data;
  // The same reads, under the same keys, as Records' own views of it; a pinned read under its commit too.
  const at = pinned ? ['at', revision] : [];
  const house = useQuery({
    queryKey: [...houseThreadKey(place?.path ?? ''), ...at],
    queryFn: () => (pinned ? api.householdRead(place?.path ?? '', revision) : api.householdRead(place?.path ?? '')),
    enabled: !!place?.house && !waits && !unread && !ownPage,
    // The author's session may settle use-citations after the document's write notice; a pinned read's head may move.
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const hers = useQuery({
    queryKey: recordsKey(residentId, 'doc', withMd(place?.path ?? ''), 'full', ...at),
    queryFn: () => (pinned ? api.documentRead(residentId as string, withMd(place?.path ?? ''), revision) : api.documentRead(residentId as string, withMd(place?.path ?? ''))),
    enabled: !!place && !place.house && !!residentId && !waits && !unread && !ownPage,
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const read = place?.house ? house : hers;
  const answered = read.data ? (read.data as { commit?: string | null }).commit ?? null : null;
  const head = read.data ? (read.data as { head?: string | null }).head ?? null : null;
  // Said as shown only once the read answered that commit (client#41); a review read on its own page, at the revision opened.
  const shown = pinned && sameCommit(answered, revision) ? revision : ownPage ? opened : null;
  const refused = pinned && !shown && (read.isError || !!read.data);
  const headNow = bound && shown && head && !sameCommit(head, opened) ? head : null;
  const moved = bound && opened && binding.revision && !sameCommit(binding.revision, opened) ? binding.revision : null;
  // Reread at head (client#42): the context again for the same activity, and the words at the revision it now names.
  const reread = () =>
    void queries
      .fetchQuery({ queryKey: contextKey(citation, review), queryFn: () => readContext(citation, review), staleTime: 0 })
      .then((c) => setOpened(c.binding?.revision ?? null))
      .catch(() => undefined);
  const bind: Bound | null = bound && review ? { review, binding, opened, shown, moved, reread } : null;
  const title = (place?.house ? house.data?.title : hers.data?.document.title) ?? place?.path.split('/').pop()?.replace(/\.md$/, '') ?? citation;
  const pin = bound ? opened : pinOf(citation);
  return (
    <div className={w.docScreen}>
      <WorkBack parent="" onPrevious={onBack} />
      <div className={w.citation}>
        {unpinned(citation)}
        {pin ? ` @${short(pin)}` : answered ? ` @${short(answered)}` : ''}
        {place?.house && house.data && (
          <SpaceCopy space={HOUSE_SPACE} header kind="doc" target={house.data.path} pin={pin ? shown : answered} />
        )}
        {place && !place.house && hers.data && (
          <CopyCitation header scope={place.slug} {...documentParts(hers.data.document.path, hers.data.content)} pin={pin ? shown : answered} />
        )}
      </div>
      <DocumentTasks citation={citation} review={review} />
      <h1 className={w.pageTitle}>{title}</h1>
      {!place && !ownPage && <p className={css.refused}>This is not a document citation.</p>}
      {ownPage && binding.unreadable && <p className={css.note}>{binding.unreadable}</p>}
      {(read.isPending && read.fetchStatus !== 'idle') || context.isPending ? <p className={css.note}>Reading…</p> : null}
      {(read.isError || context.isError) && !refused && <p className={css.refused}>This document could not be read.</p>}
      {unread && (
        <p className={css.refused}>
          {binding.unreadable ?? (binding.revision ? 'The screen cannot display it.' : 'The review names no revision to read.')} The revision could not be shown here, so it cannot be approved from this screen.
        </p>
      )}
      {refused && revision && (
        <p className={css.refused}>
          The revision at {short(revision)} could not be shown
          {read.isError ? `: ${whyFailed(read.error)}` : answered ? `: the read answered ${short(answered)} instead` : ': the read named no commit'}.{bound && ' Approval at it stays off.'}
        </p>
      )}
      {headNow && opened && <HeadMoved head={headNow} opened={opened} before={read.data?.content ?? ''} path={place?.path ?? ''} house={!!place?.house} residentId={residentId} onReread={reread} />}
      {read.data && (!pinned || shown) && (
        <div className={w.body}>
          <Markdown text={strip(read.data.content)} onCite={() => undefined} />
          <UseCitations citations={read.data.use_citations} />
        </div>
      )}
      <ThreadBar citation={citation} review={review} bound={bind} />
    </div>
  );
}

/**
 * The head moved past the revision opened (client#41): said, with what
 * changed (the words at the revision opened against the head's) and
 * Reread at head; nothing retargets the screen by itself.
 */
function HeadMoved({ head, opened, before, path, house, residentId, onReread }: { head: string; opened: string; before: string; path: string; house: boolean; residentId: string | null; onReread: () => void }) {
  const [showing, setShowing] = useState(false);
  const now = useQuery({
    queryKey: house ? [...houseThreadKey(path), 'at', head] : recordsKey(residentId, 'doc', withMd(path), 'full', 'at', head),
    queryFn: (): Promise<{ content: string }> => (house ? api.householdRead(path, head) : api.documentRead(residentId as string, withMd(path), head)),
    enabled: showing,
    retry: false,
  });
  return (
    <div className={css.column} role="status">
      <span className={w.meta}>
        Head is now {short(head)}. You opened {short(opened)}.
      </span>
      <div className={css.row}>
        <button type="button" className={css.secondary} aria-expanded={showing} onClick={() => setShowing(!showing)}>
          See what changed
        </button>
        <button type="button" className={css.secondary} onClick={onReread}>
          Reread at head
        </button>
      </div>
      {showing && now.isPending && <p className={css.note}>Reading the head…</p>}
      {showing && now.isError && <p className={css.refused}>The head could not be read: {whyFailed(now.error)}.</p>}
      {showing && now.data && <LineDiff before={strip(before)} after={strip(now.data.content)} />}
    </div>
  );
}

/** The lines the head removed and added, against the revision opened; the rest folded. */
function LineDiff({ before, after }: { before: string; after: string }) {
  const lines = lineDiff(before.split('\n'), after.split('\n')).filter((l) => l.kind !== 'same');
  if (lines.length === 0) return <p className={css.note}>The words are the same at the head.</p>;
  return (
    <pre className={w.meta} aria-label="What changed" style={{ whiteSpace: 'pre-wrap' }}>
      {lines.map((l, i) => (
        <div key={i}>{`${l.kind === 'added' ? '+' : '−'} ${l.text}`}</div>
      ))}
    </pre>
  );
}

/** A document's front matter is the record's bookkeeping, not its words. */
const strip = (text: string) => (text.startsWith('---\n') ? text.replace(/^---\n[\s\S]*?\n---\n?/, '') : text);

/**
 * The task line under a document's citation: "Part of task #9 · title ›"
 * for each task it belongs to; when it belongs to none, Start a task from
 * this, and Add to task (sunna#91).
 */
export function DocumentTasks({ citation, review = null }: { citation: string; review?: string | null }) {
  const context = useDocContext(citation, review);
  const nav = useWorkNav();
  const [adding, setAdding] = useState(false);
  if (!context.data) return null;
  const tasks = context.data.tasks;
  if (tasks.length > 0)
    return (
      <div className={w.chips}>
        {tasks.map((t) => (
          <button key={t.number} type="button" className={w.taskLink} onClick={() => nav(workPath.task(t.number))}>
            Part of task #{t.number} · {t.title}
            {t.status !== 'open' ? ` (${t.status})` : ''} ›
          </button>
        ))}
      </div>
    );
  return (
    <>
      <div className={css.row}>
        <button type="button" className={css.secondary} onClick={() => nav(workPath.newTask(unpinned(citation)))}>
          + Start a task from this
        </button>
        <button type="button" className={css.secondary} aria-expanded={adding} onClick={() => setAdding(!adding)}>
          Add to task {adding ? '▴' : '▾'}
        </button>
      </div>
      {adding && <AddToTask citation={unpinned(citation)} onDone={() => setAdding(false)} />}
    </>
  );
}

/**
 * Add to task: search the open tasks, choose one and the role the
 * document takes there. An empty slot is filled (its activities work on
 * it); anything else is attached as a source (sunna#91).
 */
export function AddToTask({ citation, onDone }: { citation: string; onDone: () => void }) {
  const overview = useOverview();
  const [q, setQ] = useState('');
  const [chosen, setChosen] = useState<number | null>(null);
  const [role, setRole] = useState('');
  const add = useAction(QUEUE);
  const addTo = (task: number, role: string, fills: boolean) =>
    void add.run(() => (fills ? api.queueFillSlot(task, role, citation) : api.queueAttachDocument(task, citation, role)).then(() => onDone()));
  if (overview.isError) return <p className={css.note}>The house queue could not be read: are you in a household?</p>;
  if (!overview.data) return <p className={css.note}>Reading the house queue…</p>;
  const open = overview.data.tasks.filter((t) => t.status === 'open');
  const words = q.trim().toLowerCase();
  const shown = open.filter((t) => !words || `#${t.number} ${t.title} ${t.project}`.toLowerCase().includes(words));
  const task = open.find((t) => t.number === chosen) ?? null;
  const choices = task ? roleChoices(task.documents ?? []) : [];
  const picked = choices.find((c) => c.role === role) ?? choices[0];
  return (
    <div className={w.picker} role="group" aria-label="Add to task">
      <input className={css.input} placeholder="Search the open tasks" aria-label="Search the open tasks" value={q} onChange={(e) => setQ(e.target.value)} />
      {shown.length === 0 && <p className={css.note}>No open task matches.</p>}
      {shown.slice(0, 8).map((t) => (
        <button key={t.number} type="button" className={w.pickRow} aria-pressed={chosen === t.number} onClick={() => (setChosen(t.number), setRole(''))}>
          <span>
            #{t.number} · {t.title}
          </span>
          <span className={w.meta}>
            {t.project}
            {t.template ? ` · ${t.template}` : ''}
          </span>
        </button>
      ))}
      {task && picked && (
        <>
          <label className={css.field}>
            <span>As its</span>
            <select className={css.input} value={picked.role} onChange={(e) => setRole(e.target.value)}>
              {choices.map((c) => (
                <option key={c.role} value={c.role}>
                  {c.label}
                </option>
              ))}
            </select>
          </label>
          {picked.fills && <p className={css.note}>{picked.role} is empty on #{task.number}, so its activities can work on this.</p>}
          <div className={css.row}>
            <button type="button" className={css.primary} disabled={add.busy} onClick={() => addTo(task.number, picked.role, picked.fills)}>
              Add to #{task.number}
            </button>
            <button type="button" className={css.quiet} onClick={onDone}>
              Cancel
            </button>
          </div>
        </>
      )}
      {add.said && <p className={css.refused}>{add.said.text}</p>}
    </div>
  );
}

type Space = 'mine' | 'house';

/** One post of either thread, as the sheet and the bar read it. */
interface Post {
  number?: number | null;
  key: string;
  by: string;
  at: string;
  body: string;
  meta: Record<string, string>;
  useCitations?: string[];
}

function postsOfMine(t: ResidentThread | undefined): Post[] {
  if (!t) return [];
  return [...(t.trunk ? [t.trunk] : []), ...t.replies].map((p, i) => ({ number: p.number, key: `${i}`, by: p.meta.by ?? '', at: p.meta.at ?? p.meta.posted_at ?? '', body: p.body, meta: p.meta, useCitations: p.use_citations }));
}

function postsOfHouse(d: HouseDoc | undefined): Post[] {
  if (!d) return [];
  return [...(d.trunk ? [{ ...d.trunk, path: 'trunk' }] : []), ...(d.replies ?? [])].map((p) => ({ number: p.meta.reply ? Number(p.meta.reply) : null, key: p.path, by: p.meta.by ?? '', at: p.meta.at ?? p.meta.posted_at ?? '', body: p.body, meta: p.meta, useCitations: p.use_citations }));
}

/** The threads a document has, each read whole and kept current by the channels. */
function useThreads(citation: string, readOpenThread = false, review: string | null = null) {
  const context = useDocContext(citation, review);
  const c = context.data;
  const residentId = c?.resident_id ?? null;
  const minePath = c?.mine?.path ?? null;
  const housePath = c?.house?.path ?? null;
  const mine = useQuery({
    queryKey: residentKey(residentId, 'threads', minePath),
    queryFn: () => api.residentThread(residentId as string, minePath as string),
    enabled: !!residentId && !!minePath,
    // Only an open thread needs to refresh its use-citations after the author's session settles.
    refetchInterval: readOpenThread ? PUSHED_FALLBACK_MS : false,
  });
  const house = useQuery({ queryKey: houseThreadKey(housePath ?? ''), queryFn: () => api.householdRead(housePath as string), enabled: !!housePath, refetchInterval: readOpenThread ? PUSHED_FALLBACK_MS : false });
  function control(space: Space, post?: Post) {
    const path = space === 'mine' ? mine.data?.path : house.data?.path;
    if (!path || (space === 'mine' && !post) || (post && !post.number)) return null;
    const target = threadId(path) + (post ? '/' + post.number : '');
    return space === 'mine'
      ? <CopyCitation scope={placeOf(citation)?.slug ?? ''} kind="thread" target={target} />
      : <SpaceCopy space={HOUSE_SPACE} kind="thread" target={target} pin={house.data?.commit} header={!post} />;
  }
  return { control, context: c, mine: postsOfMine(mine.data), house: postsOfHouse(house.data) };
}

/**
 * The floating bar at the document's foot: its thread (how many posts,
 * the last of them; it opens the thread) and, when a review of this
 * document is open for you, the review's controls (seshat#110: the
 * decision posts into the thread).
 */
export function ThreadBar({ citation, review = null, bound = null }: { citation: string; review?: string | null; bound?: Bound | null }) {
  const overview = useOverview();
  useHouseLive(overview.data?.household_id);
  const { context, mine, house, control } = useThreads(citation, false, review);
  // A bound review's decision (client#42) outlives its controls: decided, the context holds it and the controls go.
  const decision = useReviewDecision(citation, review);
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const [open, setOpen] = useState(false);
  if (!context) return null;
  const place = placeOf(citation);
  // Hers first: the dyad's thread is the one her chat carries; the house's when it is the house's document.
  const posts = place?.house ? house : mine.length > 0 || !context.house ? mine : house;
  const last = posts[posts.length - 1];
  const both = !!context.house && !place?.house;
  return (
    <div className={w.floatBar}>
      {control(posts === house ? 'house' : 'mine')}
      <button type="button" className={w.threadRow} onClick={() => setOpen(true)} aria-label="Open the thread">
        <span className={w.threadCount}>Thread · {posts.length}</span>
        <span className={w.threadLast}>{last ? `${postKind(last.meta, me.data?.account_id) === 'mine' ? 'you' : last.by || 'someone'}: ${last.body.trim().split('\n')[0]}` : place?.house ? 'No thread yet · Start one' : 'No thread yet · Start one with her'}</span>
        {both && <span className={w.meta}>also in the house</span>}
        <span aria-hidden>›</span>
      </button>
      {review && context.binding?.hold ? (
        <NoReviewHere binding={context.binding} hold={context.binding.hold} />
      ) : (
        context.review && <ReviewControls context={context} overview={overview.data} bound={bound} decision={decision} />
      )}
      {review && decision.phase.at !== 'idle' && <DecisionSaid decision={decision} onReread={bound?.reread} />}
      {open && <ThreadSheet citation={citation} review={review} onClose={() => setOpen(false)} />}
    </div>
  );
}

/** A read naming an activity that is no review of hers here (sunna/queue#3): the hold, and no controls, never another review's. */
function NoReviewHere({ binding, hold }: { binding: ReviewBinding; hold: ReviewHold }) {
  return (
    <div className={w.top}>
      <span className={w.reviewLine}>
        {binding.activity} · {hold.words}
      </span>
    </div>
  );
}

type Move = keyof Holds;

/** What a decision sends (client#42): kept, so Retry sends the same one again. */
interface Sent {
  task: number;
  act: string;
  move: 'decide' | 'unwaive';
  outcome: 'approved' | 'waived' | 'changes' | 'declined' | 'unwaived';
  fields: Record<string, unknown>;
  /** the revision displayed when it was sent, and the holds then */
  revision: string | null;
  holds: string;
}

type Phase =
  | { at: 'idle' }
  | { at: 'sending' }
  | { at: 'confirming' }
  | { at: 'checking' }
  | { at: 'decided'; words: string; after?: string }
  | { at: 'unconfirmed'; words: string; why: string }
  | { at: 'refused'; error: ApiError | null; why: string }
  | { at: 'undecided'; why: string; retry: boolean; moved: string | null; changed: string | null }
  | { at: 'unchecked'; why: string; reread: string };

const holdsOf = (b: ReviewBinding | null | undefined) => JSON.stringify({ hold: b?.hold ?? null, state: b?.state ?? null, controls: b?.controls ?? null });

const OUTCOME: Record<Sent['outcome'], string> = { approved: 'approved', waived: 'waived', changes: 'changes asked for', declined: 'declined', unwaived: 'unwaived' };

/** A decision the reread shows made (client#42): its outcome in words, or null when it shows none. */
function landed(s: Sent, b: ReviewBinding | null | undefined): string | null {
  if (!b) return null;
  if (b.hold?.kind === 'decided') return b.hold.outcome ? (OUTCOME[b.hold.outcome as Sent['outcome']] ?? b.hold.outcome) : OUTCOME[s.outcome];
  if (s.outcome === 'approved' && b.state?.kind === 'awaiting_merge') return `approved, ${b.state.words}`;
  if (s.outcome === 'waived' && b.state?.kind === 'waived') return 'waived';
  if (s.outcome === 'unwaived' && b.state?.kind !== 'waived' && holdsOf(b) !== s.holds) return 'unwaived';
  return null;
}

/**
 * A bound review's decision (client#42), never optimistic: sending until
 * the server answers, decided only once it answered ok and the context
 * was read again; a refusal is undecided with the error whole; no answer
 * at all is read again before anything is said, and Retry is offered only
 * at the same revision with the same holds.
 */
function useReviewDecision(citation: string, review: string | null) {
  const queries = useQueryClient();
  const [phase, setPhase] = useState<Phase>({ at: 'idle' });
  const [last, setLast] = useState<Sent | null>(null);
  const reread = () => queries.fetchQuery({ queryKey: contextKey(citation, review), queryFn: () => readContext(citation, review), staleTime: 0 });
  // What else shows the review (the backlog's entries, the task page, her records) reads again too.
  const others = () => {
    for (const queryKey of [[...HOUSE], ['resident']]) void queries.invalidateQueries({ queryKey });
  };
  // No answer came: what the reread shows, decided or not, before anything is said.
  const check = async (s: Sent, why: string, onDone?: () => void) => {
    setPhase({ at: 'checking' });
    try {
      const b = (await reread()).binding;
      const words = landed(s, b);
      if (words) {
        onDone?.();
        setPhase({ at: 'decided', words, after: why });
        return;
      }
      const moved = b?.revision && s.revision && !sameCommit(b.revision, s.revision) ? b.revision : null;
      const changed = !moved && holdsOf(b) !== s.holds ? (b?.hold ?? b?.state ?? null)?.words ?? 'its holds changed' : null;
      setPhase({ at: 'undecided', why, retry: !moved && !changed && !!b && !b.hold, moved, changed });
    } catch (e) {
      setPhase({ at: 'unchecked', why, reread: whyFailed(e) });
    } finally {
      others();
    }
  };
  const send = async (s: Sent, onDone?: () => void) => {
    setLast(s);
    setPhase({ at: 'sending' });
    try {
      await (s.move === 'unwaive' ? api.queueMove(s.task, s.act, 'unwaive', {}) : api.queueMove(s.task, s.act, 'decide', s.fields));
    } catch (e) {
      // The server answered and refused: undecided, the error whole, the note kept.
      if (e instanceof RequestFailed) {
        setPhase({ at: 'refused', error: e.error, why: whyFailed(e) });
        others();
        return;
      }
      return check(s, whyFailed(e), onDone);
    }
    // Answered ok: decided once the context has been read again.
    onDone?.();
    setPhase({ at: 'confirming' });
    try {
      const b = (await reread()).binding;
      setPhase({ at: 'decided', words: landed(s, b) ?? OUTCOME[s.outcome] });
    } catch (e) {
      setPhase({ at: 'unconfirmed', words: OUTCOME[s.outcome], why: whyFailed(e) });
    } finally {
      others();
    }
  };
  const busy = phase.at === 'sending' || phase.at === 'confirming' || phase.at === 'checking';
  return {
    phase,
    busy,
    send,
    retry: () => (last && phase.at === 'undecided' && phase.retry ? void send(last) : undefined),
    recheck: () => (last && phase.at === 'unchecked' ? void check(last, phase.why) : undefined),
  };
}

type Decision = ReturnType<typeof useReviewDecision>;

/** What a bound decision has come to (client#42), in the server's fields, never parsed from its words. */
function DecisionSaid({ decision, onReread }: { decision: Decision; onReread?: () => void }) {
  const p = decision.phase;
  const reread = onReread && (
    <button type="button" className={css.secondary} onClick={onReread}>
      Reread at head
    </button>
  );
  switch (p.at) {
    case 'idle':
      return null;
    case 'sending':
      return (
        <p role="status" className={css.note}>
          Sending…
        </p>
      );
    case 'confirming':
      return (
        <p role="status" className={css.note}>
          Sent; reading the review again…
        </p>
      );
    case 'checking':
      return (
        <p role="status" className={css.note}>
          No answer came; reading the review again before saying anything…
        </p>
      );
    case 'decided':
      return (
        <p role="status" className={css.note}>
          {p.after ? `No answer came (${p.after}), but the review read again shows it decided, ${p.words}.` : `Decided, ${p.words}.`}
        </p>
      );
    case 'unconfirmed':
      return (
        <p role="status" className={css.note}>
          The server took it ({p.words}), but the review could not be read again ({p.why}); reload to see it.
        </p>
      );
    case 'refused':
      return (
        <div role="alert" className={css.column}>
          <p className={css.refused}>Undecided: {p.error ? p.error.meaning : `the send failed: ${p.why}`}.</p>
          {p.error && (
            <dl className={w.meta}>
              <dt>Kind</dt>
              <dd>{p.error.kind}</dd>
              {p.error.site && (
                <>
                  <dt>Site</dt>
                  <dd>{p.error.site}</dd>
                </>
              )}
              {p.error.details !== undefined && p.error.details !== null && (
                <>
                  <dt>Details</dt>
                  <dd>
                    <code>{JSON.stringify(p.error.details)}</code>
                  </dd>
                </>
              )}
              {p.error.remedy && (
                <>
                  <dt>Remedy</dt>
                  <dd>{p.error.remedy}</dd>
                </>
              )}
            </dl>
          )}
          <span className={w.meta}>Your note is kept.</span>
          {reread}
        </div>
      );
    case 'undecided':
      return (
        <div role="alert" className={css.column}>
          <p className={css.refused}>Undecided: no answer came ({p.why}), and the review read again shows it not decided.</p>
          {p.moved && <span className={w.meta}>Its revision is now {short(p.moved)}: the decision is not sent again. Reread at head and decide on the new words.</span>}
          {p.changed && <span className={w.meta}>What holds it changed since it was sent ({p.changed}), so it is not sent again.</span>}
          <div className={css.row}>
            {p.retry && (
              <button type="button" className={css.primary} onClick={decision.retry}>
                Retry
              </button>
            )}
            {!p.retry && reread}
          </div>
        </div>
      );
    case 'unchecked':
      return (
        <div role="alert" className={css.column}>
          <p className={css.refused}>
            No answer came ({p.why}), and the review could not be read again ({p.reread}): whether it was decided is not known.
          </p>
          <button type="button" className={css.secondary} onClick={decision.recheck}>
            Read it again
          </button>
        </div>
      );
  }
}

/**
 * A review of this document open for you (the existing decide route):
 * a note, then Approve, Waive (sunna#180), Ask for changes or Decline,
 * Unwaive once waived (sunna#184) and Attach the PR (sunna#139). Waive is
 * always of this review and her later ones on the task (sunna#181, #184),
 * with no checkbox. A refusal goes back to the template's throwback, or to
 * the earlier step chosen here. The screen decides none of them itself
 * (client#53): unbound, each is exactly as the read's list gives it,
 * absent when it leaves one out, disabled with its reasons in the
 * server's words, and none at all, said so, when the read carries no
 * list; bound to one activity (client#41, #42), each control's hold is
 * the context's, read from the same check (sunna/queue#22), the revision
 * the one shown, and the decision sent as useReviewDecision sends it.
 */
function ReviewControls({ context, overview, bound = null, decision }: { context: DocumentContext; overview?: QueueOverview; bound?: Bound | null; decision?: Decision }) {
  const r = context.review!;
  const list = context.review_actions;
  // The review note is a draft by task and act (client#31), kept until the decision goes through.
  const [note, setNote] = useDraft(draftKey('work', 'review', r.task, r.act));
  const act = useAction([...HOUSE], ['resident'], DOC_CONTEXT);
  const [pressing, setPressing] = useState<string | null>(null);
  const busy = bound && decision ? decision.busy : act.busy;
  // Where a refusal goes (sunna#142, sunna/queue#32): the earlier
  // activities a return may reach, as the context reads them by the decide
  // route's own check, its first choice preselected (the throwback when a
  // return there is taken, else the nearest earlier non-review one).
  const page = useQuery({ queryKey: [...QUEUE, 'task', r.task], queryFn: () => api.queueTask(r.task), retry: false });
  const targets = returnTargets(workLayers(page.data?.layers ?? []), r.act, r.throwback, context.returns ?? null);
  // A review whose throwback a return reaches names no target; one whose throwback cannot be reached names one the read offers.
  const viaThrowback = !!r.throwback && targets.initial === r.throwback;
  const [back, setBack] = useState<string | null>(null);
  const returnTo = back ?? targets.initial;
  // An approval names the revision it approved, its pin (sunna#110): the one this screen shows. A waiver approves nothing, so names none (sunna#180).
  const revision = bound ? bound.shown : context.revision;
  const fieldsOf = (outcome: 'approved' | 'waived' | 'changes' | 'declined') =>
    // A waiver is always of her later reviews on the task too (sunna#184).
    outcome === 'waived'
      ? { outcome, note, waive_rest: true }
      : { outcome, note, pin: revision ?? undefined, return_to: outcome === 'approved' || (viaThrowback && returnTo === r.throwback) || (!context.returns && r.throwback) ? undefined : (returnTo ?? undefined) };
  const decide = (name: string, outcome: 'approved' | 'waived' | 'changes' | 'declined') => {
    if (bound && decision) return void decision.send({ task: r.task, act: r.act, move: 'decide', outcome, fields: fieldsOf(outcome), revision: bound.opened, holds: holdsOf(bound.binding) }, () => setNote(''));
    setPressing(name);
    void act
      .run(() => api.queueMove(r.task, r.act, 'decide', fieldsOf(outcome)).then(() => setNote('')))
      .finally(() => setPressing(null));
  };
  // A waiver taken back (sunna#184): the review hers to decide again, her later ones no longer waived.
  const unwaive = () => {
    if (bound && decision) return void decision.send({ task: r.task, act: r.act, move: 'unwaive', outcome: 'unwaived', fields: {}, revision: bound.opened, holds: holdsOf(bound.binding) });
    setPressing('unwaive');
    void act.run(() => api.queueMove(r.task, r.act, 'unwaive', {}).then(() => undefined)).finally(() => setPressing(null));
  };
  const task = overview?.tasks.find((t) => t.number === r.task);
  const names: Names = overview ? { ...Object.fromEntries(overview.members.map((m) => [m.assignee, m.name])), [overview.me]: 'you' } : {};
  const [open, setOpen] = useState(!!bound);
  const waiting = mergeWait(r, names);
  const gate = mergeGate(r);
  // Each move's hold, as the context reads it for the bound activity (sunna/queue#3, from the one check, sunna/queue#22), shown on its control.
  const holdOf = (m: Move) => bound?.binding.controls?.[m] ?? null;
  // The review's revision moved past the one opened: no decision on it here until Reread at head.
  const moved = !!bound?.moved;
  const line = (
    <span className={w.reviewLine}>
      {actName(r)} is yours · {bound?.binding.state?.words ?? waiting ?? r.view}
      {task ? ` · task #${task.number}` : ''}
    </span>
  );
  // Why the platform has not merged its pull request yet (sunna#182).
  const gateLine = gate && <span className={w.meta}>{gate}</span>;
  if (!open)
    return (
      <div className={w.top}>
        {line}
        {gateLine}
        <button type="button" className={css.primary} onClick={() => setOpen(true)}>
          Review
        </button>
      </div>
    );
  const buttons: [name: string, label: string, outcome: 'approved' | 'waived' | 'changes' | 'declined' | null][] = [
    ['approve', 'Approve', 'approved'],
    ['waive', 'Waive', 'waived'],
    ['unwaive', 'Unwaive', null],
    ['changes', 'Ask for changes', 'changes'],
    ['declined', 'Decline', 'declined'],
  ];
  const shown = buttons.flatMap(([name, label, outcome]) => (list ?? []).filter((x) => x.action === name).map((x) => ({ x, label, outcome })));
  const attach = actionOf(list, 'attach_pr');
  const reasons = reasonLines(`review-${r.task}-${r.act.replace(/[^A-Za-z0-9-]/g, '-')}`, [...shown.map((s) => s.x), ...(attach ? [attach] : [])]);
  // A required input left empty is said on the button (client#53): the note, and the revision an approval names.
  const missing = (x: QueueAction) => (x.action === 'approve' && r.artifact && !context.revision ? 'the revision' : firstMissing(x.needs, { note, reason: note }));
  // Bound, Unwaive or Waive is the context's (client#41): Unwaive unless it is held as not waived.
  const mayUnwaive = holdOf('unwaive')?.kind !== 'not_waived';
  // The inputs a decision sends, as unbound: a note, and the revision an approval names (sunna#110).
  const noteLess = (m: Move) => m !== 'waive' && m !== 'unwaive' && !note.trim();
  const boundButton = (m: Move, label: string, onPress: () => void, className: string, title?: string) => (
    <Held key={m} hold={holdOf(m)}>
      {(describedBy) => (
        <button type="button" className={className} aria-describedby={describedBy} disabled={busy || !!holdOf(m) || (moved && m !== 'waive' && m !== 'unwaive') || noteLess(m) || (m === 'approve' && !revision)} onClick={onPress} title={title}>
          {label}
        </button>
      )}
    </Held>
  );
  return (
    <div className={css.column}>
      {line}
      {gateLine}
      {bound ? (
        bound.binding.authorizes && <span className={w.meta}>{bound.binding.authorizes.words}</span>
      ) : (
        r.action && (
          <span className={w.meta}>
            Approving lets {r.action}
            {r.destination ? ` to ${r.destination}` : ''} happen for this revision; a refusal sends it back{r.throwback ? ` to ${r.throwback}` : ''}.
          </span>
        )
      )}
      <span className={w.meta}>
        {revision
          ? `Reviewing the revision at ${short(revision)}: an approval names it.`
          : bound || r.artifact
            ? 'The revision shown here could not be read, so it cannot be approved from this screen; ask for changes or decline, or try again.'
            : null}
      </span>
      {moved && bound?.moved && bound.opened && (
        <span className={css.refused}>
          The review&apos;s revision is now {short(bound.moved)}; you opened {short(bound.opened)}. Reread at head to decide on it.
        </span>
      )}
      {/* A review of the pull request after resolve-conflicts (sunna#202, #204): the merge pass's latest fact, and the range-diff as the main evidence after a return. */}
      {context.merge && isPrCitation(r.artifact) && (
        <>
          {context.merge.latest && <MergeFact f={context.merge.latest} />}
          {context.merge.range_diff && <RangeDiff diff={context.merge.range_diff} />}
        </>
      )}
      {waiting && <MergeWaiting task={r.task} a={{ ...r, act_id: r.act }} names={names} attach={!!attach?.enabled} />}
      {/* A merge's review naming no pull request (sunna#140): said as it stands; the attach is the list's. */}
      {wantsPr(r) && !r.awaiting_merge && <span className={css.refused}>It names no pull request, so it cannot be approved yet: attach the PR first.</span>}
      {attach?.enabled && !waiting && <AttachPr task={r.task} a={{ ...r, act_id: r.act }} />}
      {attach && !attach.enabled && <ActionButton a={attach} label="Attach the PR" describedBy={reasons.of(attach)} onPress={() => {}} />}
      {!list && !bound ? (
        <p className={css.note}>{NO_ACTIONS}</p>
      ) : (
        <>
          <WithCite value={note} onChange={setNote}>
            <textarea className={w.replyBox} rows={2} placeholder="Your note (it posts to the thread)" aria-label="Your note" value={note} onChange={(e) => setNote(e.target.value)} />
          </WithCite>
          {(context.returns ? !viaThrowback : !r.throwback) && targets.choices.length > 0 && (
            <label className={w.meta}>
              A refusal goes back to{' '}
              <select className={w.select} aria-label="A refusal goes back to" value={returnTo ?? ''} onChange={(e) => setBack(e.target.value)}>
                {targets.choices.map((x) => (
                  <option key={x.act_id} value={x.act_id}>
                    {x.act_id} · {actName(x)}
                  </option>
                ))}
              </select>
            </label>
          )}
          {bound ? (
            <div className={css.row}>
              {boundButton('approve', 'Approve', () => decide('approve', 'approved'), css.primary)}
              {/* A waiver approves nothing and needs no note (sunna#180); waived, it is taken back here (sunna#184). */}
              {mayUnwaive ? boundButton('unwaive', 'Unwaive', unwaive, css.secondary) : boundButton('waive', 'Waive', () => decide('waive', 'waived'), css.secondary, 'Waives this review and your later reviews on this task')}
              {boundButton('changes', 'Ask for changes', () => decide('changes', 'changes'), css.secondary)}
              {boundButton('declined', 'Decline', () => decide('declined', 'declined'), css.quiet)}
            </div>
          ) : (
            <>
              <div className={w.moveRow}>
                {shown.map(({ x, label, outcome }) =>
                  x.enabled ? (
                    <ConfirmButton
                      key={x.action}
                      primary={x.action === 'approve'}
                      label={label}
                      missing={missing(x)}
                      saving={act.busy && pressing === x.action}
                      onPress={() => (outcome ? decide(x.action, outcome) : unwaive())}
                    />
                  ) : (
                    <ActionButton key={x.action} a={x} label={label} primary={x.action === 'approve'} describedBy={reasons.of(x)} onPress={() => {}} />
                  ),
                )}
              </div>
              <Reasons lines={reasons.lines} />
            </>
          )}
        </>
      )}
      {act.said && <p className={css.refused}>{act.said.text}</p>}
    </div>
  );
}

/** A control with its hold's words under it when the context holds it (client#41, sunna/queue#3), named as its description. */
function Held({ hold, children }: { hold: ReviewHold | null; children: (describedBy: string | undefined) => ReactNode }) {
  const id = useId();
  if (!hold) return <>{children(undefined)}</>;
  return (
    <span className={css.column} style={{ gap: 2, alignItems: 'flex-start' }}>
      {children(id)}
      <span id={id} className={w.meta} data-hold={hold.kind}>
        {hold.words}
      </span>
    </span>
  );
}

/**
 * The document's one thread (seshat#107, #109): a resident's document
 * has hers, Between you two; once it is shared to the house, its house
 * thread too, In the house. Messages as bubbles: yours, theirs, and the
 * platform's lines (a review's decision) apart. A reply posts at once and
 * shows as the channel says it was written.
 */
export function ThreadSheet({ citation, review = null, onClose }: { citation: string; review?: string | null; onClose: () => void }) {
  const { context, mine, house, control } = useThreads(citation, true, review);
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const place = placeOf(citation);
  const spaces: Space[] = place?.house ? ['house'] : context?.house ? ['mine', 'house'] : ['mine'];
  const [space, setSpace] = useState<Space>(spaces[0]);
  const posts = space === 'house' ? house : mine;
  const end = useRef<HTMLDivElement>(null);
  useEffect(() => {
    end.current?.scrollIntoView?.({ block: 'end' });
  }, [posts.length, space]);
  useEffect(() => {
    const esc = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', esc);
    return () => window.removeEventListener('keydown', esc);
  }, [onClose]);
  const title = (space === 'house' ? context?.house?.title : context?.mine?.title) ?? place?.path ?? citation;
  // Over everything, the tab bar too: the sheet is the page while it is open.
  return createPortal(
    <div className={w.scrim} onClick={onClose}>
      <div className={w.sheet} role="dialog" aria-modal="true" aria-label="The document's thread" onClick={(e) => e.stopPropagation()}>
        <div className={w.sheetHead}>
          <div className={w.sheetTop}>
            <h2 className={w.sheetTitle}>Thread · {title}</h2>{control(space)}
            <button type="button" className={css.quiet} onClick={onClose}>
              Close ✕
            </button>
          </div>
          {spaces.length > 1 && (
            <div className={w.segmented} role="group" aria-label="Which thread">
              <button type="button" className={w.segment} aria-pressed={space === 'mine'} onClick={() => setSpace('mine')}>
                Between you two
              </button>
              <button type="button" className={w.segment} aria-pressed={space === 'house'} onClick={() => setSpace('house')}>
                In the house
              </button>
            </div>
          )}
          <DocThreadKinds threads={context?.threads} />
          <span className={w.meta}>{space === 'house' ? 'One thread per document: its post in the house; reviews post here.' : 'One thread per document: hers and yours, beside the document in her chat; reviews post here.'}</span>
        </div>
        <div className={w.messages}>
          {posts.length === 0 && <p className={css.note}>No thread yet. What you write starts it.</p>}
          {posts.map((p) => {
            const kind = postKind(p.meta, me.data?.account_id);
            if (kind === 'platform')
              return (
                <div key={p.key} className={w.platform}>
                  {p.body.trim()}{control(space, p)}
                  <div className={w.byline}>{when(p.at)}</div>
                </div>
              );
            return (
              <div key={p.key} style={{ display: 'flex', flexDirection: 'column', alignItems: kind === 'mine' ? 'flex-end' : 'flex-start' }}>
                <div className={kind === 'mine' ? w.bubbleMine : w.bubbleHers}>
                  {p.body.trim()}{control(space, p)}
                  {p.meta.by_kind === 'resident' && <UseCitations citations={p.useCitations} />}
                </div>
                <span className={w.byline}>
                  {kind === 'mine' ? 'you' : p.by} · {when(p.at)}
                </span>
              </div>
            );
          })}
          <div ref={end} />
        </div>
        <Reply citation={citation} place={place} context={context} space={space} />
      </div>
    </div>,
    document.body,
  );
}

/**
 * Each of the document's threads with its kind (seshat#129): House, a
 * house document thread started outside any task, or Work · task #n, a
 * work document thread its task made, which opens in Work's Chat. A
 * document may carry both at once.
 */
export function DocThreadKinds({ threads }: { threads?: DocThreadKind[] }) {
  if (!threads || threads.length === 0) return null;
  return (
    <ul className={w.docs} aria-label="Its threads">
      {threads.map((t) => (
        <li key={t.path} className={w.meta}>
          {t.thread_kind === 'work_doc' ? (
            <a className={css.linkButton} href={workHref(workPath.chat(t.path))}>
              Work · task #{t.task} · {t.title} ›
            </a>
          ) : (
            <>House · {t.title}</>
          )}
        </li>
      ))}
    </ul>
  );
}

function Reply({ citation, place, context, space }: { citation: string; place: Place | null; context?: DocumentContext; space: Space }) {
  // A reply is a draft by document and thread (client#31).
  const [words, setWords] = useDraft(draftKey('doc-reply', space, unpinned(citation)));
  const send = useAction(DOC_CONTEXT, [...HOUSE, 'thread']);
  const post = async (): Promise<{ note?: string } | unknown> => {
    const content = words.trim();
    if (space === 'house') {
      if (context?.house) return api.householdReply(context.house.path, content);
      // A post with doc on a house document starts its one thread, or answers it.
      if (place?.house) return api.householdPost({ doc: place.path, content });
      throw new Error('Her document has no thread in the house until it is shared there.');
    }
    const rid = context?.resident_id;
    if (!rid || !place) throw new Error('Whose document this is could not be read.');
    if (context?.mine) return api.residentThreadReply(rid, context.mine.path, content);
    return api.residentThreadPost(rid, { doc: withMd(place.path), content });
  };
  const sendIt = () =>
    void send.run(
      // The server's note on a mention that woke nobody is said under the box (client#68).
      () =>
        post().then((answer) => {
          setWords('');
          const note = (answer as { note?: unknown } | null)?.note;
          return typeof note === 'string' ? note : undefined;
        }),
      ...(context?.resident_id ? [residentKey(context.resident_id, 'threads')] : []),
    );
  return (
    <>
      {send.said && (
        <p className={send.said.refused ? css.refused : css.note} role="status" style={{ margin: '0 16px' }}>
          {send.said.text}
        </p>
      )}
      <form
        className={w.reply}
        aria-label="Reply in the thread"
        onSubmit={(e) => {
          e.preventDefault();
          if (words.trim()) sendIt();
        }}
      >
        <WithCite value={words} onChange={setWords}>
          {/* In the house its thread is a house thread, and offers the mention list; Between you two offers none (client#62). */}
          {space === 'house' ? (
            <WithMentions value={words} onChange={setWords} where={{ kind: 'house' }}>
              <textarea className={w.replyBox} rows={2} value={words} onChange={(e) => setWords(e.target.value)} placeholder="Reply in the thread" aria-label="Your reply" data-citation={citation} />
            </WithMentions>
          ) : (
            <textarea className={w.replyBox} rows={2} value={words} onChange={(e) => setWords(e.target.value)} placeholder="Reply in the thread" aria-label="Your reply" data-citation={citation} />
          )}
        </WithCite>
        <button type="submit" className={css.primary} disabled={!words.trim() || send.busy}>
          Send
        </button>
      </form>
    </>
  );
}
