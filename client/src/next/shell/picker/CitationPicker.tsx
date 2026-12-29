import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { Dialog, Heading, Modal, ModalOverlay } from 'react-aria-components';
import { api, RequestFailed, whyFailed, type HouseHit, type SearchResult } from '../../../api/client';
import { parse, STORED } from '../citation';
import { residentsKey } from '../../state/keys';
import { useMe, useServerName } from '../serverName';
import { useWide } from '../useWide';
import { OVERLAP_WORDS } from './insert';
import { ProposePromotion } from './ProposePromotion';
import { forget, forgetOtherServers, loadRecent, remember } from './recent';
import { checkHouseRead, isGone, reachWords, readTarget, repliesOf, replyTitle, targetOf, typedQueue, type Confirmed, type Reach, type Read, type ReadContext, type Target, type Who } from './reads';
import { scopeName, SUCCESSION_WORDS, type CiteScope } from './scope';
import * as css from './picker.css';

export type Chip = 'any' | 'threads' | 'docs' | 'tasks' | 'letters' | 'records' | 'recent';
const CHIPS: [Chip, string][] = [
  ['any', 'Any'],
  ['threads', 'Threads'],
  ['docs', 'Docs'],
  ['tasks', 'Tasks'],
  ['letters', 'Letters'],
  ['records', 'Records'],
  ['recent', 'Recent'],
];

type RowKind = Exclude<Chip, 'any' | 'recent'> | 'scene';

/** A listed result: a pointer to its target, never a citation until its read confirms one. */
export interface Row {
  key: string;
  kind: RowKind;
  target: Target;
  title: string;
  snippet?: string | null;
  reach?: Reach;
  owner?: Who;
  /** The hit's date, where the search answered one (`at` may be null: then none is shown, never a guess). */
  at?: string | null;
  /** A read already made in this opening (a typed number's follow, a Recent entry's, a reply's thread read): selecting it reads nothing more. */
  read?: Read;
}

const plural = (n: number, one: string, many: string) => (n === 1 ? one : many);

/** A reply's hit: the search types it a thread, its kind and unit saying it is the reply, numbered at the unit's end. */
const replyOf = (h: HouseHit): number | undefined => {
  const m = h.kind === 'reply' ? /\/(\d+)$/.exec(h.unit ?? '') : null;
  return m ? Number(m[1]) : undefined;
};

/** A house hit's row, keyed by its unit: a thread's matching replies are hits of their own on the thread's path. */
const houseRow = (h: HouseHit): Row => {
  const reply = replyOf(h);
  return {
    key: `house:${h.unit ?? h.path}`,
    kind: h.type === 'thread' ? 'threads' : 'docs',
    target: { kind: 'house', type: h.type, path: h.path, title: h.title, hit: h.citation ?? null, ...(reply !== undefined ? { replyNo: reply } : {}) },
    title: reply !== undefined ? [h.title || h.path, `#${reply}`, h.author].filter(Boolean).join(' · ') : h.title || `${h.type} ${h.path}`,
    snippet: h.snippet,
    at: h.at,
  };
};

/**
 * The house hits' rows. A reply's hit is the reply's row; its thread is always listed too (195.8/q3):
 * where the thread has no hit of its own (an unclassified thread's one hit may be a reply), one row for it
 * goes directly before its first reply's, from the hit's path and title alone (no citation, snippet or date).
 */
function houseRows(hits: HouseHit[]): Row[] {
  const threaded = new Set(hits.filter((h) => h.type === 'thread' && replyOf(h) === undefined).map((h) => h.path));
  const rows: Row[] = [];
  for (const h of hits) {
    if (replyOf(h) !== undefined && !threaded.has(h.path)) {
      threaded.add(h.path);
      rows.push({ key: `house:thread/${h.path.replace(/^threads\//, '')}`, kind: 'threads', target: { kind: 'house', type: 'thread', path: h.path, title: h.title, hit: null }, title: h.title || `thread ${h.path}` });
    }
    rows.push(houseRow(h));
  }
  return rows;
}

/** A thread's own row, which opens its replies; a reply's row does not. */
const opensReplies = (t: Target) => t.kind === 'house' && t.type === 'thread' && t.replyNo === undefined;

/** A noun's hit: her search answers each matching name, observation or summary as a document at the noun's path, which is no file (195.10). Nouns are not offered here. */
const isNoun = (r: SearchResult) => r.type === 'document' && r.ref.path.startsWith('noun/');

function residentRow(who: Who, r: SearchResult): Row | null {
  switch (r.type) {
    case 'document':
      return { key: `doc:${who.slug}:${r.ref.path}`, kind: 'docs', target: { kind: 'doc', owner: who, path: r.ref.path, title: r.title }, title: r.title || r.ref.path, snippet: r.snippet, owner: who, at: r.at };
    case 'bookmark':
      return { key: `bookmark:${who.slug}:${r.ref.number}`, kind: 'records', target: { kind: 'record', owner: who, type: 'bookmark', ref: String(r.ref.number), title: r.title, snippet: r.snippet, at: r.at }, title: r.title, snippet: r.snippet, owner: who, at: r.at };
    case 'letter':
      return { key: `letter:${who.slug}:${r.ref.number}`, kind: 'letters', target: { kind: 'record', owner: who, type: 'letter', ref: String(r.ref.number), title: r.title, snippet: r.snippet, at: r.at }, title: r.title, snippet: r.snippet, owner: who, at: r.at };
    case 'transcript': {
      const ref = `${r.ref.session_key}/${r.ref.turn_ref}`;
      return { key: `transcript:${who.slug}:${ref}`, kind: 'records', target: { kind: 'record', owner: who, type: 'transcript', ref, title: r.title, snippet: r.snippet, at: r.at }, title: r.title, snippet: r.snippet, owner: who, at: r.at };
    }
    case 'scene':
      return { key: `scene:${who.slug}:${r.ref.path}`, kind: 'scene', target: { kind: 'scene', title: r.title }, title: r.title, snippet: r.snippet, owner: who, at: r.at };
  }
}

/** What a row is (O4): its kind, the workspace it belongs to and, where the hit carries one, its date. */
function factsOf(row: Row): string[] {
  const t = row.target;
  let kind: string;
  let workspace: string | null;
  switch (t.kind) {
    case 'house':
      kind = t.replyNo !== undefined ? 'Reply' : t.type === 'thread' ? 'Thread' : t.type === 'charter' ? 'Charter' : 'Document';
      workspace = 'The house';
      break;
    case 'reply':
      kind = 'Reply';
      workspace = 'The house';
      break;
    case 'queue':
      kind = t.type === 'task' ? 'Task' : t.type === 'step' ? 'Step' : 'Question';
      workspace = 'The house';
      break;
    case 'doc':
      kind = 'Document';
      workspace = t.owner.name;
      break;
    case 'record':
      kind = t.type === 'bookmark' ? 'Bookmark' : t.type === 'letter' ? 'Letter' : 'Transcript turn';
      workspace = t.owner.name;
      break;
    case 'scene':
      kind = 'Scene';
      workspace = row.owner?.name ?? null;
      break;
  }
  const date = row.at && /^\d{4}-\d{2}-\d{2}/.test(row.at) ? row.at.slice(0, 10) : null;
  return [kind, workspace, date].filter((x): x is string => !!x);
}

const taskRow = (t: { number: number; title: string }): Row => ({ key: `task:${t.number}`, kind: 'tasks', target: { kind: 'queue', type: 'task', ref: String(t.number) }, title: `#${t.number} ${t.title}` });

const typedRow = (t: Extract<Target, { kind: 'queue' }>, read: Read): Row => ({ key: `queue:${t.type}:${t.ref}`, kind: 'tasks', target: t, title: read.ok ? read.title : (read.title ?? `${t.type} ${t.ref}`), read });

/** A read that failed for a reason other than access or absence: it may be run again. */
const isUnchecked = (read: Read | null | undefined) => !!read && !read.ok && !!read.unchecked;

const chipHas = (chip: Chip, kind: RowKind) => chip === 'any' || chip === kind || (chip === 'records' && kind === 'scene');

/** A 404 from another resident's search or reach read is no answer: nothing of her documents is shown, and nothing said (seshat/household#8, example 35). Any other failure is said. */
const noAnswer = (e: unknown): null => {
  if (e instanceof RequestFailed && e.status === 404) return null;
  throw e;
};

/** A read that failed, in whyFailed's words, with Retry: never shown as no results (client#48). */
function Failed({ what, error, onRetry }: { what: string; error: unknown; onRetry: () => unknown }) {
  return (
    <p role="alert" className={css.reason}>
      {what} could not be read: {whyFailed(error)}.{' '}
      <button type="button" className={css.repliesButton} onClick={() => void onRetry()}>
        Retry
      </button>
    </p>
  );
}

/**
 * The citation picker (client#47 to client#51): search, read, preview the
 * exact string, then insert it explicitly. It never writes the input
 * itself: Insert hands the confirmed read to `onInsert`, Cancel and Esc
 * call `onCancel`, and the "+" that opened it does the rest.
 */
export function CitationPicker({
  scope,
  filter: offered = true,
  overlap = false,
  anchor = null,
  onInsert,
  onCancel,
}: {
  scope: CiteScope;
  /** Whether this input offers the reach filter (the feedback sheet's and a succession's do not). */
  filter?: boolean;
  /** The input's text changed over where the cursor was: Insert is disabled. */
  overlap?: boolean;
  anchor?: DOMRect | null;
  onInsert: (read: Confirmed, row: Row) => void;
  onCancel: () => void;
}) {
  const opening = useId();
  const wide = useWide();
  const qc = useQueryClient();
  const me = useMe();
  const server = useServerName();
  const account = me.data?.account_id ?? null;
  const [q, setQ] = useState('');
  const [chip, setChip] = useState<Chip>('any');
  const [filterOn, setFilterOn] = useState(false);
  const [activeKey, setActiveKey] = useState<string | null>(null);
  const [selected, setSelected] = useState<{ row: Row; read: Read | null } | null>(null);
  const [replies, setReplies] = useState<Row | null>(null);
  const [excerpt, setExcerpt] = useState(false);
  const reading = useRef(0);
  const succession = scope.kind === 'succession';
  const withFilter = offered && !succession;
  const reaching = withFilter && filterOn;
  const term = q.trim();
  const typed = typedQueue(term);
  const local = { gcTime: 0, staleTime: Infinity, retry: false, refetchOnWindowFocus: false } as const;

  const residentsQuery = useQuery({ queryKey: residentsKey(), queryFn: api.residents });
  const residentsOk = residentsQuery.isSuccess;
  const residents: Who[] = useMemo(() => (residentsQuery.data ?? []).map((r) => ({ id: r.id, slug: r.slug, name: r.name })), [residentsQuery.data]);
  const shelf = useQuery({ queryKey: ['citation-picker', opening, 'shelf'], queryFn: () => api.householdShelf(0), ...local });
  const house = shelf.data && 'slug' in shelf.data ? (shelf.data.slug ?? null) : null;
  const followAs = scope.kind === 'resident' ? scope.who.id : (residents[0]?.id ?? null);
  const ctx: ReadContext = useMemo(
    () => ({
      server,
      house,
      followAs,
      houseFailed: shelf.isError ? shelf.error : undefined,
      residentsFailed: residentsQuery.isError ? residentsQuery.error : undefined,
      accountFailed: me.isError ? me.error : undefined,
      taskTitle: async (n: number) => {
        const overview = await qc.fetchQuery({ queryKey: ['citation-picker', opening, 'queue'], queryFn: api.queue, staleTime: Infinity, gcTime: 0 });
        return overview.tasks.find((t) => t.number === n)?.title ?? null;
      },
    }),
    [server, house, followAs, shelf.isError, shelf.error, residentsQuery.isError, residentsQuery.error, me.isError, me.error, qc, opening],
  );
  // Nothing is read until the account, the house and the residents have answered: a pending read is never a name missing.
  const ready = shelf.isFetched && residentsQuery.isFetched && me.isFetched;

  // ---- Recent (client#49) ----
  // Only an account read that succeeded can say Recent is off; a pending one says nothing yet, a failed one its failure.
  const recentOff = !me.isSuccess ? null : !server ? "Recent is off: this server's name isn't set" : !account ? "Recent is off: your account isn't known" : null;
  const showRecent = term === '' && (chip === 'any' || chip === 'recent') && !replies;
  const recent = useQuery({
    queryKey: ['citation-picker', opening, 'recent', reaching],
    enabled: showRecent && !recentOff && !me.isError && ready,
    ...local,
    queryFn: async () => {
      const acct = account as string;
      const srv = server as string;
      forgetOtherServers(acct, srv);
      const entries = loadRecent(acct, srv);
      const gone: string[] = [];
      let unchecked = 0;
      const rows = await Promise.all(
        entries.map(async (entry): Promise<Row | null> => {
          // Without a successful residents read, a resident's entry can't be told from one gone: unchecked, never deleted.
          if (!residentsOk && parse(entry.citation, STORED)?.form === 'resident') {
            unchecked += 1;
            return null;
          }
          const t = targetOf(entry.citation, residents);
          if (!t) {
            gone.push(entry.citation);
            return null;
          }
          let shown: boolean | Reach;
          try {
            shown = await visible(t);
          } catch {
            // Its reach read failed: unchecked, with Retry (client#49).
            unchecked += 1;
            return null;
          }
          if (!shown) return null;
          let row: Row | null;
          try {
            row = 'reply' in t ? await readReply(t.reply) : await readEntry(t, entry.title, shown === true ? undefined : shown);
          } catch (e) {
            if (isGone(e)) gone.push(entry.citation);
            else unchecked += 1;
            return null;
          }
          if (!row || !row.read) {
            gone.push(entry.citation);
            return null;
          }
          if (row.read.ok) return row;
          if (row.read.gone) gone.push(entry.citation);
          else if (row.read.unchecked) unchecked += 1;
          return null;
        }),
      );
      forget(acct, srv, gone);
      return { rows: rows.filter((r): r is Row => r !== null), gone: gone.length, unchecked };
    },
  });

  /** Whether an entry is shown for this input: its workspace's, or, with the filter on, one that could be shared here; a reach to check names it. */
  async function visible(t: NonNullable<ReturnType<typeof targetOf>>): Promise<boolean | Reach> {
    if ('reply' in t) return scope.kind !== 'resident' || reaching;
    if (t.kind === 'house' || t.kind === 'queue' || t.kind === 'reply') return scope.kind !== 'resident' || reaching;
    if (t.kind === 'scene') return false;
    const own = scope.kind === 'resident' && t.owner.slug === scope.who.slug;
    if (own) return true;
    if (!reaching || t.kind !== 'doc') return false;
    const answer = await api.householdReach(t.owner.id, [t.path]).catch(noAnswer);
    const doc = answer?.documents.find((d) => d.path === t.path);
    return doc && doc.reach !== 'held' ? doc.reach : false;
  }

  async function readEntry(t: Target, stored: string, reach?: Reach): Promise<Row> {
    const target: Target = t.kind === 'record' && t.type === 'transcript' ? { ...t, title: stored } : t.kind === 'doc' && reach ? { ...t, reach } : t;
    const read = await readTarget(target, ctx);
    return { key: `recent:${read.ok ? read.citation : stored}`, kind: kindOf(target), target, title: read.ok ? read.title : stored, read, ...(reach ? { reach } : {}), ...(target.kind === 'doc' || target.kind === 'record' ? { owner: target.owner } : {}) };
  }

  // A reply in Recent is read in its thread as it stands now, and must be there by its number.
  async function readReply({ thread, number }: { thread: string; number: number }): Promise<Row | null> {
    const doc = await api.householdRead(thread);
    const checked = checkHouseRead(doc, thread);
    if ('error' in checked) return { key: `recent:${thread}/${number}`, kind: 'threads', target: { kind: 'house', type: 'thread', path: thread }, title: '', read: { ok: false, reason: checked.error } };
    const reply = repliesOf(doc, checked.scope, checked.commit).find((r) => r.number === number);
    if (!reply) return null;
    const read = await readTarget(reply, ctx);
    return { key: `recent:${thread}/${number}`, kind: 'threads', target: reply, title: replyTitle(reply), read };
  }

  // ---- search ----
  // Under the Tasks chip, words filter the queue read by title: no text search runs.
  const searching = term.length >= 2 && !typed && !replies && chip !== 'recent' && chip !== 'tasks';
  const results = useQuery({
    queryKey: ['citation-picker', opening, 'search', term, reaching],
    enabled: searching && ready,
    ...local,
    queryFn: async () => {
      const rows: Row[] = [];
      const failures: { who: Who; error: unknown }[] = [];
      let held = 0;
      const housePart = scope.kind !== 'resident' || reaching;
      const [houseHits, ownHits] = await Promise.all([
        housePart ? api.householdSearch(term, 'everything').then((r) => r.results) : Promise.resolve([] as HouseHit[]),
        // Her letters are their own scope: everything answers her documents, bookmarks, scenes and words, never her letters.
        scope.kind === 'resident'
          ? Promise.all([api.search(scope.who.id, term, 'everything'), api.search(scope.who.id, term, 'letters')]).then(([all, letters]) => [...all.results, ...letters.results])
          : Promise.resolve([] as SearchResult[]),
      ]);
      rows.push(...houseRows(houseHits));
      if (scope.kind === 'resident') for (const r of ownHits.filter((h) => !isNoun(h))) {
        const row = residentRow(scope.who, r);
        if (row) rows.push(row);
      }
      if (reaching) {
        const others = residents.filter((r) => scope.kind !== 'resident' || r.id !== scope.who.id);
        const found = await Promise.all(
          others.map(async (who) => {
            try {
              const hits = await api.search(who.id, term, 'records').then((r) => r.results.filter((h) => h.type === 'document' && !isNoun(h)), noAnswer);
              const docs = (hits ?? []).flatMap((h) => (h.type === 'document' ? [h] : []));
              if (docs.length === 0) return { who, docs, reach: null, error: undefined };
              const reach = await api.householdReach(who.id, docs.slice(0, 50).map((d) => d.ref.path)).catch(noAnswer);
              return { who, docs, reach, error: undefined };
            } catch (error) {
              return { who, docs: [], reach: null, error: error as unknown };
            }
          }),
        );
        for (const { who, error } of found) if (error !== undefined) failures.push({ who, error });
        for (const { who, docs, reach } of found) {
          if (!reach) continue;
          for (const d of reach.documents) {
            if (d.reach === 'held') {
              held += 1;
              continue;
            }
            const hit = docs.find((x) => x.ref.path === d.path);
            rows.push({ key: `doc:${who.slug}:${d.path}`, kind: 'docs', target: { kind: 'doc', owner: who, path: d.path, title: hit?.title, reach: d.reach }, title: hit?.title || d.path, snippet: hit?.snippet, reach: d.reach, owner: who, at: hit?.at });
          }
        }
      }
      return { rows, held, failures };
    },
  });

  // A task, step or question typed by number: one follow, its row titled from it.
  // Its key carries how the account, house and residents reads stand, so a Retry of one that failed reads it again.
  const typedKey = ['citation-picker', opening, 'typed', typed?.type, typed?.ref, me.status, shelf.status, residentsQuery.status];
  const typedRead = useQuery({
    queryKey: typedKey,
    enabled: !!typed && ready && !replies,
    ...local,
    queryFn: async (): Promise<Row> => {
      const t = typed as Extract<Target, { kind: 'queue' }>;
      return typedRow(t, await readTarget(t, ctx));
    },
  });

  // The Tasks chip lists the queue read fresh when the chip opens, words typed filtering it by title; a row is only a pointer to its follow.
  const taskList = chip === 'tasks' && !typed && !replies;
  const tasks = useQuery({
    queryKey: ['citation-picker', opening, 'queue', 'list'],
    enabled: taskList && ready,
    ...local,
    queryFn: api.queue,
  });

  const thread = useQuery({
    queryKey: ['citation-picker', opening, 'replies', replies?.target.kind === 'house' ? replies.target.path : ''],
    enabled: !!replies,
    ...local,
    queryFn: async () => {
      const t = replies?.target as Extract<Target, { kind: 'house' }>;
      const doc = await api.householdRead(t.path);
      const checked = checkHouseRead(doc, t.path, t.hit);
      if ('error' in checked) return { error: checked.error, rows: [] as Row[] };
      return { error: null, rows: repliesOf(doc, checked.scope, checked.commit).map((r): Row => ({ key: `reply:${r.thread}/${r.number}`, kind: 'threads', target: r, title: replyTitle(r), snippet: r.first, at: r.at })) };
    },
  });

  let rows: Row[] = [];
  if (replies) rows = thread.data?.rows ?? [];
  else if (typed) rows = typedRead.data ? [typedRead.data] : [];
  else if (showRecent) rows = recent.data?.rows ?? [];
  else if (taskList) rows = (tasks.data?.tasks ?? []).filter((t) => t.title.toLowerCase().includes(term.toLowerCase())).map(taskRow);
  else if (searching) rows = (results.data?.rows ?? []).filter((r) => chipHas(chip, r.kind));

  const activeAt = Math.max(0, rows.findIndex((r) => r.key === activeKey));
  const activeRow = rows[activeAt] ?? null;

  const select = (row: Row) => {
    // Selecting what is already selected does nothing more: no second read, unless its read is in hand and unchecked.
    if (selected?.row.key === row.key && !isUnchecked(selected.read)) return;
    const token = ++reading.current;
    setExcerpt(false);
    // A read made in this opening is used as it is, unless it failed unchecked: then it runs again.
    if (row.read && !isUnchecked(row.read)) {
      setSelected({ row, read: row.read });
      return;
    }
    setSelected({ row, read: null });
    void readTarget(row.target, ctx).then((read) => {
      if (reading.current !== token) return;
      // A typed number's row shows its read: the new answer replaces the one cached.
      if (row.target.kind === 'queue' && row.key === typedRead.data?.key) qc.setQueryData(typedKey, typedRow(row.target, read));
      setSelected({ row, read });
    });
  };

  const confirmed = selected?.read?.ok ? (selected.read as Confirmed) : null;
  const canInsert = !!confirmed && !overlap;
  const insert = () => {
    if (!canInsert || !confirmed || !selected) return;
    // Recent keeps what was inserted, never what was opened (client#49).
    if (account && server) remember(account, server, { citation: confirmed.citation, title: confirmed.title || selected.row.title, scope: scopeName(scope) });
    onInsert(confirmed, selected.row);
  };

  // Clearing the selection also drops a read in flight, so its late answer can't bring the old selection back.
  const deselect = () => {
    reading.current += 1;
    setSelected(null);
  };
  const openReplies = (row: Row) => {
    deselect();
    setReplies(row);
  };
  const back = () => {
    deselect();
    setReplies(null);
  };

  const onListKey = (e: KeyboardEvent<HTMLElement>) => {
    // A key of an input method's composition selects nothing.
    if (e.nativeEvent.isComposing || e.keyCode === 229) return;
    const input = e.currentTarget instanceof HTMLInputElement ? e.currentTarget : null;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (rows.length === 0) return;
      const next = e.key === 'ArrowDown' ? Math.min(activeAt + 1, rows.length - 1) : Math.max(activeAt - 1, 0);
      setActiveKey(rows[next].key);
    } else if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey) {
      // Enter selects and never inserts.
      e.preventDefault();
      if (activeRow) select(activeRow);
    } else if (e.key === 'ArrowRight' && !replies && !!activeRow && opensReplies(activeRow.target) && (!input || input.selectionStart === input.value.length)) {
      e.preventDefault();
      openReplies(activeRow);
    } else if (e.key === 'ArrowLeft' && replies) {
      e.preventDefault();
      back();
    } else if (e.key === 'Escape' && replies) {
      e.preventDefault();
      e.stopPropagation();
      back();
    }
  };

  const onDialogKey = (e: KeyboardEvent<HTMLElement>) => {
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey) && !e.nativeEvent.isComposing) {
      e.preventDefault();
      insert();
    }
  };

  const listId = `${opening}-results`;
  const optionId = (row: Row) => `${opening}-${row.key}`.replace(/[^A-Za-z0-9_:-]/g, '_');
  const read = selected?.read ?? null;
  const notices = read ? (read.ok ? read.notices : (read.notices ?? [])) : [];
  const title = read ? (read.ok ? read.title : (read.title ?? selected?.row.title)) : selected?.row.title;
  const excerptText = read ? (read.ok ? read.excerpt : (read.excerpt ?? null)) : null;
  // Pending (not yet run, its reads still out, or running) says "Searching…"; only a read that answered can find nothing.
  const pendingOf = (q: { isPending: boolean; isFetching: boolean }) => q.isPending || q.isFetching;
  const loading = replies ? pendingOf(thread) : typed ? pendingOf(typedRead) : searching ? pendingOf(results) : taskList ? pendingOf(tasks) : false;
  const answered = replies
    ? thread.isSuccess && !thread.data.error
    : searching
      ? // With the filter on and the residents read failed, housemates' documents went unsearched: no "Nothing found." beside that failure.
        results.isSuccess && results.data.failures.length === 0 && !(reaching && residentsQuery.isError)
      : taskList
        ? tasks.isSuccess
        : false;
  const held = searching ? (results.data?.held ?? 0) : 0;

  const place = wide && anchor ? (anchor.top > window.innerHeight / 2 ? { bottom: window.innerHeight - anchor.top + 6 } : { top: anchor.bottom + 6 }) : null;
  const left = wide && anchor ? Math.max(12, Math.min(anchor.left, window.innerWidth - 532)) : undefined;

  return (
    <ModalOverlay className={wide ? css.overlayWide : css.overlay} isOpen isDismissable onOpenChange={(open) => !open && onCancel()}>
      <Modal className={wide ? css.popover : css.sheet} style={wide ? { ...(place ?? { top: '12vh' }), left: left ?? 'calc(50% - 260px)' } : undefined}>
        <Dialog aria-label="Add a citation" className={css.dialogFrame}>
          <div className={css.dialog} onKeyDown={onDialogKey}>
          <Heading slot="title" className={css.visuallyHidden}>
            Add a citation
          </Heading>
          {replies && (
            <div className={css.row}>
              <button type="button" className={css.repliesButton} onClick={back}>
                ‹ Back
              </button>
              <span className={css.note}>Replies of {replies.title}</span>
            </div>
          )}
          <input
            className={css.search}
            role="combobox"
            aria-expanded
            aria-controls={listId}
            aria-autocomplete="list"
            aria-activedescendant={activeRow ? optionId(activeRow) : undefined}
            aria-label="Search for a citation"
            placeholder={succession || scope.kind === 'house' ? 'Search the house, or type a task or step number' : `Search ${scope.who.name}'s records, or type a task or step number`}
            value={q}
            autoFocus
            onChange={(e) => {
              setQ(e.target.value);
              setReplies(null);
            }}
            onKeyDown={onListKey}
          />
          {withFilter && (
            <div className={css.row}>
              <button
                type="button"
                className={css.chip}
                aria-pressed={filterOn}
                onClick={() => {
                  setFilterOn((v) => !v);
                  deselect();
                }}
              >
                {filterOn ? 'Anything we could share here' : 'This workspace'}
              </button>
            </div>
          )}
          {succession && <p className={css.warn}>{SUCCESSION_WORDS}</p>}
          <div className={css.row} role="group" aria-label="Kinds">
            {CHIPS.map(([c, label]) => (
              <button key={c} type="button" className={css.chip} aria-pressed={chip === c} onClick={() => setChip(c)}>
                {label}
              </button>
            ))}
          </div>
          {showRecent && recentOff && <p className={css.note}>{recentOff}</p>}
          {showRecent && !recentOff && !me.isError && pendingOf(recent) && <p className={css.note}>Checking your recent citations…</p>}
          {showRecent && !recent.isFetching && (recent.data?.gone ?? 0) > 0 && (
            <p className={css.note}>
              {recent.data?.gone} recent {plural(recent.data?.gone ?? 0, 'citation is', 'citations are')} no longer available
            </p>
          )}
          {showRecent && !recent.isFetching && (recent.data?.unchecked ?? 0) > 0 && (
            <p className={css.note}>
              {recent.data?.unchecked} recent {plural(recent.data?.unchecked ?? 0, "citation couldn't", "citations couldn't")} be checked.{' '}
              <button type="button" className={css.repliesButton} onClick={() => void recent.refetch()}>
                Retry
              </button>
            </p>
          )}
          {held > 0 && (
            <p className={css.note}>
              {held} {plural(held, "document can't", "documents can't")} be shared here
            </p>
          )}
          {replies && thread.data?.error && <p className={css.reason}>{thread.data.error}</p>}
          {me.isError && showRecent && <Failed what="Your account" error={me.error} onRetry={() => me.refetch()} />}
          {shelf.isError && <Failed what="The house" error={shelf.error} onRetry={() => shelf.refetch()} />}
          {residentsQuery.isError && <Failed what="Your residents" error={residentsQuery.error} onRetry={() => residentsQuery.refetch()} />}
          {searching && results.isError && <Failed what="The search" error={results.error} onRetry={() => results.refetch()} />}
          {searching &&
            !results.isFetching &&
            (results.data?.failures ?? []).map((f) => <Failed key={f.who.id} what={`${f.who.name}'s documents`} error={f.error} onRetry={() => results.refetch()} />)}
          {replies && thread.isError && <Failed what="The replies" error={thread.error} onRetry={() => thread.refetch()} />}
          {chip === 'tasks' && !typed && !replies && tasks.isError && <Failed what="The queue" error={tasks.error} onRetry={() => tasks.refetch()} />}
          {loading && <p className={css.note}>Searching…</p>}
          {!loading && answered && rows.length === 0 && <p className={css.note}>Nothing found.</p>}
          <ul id={listId} role="listbox" aria-label="Results" className={css.list} tabIndex={rows.length > 0 ? 0 : -1} onKeyDown={onListKey}>
            {rows.map((row, i) => {
              const dim = row.kind === 'scene';
              return (
                <li
                  key={row.key}
                  id={optionId(row)}
                  role="option"
                  aria-selected={selected?.row.key === row.key}
                  aria-disabled={dim || undefined}
                  aria-labelledby={`${optionId(row)}-title`}
                  aria-describedby={`${optionId(row)}-facts`}
                  data-active={i === activeAt ? 'true' : undefined}
                  className={css.option}
                  onClick={() => {
                    setActiveKey(row.key);
                    select(row);
                  }}
                >
                  <span className={css.optionBody}>
                    <span id={`${optionId(row)}-title`} className={css.optionTitle}>
                      {row.title}
                    </span>
                    <span id={`${optionId(row)}-facts`} className={css.optionText} data-testid="row-facts">
                      {factsOf(row).join(' · ')}
                    </span>
                    {dim && <span className={css.optionText}>Scenes can't be cited yet</span>}
                    {row.reach && <span className={css.reach}>{reachWords(row.reach, row.owner)}</span>}
                    {row.snippet && <span className={css.optionText}>{row.snippet}</span>}
                    {row.read && !row.read.ok && <span className={css.optionText}>{row.read.reason}</span>}
                  </span>
                  {!replies && opensReplies(row.target) && (
                    <button
                      type="button"
                      tabIndex={-1}
                      className={css.repliesButton}
                      onClick={(e) => {
                        e.stopPropagation();
                        openReplies(row);
                      }}
                    >
                      Replies ›
                    </button>
                  )}
                </li>
              );
            })}
          </ul>
          {selected && (
            <section className={css.preview} aria-label="Preview">
              <span className={css.optionTitle}>{title}</span>
              {notices.map((n) => (
                <span key={n} className={css.warn} role="note">
                  {n}
                </span>
              ))}
              {!read && <span className={css.note}>Reading…</span>}
              {read?.ok && <code className={css.string} data-testid="citation-preview">{read.citation}</code>}
              {read?.ok && read.reach && <span className={css.reach}>{reachWords(read.reach, read.owner)}</span>}
              {read && !read.ok && <p className={css.reason}>{read.reason}</p>}
              {excerptText && (
                <button type="button" className={css.repliesButton} aria-pressed={excerpt} onClick={() => setExcerpt((v) => !v)}>
                  {excerpt ? 'Hide the excerpt' : 'Show the excerpt'}
                </button>
              )}
              {excerpt && excerptText && <p className={css.excerpt}>{excerptText}</p>}
              {read?.ok && read.reach === 'promotable' && read.promote && (
                <ProposePromotion owner={read.promote.owner} title={read.promote.title} citation={read.citation} commit={read.promote.commit} inHouse={scope.kind !== 'resident'} />
              )}
            </section>
          )}
          {overlap && <p className={css.warn}>{OVERLAP_WORDS}</p>}
          <div className={css.actions}>
            <button type="button" className={css.button} onClick={onCancel}>
              Cancel
            </button>
            <button type="button" className={css.primary} disabled={!canInsert} onClick={insert}>
              Insert
            </button>
          </div>
          </div>
        </Dialog>
      </Modal>
    </ModalOverlay>
  );
}

function kindOf(t: Target): RowKind {
  switch (t.kind) {
    case 'house':
      return t.type === 'thread' ? 'threads' : 'docs';
    case 'reply':
      return 'threads';
    case 'doc':
      return 'docs';
    case 'record':
      return t.type === 'letter' ? 'letters' : 'records';
    case 'queue':
      return 'tasks';
    case 'scene':
      return 'scene';
  }
}
