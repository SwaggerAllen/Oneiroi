import { CopyCitation } from '../shell/CopyCitation';
import { BookmarkRevocations } from '../chat/BookmarkRevocations';
import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { Bookmark, RetrievalCount } from '../../api/types';
import { TurnEvidence } from '../chat/TurnEvidence';
import { ScrollArea } from '../shell/ScrollArea';
import { useNav, useTabHref } from '../state/nav';
import { useSubject } from '../state/resident';
import { activeTags, filterBookmarks, listedBookmarks, spanWords, who, type MemoryView } from './bookmarks';
import * as mcss from './memory.css';
import { PageHead } from './NoteAction';
import { day } from './soul';
import * as css from './soul.css';
import { PatternCounts } from '../records/RetrievalPatterns';
import { memoryKey } from '../records/keys';
import { soulKey } from './keys';
import { useAction } from '../state/useAction';

// Soul › Memory (`memory`), the old client's Memory screen ported
// (ui-structures.md D: Memory is not a place; this is a page on Soul's
// stack beside her pins). Her bookmarks newest first, by page; what is in
// front of her every turn, as the server words it, and what that leaves
// out; how retrieval has used each thing; a tag filter and a search; Pin
// and Unpin. One bookmark opens as `memory/<n>`.

const PAGE = 20;

// The view, tag and search outlive opening one bookmark and coming back
// (the list page is not mounted while the bookmark is on top), per resident.
type Kept = { view: MemoryView; tag: string | null; query: string };
const keptBy = new Map<string, Kept>();

export function Memory({ onBack }: { onBack: () => void }) {
  const { id, name } = useSubject();
  const kept = keptBy.get(id) ?? { view: 'index', tag: null, query: '' };
  const keep = (k: Partial<Kept>) => keptBy.set(id, { ...(keptBy.get(id) ?? kept), ...k });
  const [view, setViewState] = useState<MemoryView>(kept.view);
  const [tag, setTagState] = useState<string | null>(kept.tag);
  const [query, setQueryState] = useState(kept.query);
  const setView = (v: MemoryView) => (keep({ view: v }), setViewState(v));
  const setTag = (t: string | null) => (keep({ tag: t }), setTagState(t));
  const setQuery = (q: string) => (keep({ query: q }), setQueryState(q));

  const index = useQuery({ queryKey: memoryKey(id, 'index'), queryFn: () => api.indexNow(id) });
  // The whole list, shared with the root's pins: what the index and the pins name.
  const all = useQuery({ queryKey: memoryKey(id, 'bookmarks'), queryFn: () => api.bookmarks(id) });
  const pages = useInfiniteQuery({
    queryKey: memoryKey(id, 'pages'),
    queryFn: ({ pageParam }) => api.bookmarksPage(id, { limit: PAGE, before: pageParam }),
    initialPageParam: undefined as number | undefined,
    getNextPageParam: (last) => (last.more && last.bookmarks.length > 0 ? last.bookmarks[last.bookmarks.length - 1].number : undefined),
    enabled: view === 'all',
  });
  const tags = useQuery({ queryKey: soulKey(id, 'tags'), queryFn: () => api.tags(id) });
  // Not every server answers this; the view shows only when it does.
  const retrieval = useQuery({ queryKey: memoryKey(id, 'retrieval'), queryFn: () => api.retrieval(id), retry: false });

  const listed = new Set(index.data?.listed ?? []);
  const source: Bookmark[] =
    view === 'index'
      ? listedBookmarks(index.data?.listed ?? [], all.data ?? [])
      : view === 'pinned'
        ? (all.data ?? []).filter((b) => b.pinned_at !== null).sort((a, b) => b.number - a.number)
        : (pages.data?.pages ?? []).flatMap((p) => p.bookmarks);
  const rows = filterBookmarks(source, tag, query);
  const pending = view === 'index' ? index.isPending || all.isPending : view === 'pinned' ? all.isPending : pages.isPending;
  const views: Array<{ v: MemoryView; label: string }> = [
    { v: 'index', label: `Every turn${index.data ? ` · ${index.data.listed.length}` : ''}` },
    { v: 'all', label: `All${all.data ? ` · ${all.data.length}` : ''}` },
    { v: 'pinned', label: 'Pinned' },
    { v: 'patterns', label: 'Retrieval patterns' },
    ...(retrieval.data ? [{ v: 'use' as MemoryView, label: 'Use' }] : []),
  ];
  const tagSlugs = activeTags(tags.data ?? []);

  return (
    <ScrollArea label="Memory">
      <div className={css.page}>
        <PageHead title="Memory" lead={`What ${name} chose to keep: her bookmarks, what she sees every turn, and how retrieval has used them.`} onBack={onBack} />
        <div className={mcss.views} role="group" aria-label="View">
          {views.map(({ v, label }) => (
            <button key={v} type="button" className={view === v ? mcss.viewOn : mcss.view} aria-pressed={view === v} onClick={() => setView(v)}>
              {label}
            </button>
          ))}
        </div>

        {view === 'patterns' ? (
          <PatternCounts residentId={id} />
        ) : view === 'use' && retrieval.data ? (
          <Use name={name} rows={retrieval.data} />
        ) : (
          <>
            {view === 'index' && index.data && (
              <section className={css.section} aria-label="What she sees every turn">
                <p className={css.note}>{index.data.description}</p>
                <p className={css.meta}>
                  {index.data.listed.length} IN FRONT OF EVERY TURN · {index.data.left_out} LEFT OUT, RANKED PER TURN UNDER THE BUDGET
                  {index.data.elsewhere ? ` · ${index.data.elsewhere} ONLY IN THEIR ROOM` : ''}
                </p>
              </section>
            )}
            <input className={css.input} aria-label="Search bookmarks" placeholder="Search bookmarks" value={query} onChange={(e) => setQuery(e.target.value)} />
            {tagSlugs.length > 0 && (
              <div className={mcss.views} role="group" aria-label="Tag">
                {tagSlugs.map((slug) => (
                  <button key={slug} type="button" className={tag === slug ? mcss.viewOn : mcss.view} aria-pressed={tag === slug} onClick={() => setTag(tag === slug ? null : slug)}>
                    #{slug}
                  </button>
                ))}
              </div>
            )}
            {pending && <p className={css.note}>Reading…</p>}
            {!pending && rows.length === 0 && (
              <p className={css.note}>
                {all.data?.length === 0 ? `${name} has not bookmarked anything yet.` : view === 'index' ? 'Nothing is in front of every turn.' : 'Nothing here.'}
              </p>
            )}
            {rows.map((b) => (
              <Row key={b.number} b={b} inIndex={listed.has(b.number)} />
            ))}
            {view === 'all' && pages.hasNextPage && (
              <div className={css.buttons}>
                <button type="button" className={css.secondary} disabled={pages.isFetchingNextPage} onClick={() => void pages.fetchNextPage()}>
                  {pages.isFetchingNextPage ? 'Reading…' : 'Older bookmarks'}
                </button>
              </div>
            )}
            {view === 'all' && pages.hasNextPage && (tag || query.trim()) && (
              <p className={css.note}>The filter reads the bookmarks loaded so far; older ones may match too.</p>
            )}
          </>
        )}
      </div>
    </ScrollArea>
  );
}

function Row({ b, inIndex }: { b: Bookmark; inIndex: boolean }) {
  const { name } = useSubject();
  const { push } = useNav();
  return (
    <div className={b.pinned_at ? css.cardHers : css.card}>
      <CopyCitation kind="bookmark" target={b.number} />
      <p className={css.meta}>
        #{b.number} · {day(b.anchor_at)} · {spanWords(b.turns_back).toUpperCase()}
        {b.pinned_at ? ` · PINNED BY ${who(b.pinned_by?.kind, name).toUpperCase()}` : ''}
        {inIndex ? ' · EVERY TURN' : ''}
      </p>
      {b.private ? (
        <p className={css.note}>In a private session of {name}'s: its words are hers.</p>
      ) : (
        <>
          <p className={css.words}>{b.line}</p>
          {b.summary && <p className={css.note}>{b.summary}</p>}
        </>
      )}
      {b.tags.length > 0 && <p className={css.meta}>{b.tags.map((t) => `#${t}`).join(' ')}</p>}
      <div className={css.buttons}>
        <button type="button" className={css.secondary} onClick={() => push(`memory/${b.number}`)}>
          Open
        </button>
        {!b.private && <MomentLink b={b} />}
        <PinButton b={b} />
      </div>
    </div>
  );
}

/** The moment itself, in the conversation at its turn: linked, not shown (the witness's call). */
function MomentLink({ b }: { b: Bookmark }) {
  const linkTo = useTabHref();
  return (
    <a className={css.secondary} style={{ display: 'inline-flex', alignItems: 'center', textDecoration: 'none' }} href={linkTo({ tab: 'chat', path: `turn/${b.session_key}/${b.anchor_ref}` })}>
      Open the moment ›
    </a>
  );
}

/** Pin or Unpin: the witness's decision, recorded with who made it; the route takes no note. */
function PinButton({ b }: { b: Bookmark }) {
  const { id } = useSubject();
  const pinned = b.pinned_at !== null;
  const act = useAction(memoryKey(id));
  return (
    <>
      <button type="button" className={css.small} disabled={act.busy} onClick={() => void act.run(() => (pinned ? api.unpin(id, b.number) : api.pin(id, b.number)).then(() => undefined))}>
        {pinned ? 'Unpin' : 'Pin'}
      </button>
      {act.said && <p className={css.note}>That didn't go through: {act.said.text}</p>}
    </>
  );
}

/**
 * One bookmark (`memory/<n>`), from `GET /bookmarks/:n`. The moment is
 * linked, not shown (the witness's call); a bookmark from a private
 * session she hasn't shared arrives marked, its words withheld
 * (kumbukumbu#62), and is said to be hers.
 */
export function BookmarkPage({ number, onBack }: { number: number; onBack: () => void }) {
  const { id, name } = useSubject();
  const one = useQuery({
    queryKey: memoryKey(id, 'bookmark', number),
    queryFn: () => api.bookmarkDetail(id, number).then(({ bookmark }) => bookmark),
  });
  const index = useQuery({ queryKey: memoryKey(id, 'index'), queryFn: () => api.indexNow(id) });
  const b = one.data;
  return (
    <ScrollArea label={`Bookmark ${number}`}>
      <div className={css.page}>
        <PageHead title={`Bookmark ${number}`} onBack={onBack} />
        {b && <CopyCitation header kind="bookmark" target={b.number} />}
        {one.isPending && <p className={css.note}>Reading…</p>}
        {one.error && <p className={css.note}>This bookmark couldn't be read here.</p>}
        {b && (
          <div className={b.pinned_at ? css.cardHers : css.card}>
            {b.private ? (
              <p className={css.note}>Made in a private session of {name}'s that she hasn't shared: its words, and the moment around it, are hers.</p>
            ) : (
              <>
                <p className={css.words}>{b.line}</p>
                {b.summary && <p className={css.plain}>{b.summary}</p>}
                <BookmarkRevocations entries={b.citation_revocations} />
              </>
            )}
            <p className={css.meta}>
              {new Date(b.anchor_at).toLocaleString()} · {spanWords(b.turns_back).toUpperCase()} · BOOKMARKED BY {who(b.added_by.kind, name).toUpperCase()}
              {b.proposed_by ? ' · PROPOSED BY YOU' : ''}
            </p>
            {b.pinned_at && (
              <p className={css.meta}>
                PINNED BY {who(b.pinned_by?.kind, name).toUpperCase()} {day(b.pinned_at)}
                {index.data?.listed.includes(b.number) ? ' · IN FRONT OF EVERY TURN' : ''}
              </p>
            )}
            {b.last_indexed_at && <p className={css.meta}>LAST LISTED IN A TURN {day(b.last_indexed_at)}</p>}
            {b.tags.length > 0 && <p className={css.meta}>{b.tags.map((t) => `#${t}`).join(' ')}</p>}
            <div className={css.buttons}>
              {!b.private && <MomentLink b={b} />}
              <PinButton b={b} />
            </div>
          </div>
        )}
      </div>
    </ScrollArea>
  );
}

// Containers recorded before row and turn measurement keep their grain.
function grain(target: string) {
  if (/^(journal|scenes?)\/[^/]+$/.test(target)) return ' · Day total';
  if (/^transcript\/[^/]+$/.test(target)) return ' · Session total';
  return '';
}

// How retrieval has used each target (the resident's work order,
// 2026-11-02): considered by the memory agent, returned to the brain,
// used by it. The same numbers she reads with memory_use.
function Use({ name, rows }: { name: string; rows: RetrievalCount[] }) {
  const { id } = useSubject();
  const { push } = useNav();
  return (
    <section className={css.section} aria-label="How retrieval was used">
      <p className={css.note}>
        Considered means the memory agent ranked it. Returned means {name} received it in context or as a result. Read means an open delivered
        its words. A read alone never counts as use. House citations include the unit and revision. Carried means a standing section included it. Used means {name} named it in feedback or cited it in an output.
      </p>
      {rows.length === 0 && <p className={css.note}>Nothing is counted yet.</p>}
      {rows.map((r) => (
        <div key={r.target} className={css.card}>
          <span className={mcss.target}>{r.target}{grain(r.target)}</span>
          <span className={css.meta}>
            {r.considered} CONSIDERED · {r.returned} RETURNED · {r.read} READ · {r.used} USED · {r.carried} CARRIED · LAST RETURNED {r.last_returned_at ? day(r.last_returned_at) : 'NEVER'} · LAST READ {r.last_read_at ? day(r.last_read_at) : 'NEVER'} · LAST USED {r.last_used_at ? day(r.last_used_at) : 'NEVER'}
          </span>
          {r.last_turn_ref && <TurnEvidence residentId={id} turnRef={r.last_turn_ref} target={r.target} />}
        </div>
      ))}
      {/* The cutover's record is a migration's, read now and then: a line at Use's foot (client#56). */}
      <button type="button" className={css.link} onClick={() => push('memory/cutover')}>
        <span>The cutover record: what the refold rebuilt, and what it set aside</span>
        <span className={css.meta}>›</span>
      </button>
    </section>
  );
}
