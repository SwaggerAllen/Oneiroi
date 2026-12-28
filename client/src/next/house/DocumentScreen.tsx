import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { api, RequestFailed, type DocThreadKind, type HouseDoc } from '../../api/client';
import type { DocumentContext, QueueAction, QueueOverview, ResidentThread } from '../../api/types';
import { Markdown, UseCitations } from '../chat/Markdown';
import { DOC_CONTEXT, PUSHED_FALLBACK_MS } from '../live/notices';
import * as css from '../settings/settings.css';
import { HOUSE, thread as houseThreadKey, when } from './keys';
import { actName, isPrCitation, mergeGate, mergeWait, pinOf, placeOf, postKind, returnTargets, roleChoices, unpinned, wantsPr, withMd, workLayers, type Names, type Place } from './queueText';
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

/** What the document screen knows around a document (its threads, tasks, the review open for you); read again live. */
function useDocContext(citation: string | null) {
  return useQuery({
    queryKey: [...DOC_CONTEXT, citation ? unpinned(citation) : ''],
    queryFn: () => api.documentContext(citation as string),
    enabled: !!citation,
    retry: false,
  });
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
export function DocumentScreen({ citation, onBack }: { citation: string; onBack: () => void }) {
  const place = placeOf(citation);
  const context = useDocContext(citation);
  const residentId = context.data?.resident_id ?? null;
  // The same reads, under the same keys, as Records' own views of it.
  const house = useQuery({
    queryKey: houseThreadKey(place?.path ?? ''),
    queryFn: () => api.householdRead(place?.path ?? ''),
    enabled: !!place?.house,
    // The author's session may settle use-citations after the document's write notice.
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const hers = useQuery({
    queryKey: recordsKey(residentId, 'doc', withMd(place?.path ?? ''), 'full'),
    queryFn: () => api.documentRead(residentId as string, withMd(place?.path ?? '')),
    enabled: !!place && !place.house && !!residentId,
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const read = place?.house ? house : hers;
  const title = (place?.house ? house.data?.title : hers.data?.document.title) ?? place?.path.split('/').pop()?.replace(/\.md$/, '') ?? citation;
  const pin = pinOf(citation);
  return (
    <div className={w.docScreen}>
      <WorkBack parent="" onPrevious={onBack} />
      <div className={w.citation}>
        {unpinned(citation)}
        {pin ? ` @${pin.slice(0, 7)}` : ''}
      </div>
      <DocumentTasks citation={citation} />
      <h1 className={w.pageTitle}>{title}</h1>
      {!place && <p className={css.refused}>This is not a document citation.</p>}
      {(read.isPending && read.fetchStatus !== 'idle') || context.isPending ? <p className={css.note}>Reading…</p> : null}
      {(read.isError || context.isError) && <p className={css.refused}>This document could not be read.</p>}
      {read.data && (
        <div className={w.body}>
          <Markdown text={strip(read.data.content)} onCite={() => undefined} />
          <UseCitations citations={read.data.use_citations} />
        </div>
      )}
      <ThreadBar citation={citation} />
    </div>
  );
}

/** A document's front matter is the record's bookkeeping, not its words. */
const strip = (text: string) => (text.startsWith('---\n') ? text.replace(/^---\n[\s\S]*?\n---\n?/, '') : text);

/**
 * The task line under a document's citation: "Part of task #9 · title ›"
 * for each task it belongs to; when it belongs to none, Start a task from
 * this, and Add to task (sunna#91).
 */
export function DocumentTasks({ citation }: { citation: string }) {
  const context = useDocContext(citation);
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
  key: string;
  by: string;
  at: string;
  body: string;
  meta: Record<string, string>;
  useCitations?: string[];
}

function postsOfMine(t: ResidentThread | undefined): Post[] {
  if (!t) return [];
  return [...(t.trunk ? [t.trunk] : []), ...t.replies].map((p, i) => ({ key: `${i}`, by: p.meta.by ?? '', at: p.meta.at ?? p.meta.posted_at ?? '', body: p.body, meta: p.meta, useCitations: p.use_citations }));
}

function postsOfHouse(d: HouseDoc | undefined): Post[] {
  if (!d) return [];
  return [...(d.trunk ? [{ ...d.trunk, path: 'trunk' }] : []), ...(d.replies ?? [])].map((p) => ({ key: p.path, by: p.meta.by ?? '', at: p.meta.at ?? p.meta.posted_at ?? '', body: p.body, meta: p.meta, useCitations: p.use_citations }));
}

/** The threads a document has, each read whole and kept current by the channels. */
function useThreads(citation: string, readOpenThread = false) {
  const context = useDocContext(citation);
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
  return { context: c, mine: postsOfMine(mine.data), house: postsOfHouse(house.data) };
}

/**
 * The floating bar at the document's foot: its thread (how many posts,
 * the last of them; it opens the thread) and, when a review of this
 * document is open for you, the review's controls (seshat#110: the
 * decision posts into the thread).
 */
export function ThreadBar({ citation }: { citation: string }) {
  const overview = useOverview();
  useHouseLive(overview.data?.household_id);
  const { context, mine, house } = useThreads(citation);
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
      <button type="button" className={w.threadRow} onClick={() => setOpen(true)} aria-label="Open the thread">
        <span className={w.threadCount}>Thread · {posts.length}</span>
        <span className={w.threadLast}>{last ? `${postKind(last.meta, me.data?.account_id) === 'mine' ? 'you' : last.by || 'someone'}: ${last.body.trim().split('\n')[0]}` : place?.house ? 'No thread yet · Start one' : 'No thread yet · Start one with her'}</span>
        {both && <span className={w.meta}>also in the house</span>}
        <span aria-hidden>›</span>
      </button>
      {context.review && <ReviewControls context={context} overview={overview.data} />}
      {open && <ThreadSheet citation={citation} onClose={() => setOpen(false)} />}
    </div>
  );
}

/**
 * A review of this document open for you (the existing decide route):
 * a note, then Approve, Waive (sunna#180), Ask for changes or Decline,
 * Unwaive once waived (sunna#184) and Attach the PR (sunna#139), each
 * exactly as the read's list gives it (client#53): absent when it leaves
 * one out, disabled with its reasons in the server's words, and none at
 * all, said so, when the read carries no list. Waive is always of this
 * review and her later ones on the task (sunna#181, #184), with no
 * checkbox. A refusal goes back to the template's throwback, or to the
 * earlier step chosen here. A refused press shows the refusal here and
 * reads the context again.
 */
function ReviewControls({ context, overview }: { context: DocumentContext; overview?: QueueOverview }) {
  const r = context.review!;
  const list = context.review_actions;
  // The review note is a draft by task and act (client#31), kept until the decision goes through.
  const [note, setNote] = useDraft(draftKey('work', 'review', r.task, r.act));
  const decision = useAction([...HOUSE], ['resident'], DOC_CONTEXT);
  const [pressing, setPressing] = useState<string | null>(null);
  // Where a refusal goes (sunna#142): the throwback, or the earlier
  // activity picked here, the nearest earlier non-review one by default.
  const page = useQuery({ queryKey: [...QUEUE, 'task', r.task], queryFn: () => api.queueTask(r.task), retry: false });
  const targets = returnTargets(workLayers(page.data?.layers ?? []), r.act, r.throwback);
  const [back, setBack] = useState<string | null>(null);
  const returnTo = back ?? targets.initial;
  // An approval names the revision it approved, its pin (sunna#110): the one this screen shows. A waiver approves nothing, so names none (sunna#180).
  const decide = (name: string, outcome: 'approved' | 'waived' | 'changes' | 'declined') => {
    setPressing(name);
    void decision
      .run(() =>
        api
          .queueMove(
            r.task,
            r.act,
            'decide',
            // A waiver is always of her later reviews on the task too (sunna#184).
            outcome === 'waived'
              ? { outcome, note, waive_rest: true }
              : { outcome, note, pin: context.revision ?? undefined, return_to: outcome === 'approved' || r.throwback ? undefined : (returnTo ?? undefined) },
          )
          .then(() => setNote('')),
      )
      .finally(() => setPressing(null));
  };
  // A waiver taken back (sunna#184): the review hers to decide again, her later ones no longer waived.
  const unwaive = () => {
    setPressing('unwaive');
    void decision.run(() => api.queueMove(r.task, r.act, 'unwaive', {}).then(() => undefined)).finally(() => setPressing(null));
  };
  const task = overview?.tasks.find((t) => t.number === r.task);
  const names: Names = overview ? { ...Object.fromEntries(overview.members.map((m) => [m.assignee, m.name])), [overview.me]: 'you' } : {};
  const [open, setOpen] = useState(false);
  const waiting = mergeWait(r, names);
  const gate = mergeGate(r);
  const line = (
    <span className={w.reviewLine}>
      {actName(r)} is yours · {waiting ?? r.view}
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
  return (
    <div className={css.column}>
      {line}
      {gateLine}
      {r.action && (
        <span className={w.meta}>
          Approving lets {r.action}
          {r.destination ? ` to ${r.destination}` : ''} happen for this revision; a refusal sends it back{r.throwback ? ` to ${r.throwback}` : ''}.
        </span>
      )}
      <span className={w.meta}>
        {context.revision
          ? `Reviewing the revision at ${context.revision.slice(0, 7)}: an approval names it.`
          : r.artifact
            ? 'The revision shown here could not be read, so it cannot be approved from this screen; ask for changes or decline, or try again.'
            : null}
      </span>
      {/* A review of the pull request after resolve-conflicts (sunna#202, #204): the merge pass's latest fact, and the range-diff as the main evidence after a return. */}
      {context.merge && isPrCitation(r.artifact) && (
        <>
          {context.merge.latest && <MergeFact f={context.merge.latest} />}
          {context.merge.range_diff && <RangeDiff diff={context.merge.range_diff} />}
        </>
      )}
      {waiting && <MergeWaiting task={r.task} a={{ ...r, act_id: r.act }} names={names} attach={!!attach?.enabled} />}
      {/* A merge's review naming no pull request (sunna#140): said as it stands; the attach is the list's. */}
      {wantsPr(r) && !r.awaiting_merge && <span className={css.refused}>It names no pull request, so it cannot be approved yet.</span>}
      {attach?.enabled && !waiting && <AttachPr task={r.task} a={{ ...r, act_id: r.act }} />}
      {attach && !attach.enabled && <ActionButton a={attach} label="Attach the PR" describedBy={reasons.of(attach)} onPress={() => {}} />}
      {!list ? (
        <p className={css.note}>{NO_ACTIONS}</p>
      ) : (
        <>
          <textarea className={w.replyBox} rows={2} placeholder="Your note (it posts to the thread)" aria-label="Your note" value={note} onChange={(e) => setNote(e.target.value)} />
          {!r.throwback && targets.choices.length > 0 && (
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
          <div className={w.moveRow}>
            {shown.map(({ x, label, outcome }) =>
              x.enabled ? (
                <ConfirmButton
                  key={x.action}
                  primary={x.action === 'approve'}
                  label={label}
                  missing={missing(x)}
                  saving={decision.busy && pressing === x.action}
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
      {decision.said && <p className={css.refused}>{decision.said.text}</p>}
    </div>
  );
}

/**
 * The document's one thread (seshat#107, #109): a resident's document
 * has hers, Between you two; once it is shared to the house, its house
 * thread too, In the house. Messages as bubbles: yours, theirs, and the
 * platform's lines (a review's decision) apart. A reply posts at once and
 * shows as the channel says it was written.
 */
export function ThreadSheet({ citation, onClose }: { citation: string; onClose: () => void }) {
  const { context, mine, house } = useThreads(citation, true);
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
            <h2 className={w.sheetTitle}>Thread · {title}</h2>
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
                  {p.body.trim()}
                  <div className={w.byline}>{when(p.at)}</div>
                </div>
              );
            return (
              <div key={p.key} style={{ display: 'flex', flexDirection: 'column', alignItems: kind === 'mine' ? 'flex-end' : 'flex-start' }}>
                <div className={kind === 'mine' ? w.bubbleMine : w.bubbleHers}>
                  {p.body.trim()}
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
  const post = async () => {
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
      () => post().then(() => setWords('')),
      ...(context?.resident_id ? [residentKey(context.resident_id, 'threads')] : []),
    );
  return (
    <>
      {send.said && (
        <p className={css.refused} style={{ margin: '0 16px' }}>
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
        <textarea className={w.replyBox} rows={2} value={words} onChange={(e) => setWords(e.target.value)} placeholder="Reply in the thread" aria-label="Your reply" data-citation={citation} />
        <button type="submit" className={css.primary} disabled={!words.trim() || send.busy}>
          Send
        </button>
      </form>
    </>
  );
}
