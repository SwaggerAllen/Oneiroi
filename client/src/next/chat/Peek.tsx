import { CopyCitation } from '../shell/CopyCitation';
import { documentParts } from '../shell/copy';
import { BookmarkRevocations } from './BookmarkRevocations';
import { ProposeFromReach } from '../shell/picker/ProposePromotion';
import { useSubject } from '../state/resident';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Dialog, Heading, Modal, ModalOverlay } from 'react-aria-components';
import { api } from '../../api/client';
import type { CitationFollow } from '../../api/types';
import { useWide } from '../shell/useWide';
import { useTabHref } from '../state/nav';
import { citationString, documentPath, type Citation } from './cite';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { Markdown, UseCitations } from './Markdown';
import * as css from './peek.css';
import { Retag } from './TurnTools';
import { memoryKey, recordsKey } from '../records/keys';
import { Annotations, Correct } from '../records/MemoryReports';
import { residentKey } from '../state/keys';

export interface PeekProps {
  residentId: string;
  citation: Citation | null;
  onClose: () => void;
  onOpenFully: (c: Citation) => void;
  onCite: (c: Citation) => void;
}

/**
 * A citation opened where it was cited (ui-structures.md): a sheet over
 * the chat on a phone; on a wide screen a panel beside it that stays open
 * while you keep talking (decided 2026-11-10).
 */
export function Peek(props: PeekProps) {
  const wide = useWide();
  if (!props.citation) return null;
  if (wide) {
    return (
      <aside className={css.panel} aria-label={`Peek: ${props.citation.kind}/${props.citation.ref}`}>
        <PeekBody {...props} citation={props.citation} />
      </aside>
    );
  }
  return (
    <ModalOverlay className={css.overlay} isOpen onOpenChange={(open) => !open && props.onClose()} isDismissable>
      <Modal className={css.sheet}>
        <Dialog className={css.dialog} aria-label={`Peek: ${props.citation.kind}/${props.citation.ref}`}>
          <div className={css.grabber} aria-hidden />
          <PeekBody {...props} citation={props.citation} />
        </Dialog>
      </Modal>
    </ModalOverlay>
  );
}

function PeekBody({ residentId, citation, onClose, onOpenFully, onCite }: PeekProps & { citation: Citation }) {
  const linkTo = useTabHref();
  const subject = useSubject();
  // The server's reading of the chip (client#38, seshat#146): a document
  // opens where its lineage is now, with the follow's notices.
  const followed = useQuery({
    queryKey: recordsKey(residentId, 'follow', citationString(citation)),
    queryFn: () => api.citationFollow(residentId, citationString(citation)),
  });
  const cited = documentPath(citation);
  const path = cited && followed.data?.resolved && followed.data.opens?.path ? followed.data.opens.path : cited;
  const doc = useQuery({
    queryKey: recordsKey(residentId, 'doc', path),
    queryFn: () => api.document(residentId, path as string),
    // The author's session may settle use-citations after the document's write notice.
    refetchInterval: PUSHED_FALLBACK_MS,
    enabled: path !== null,
  });
  const bookmark = useQuery({
    queryKey: memoryKey(residentId, 'bookmark', citation.ref),
    // The body is {bookmark, span}; of the span only the anchor turn's
    // domain is kept (its words may be a private session's).
    queryFn: () =>
      api.bookmarkDetail(residentId, citation.ref).then((r) => ({
        ...r.bookmark,
        domain: r.span.find((m) => m.turn_ref === r.bookmark.anchor_ref && m.domain)?.domain?.slug ?? null,
      })),
    enabled: citation.kind === 'bookmark',
  });

  // A pin cites the original path. Without one, a move opens the
  // document at its present path and the follow supplies its commit.
  const opens = followed.data?.opens;
  const wholeThread = citation.kind === 'thread' && !citation.ref.includes('/');
  const individualRow = opens?.kind === 'state' || ((opens?.kind === 'journal' || opens?.kind === 'scenes') && !!opens.ref);
  const pin = citation.kind === 'thread' ? null : citation.pin ?? opens?.commit;
  const parts = cited && citation.kind !== 'thread'
    ? documentParts(citation.pin ? cited : path ?? cited)
    : { kind: citation.kind, target: opens?.turn && opens.session ? `${opens.session}/${opens.turn}` : citation.ref };
  return (
    <>
      <div className={css.top}>
        <span className={css.path}>
          {citation.kind}/{citation.ref}
        </span>
        {followed.data?.resolved && !wholeThread && !individualRow && (
          <span>
            {pin && <span className={css.path}>{citation.pin ? 'Cited at' : 'Showing'} {pin.slice(0, 12)} </span>}
            <CopyCitation header scope={citation.slug} {...parts} pin={pin} />
          </span>
        )}
        <button type="button" className={css.close} aria-label="Close" onClick={onClose}>
          ×
        </button>
      </div>
      <Heading slot="title" className={css.title}>
        {path ? (path.split('/').pop() ?? path).replace(/\.md$/, '') : `${citation.kind} ${citation.ref}`}
      </Heading>
      <div className={css.body}>
        <Followed follow={followed.data} />
        {path !== null &&
          (doc.isPending ? (
            <p className={css.note}>Reading…</p>
          ) : doc.error ? (
            <p className={css.note}>This document couldn't be read here.</p>
          ) : (
            <>
              <Markdown text={doc.data?.content ?? ''} onCite={onCite} />
              <UseCitations citations={doc.data?.use_citations} onCite={onCite} />
              {/* Her witness asks her to promote the commit cited, while it reads promotable (client#51). */}
              <ProposeFromReach owner={{ id: residentId, slug: subject.slug, name: subject.name }} path={path} pin={citation.pin ?? null} />
            </>
          ))}
        {citation.kind === 'bookmark' &&
          (bookmark.isPending ? (
            <p className={css.note}>Reading…</p>
          ) : bookmark.data ? (
            <>
              <p className={css.line}>{bookmark.data.private ? 'In a private session: its words are hers.' : bookmark.data.line}</p>
              {bookmark.data.summary && <p className={css.note}>{bookmark.data.summary}</p>}
              {!bookmark.data.private && <BookmarkRevocations entries={bookmark.data.citation_revocations} />}
              <p className={css.meta}>
                {new Date(bookmark.data.anchor_at).toLocaleString()} · {bookmark.data.tags.join(' · ')}
              </p>
              {!bookmark.data.private && <TurnDomain residentId={residentId} sessionKey={bookmark.data.session_key} turnRef={bookmark.data.anchor_ref} domain={bookmark.data.domain} />}
              {/* A record of a moment: its annotations beside its words, and his correction proposed to her (seshat#135, #136). */}
              <Annotations residentId={residentId} subject={`bookmark/${citation.ref}`} />
              {!bookmark.data.private && <Correct residentId={residentId} subject={`bookmark/${citation.ref}`} />}
            </>
          ) : (
            <p className={css.note}>This bookmark couldn't be read here.</p>
          ))}
        {/* A letter, a queue's task, step or question, or a decision (apsu#70):
            no document to open, so the follow's own read is shown. */}
        {path === null && citation.kind !== 'bookmark' && followed.data?.content && <p className={css.line} style={{ whiteSpace: 'pre-wrap' }}>{followed.data.content}</p>}
        {path === null && citation.kind !== 'bookmark' && !followed.data?.content && (
          <p className={css.note}>This kind of record opens in Records.</p>
        )}
      </div>
      <div className={css.actions}>
        {citation.kind === 'bookmark' ? (
          // The moment itself, read in its conversation from the bookmark's
          // turn, with Read on past it (kumbukumbu#96, #99).
          bookmark.data &&
          !bookmark.data.private && (
            <a className={css.primary} style={{ textDecoration: 'none', textAlign: 'center' }} href={linkTo({ tab: 'chat', path: `turn/${bookmark.data.session_key}/${bookmark.data.anchor_ref}` })} onClick={onClose}>
              Read it in the conversation ›
            </a>
          )
        ) : (
          <button type="button" className={css.primary} onClick={() => onOpenFully(citation)}>
            Open in Records
          </button>
        )}
      </div>
    </>
  );
}

/**
 * What following the chip said (client#38): each notice in the server's
 * words (changed since, followed from, archived or removed, anchor not
 * found), or, for one that does not resolve, its reason in the server's
 * words (seshat#152). Nothing while it is being followed.
 */
export function Followed({ follow }: { follow: CitationFollow | undefined }) {
  if (!follow) return null;
  if (!follow.resolved) {
    return (
      <p className={css.note} role="status">
        Doesn't resolve: {follow.words}
      </p>
    );
  }
  if (follow.notices.length === 0) return null;
  return (
    <ul className={css.note} aria-label="As followed">
      {follow.notices.map((n) => (
        <li key={`${n.reason}-${n.words}`}>{n.to ? `${n.words}, moved to ${n.to}` : n.words}</li>
      ))}
    </ul>
  );
}

/** The bookmarked turn's domain, and moving it (kumbukumbu#99): the same picker as the chat's. */
function TurnDomain({ residentId, sessionKey, turnRef, domain }: { residentId: string; sessionKey: string; turnRef: string; domain: string | null }) {
  const [open, setOpen] = useState(false);
  const queries = useQueryClient();
  const retag = async (ref: string, to: string | null) => {
    await api.tagDomain(residentId, sessionKey, ref, to);
    await queries.invalidateQueries({ queryKey: residentKey(residentId) });
  };
  return (
    <>
      <button type="button" className={css.meta} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer', textDecoration: 'underline' }} aria-expanded={open} onClick={() => setOpen(!open)}>
        Domain: {domain ?? 'common room'}
      </button>
      {open && <Retag residentId={residentId} turnRef={turnRef} domain={domain} onRetag={retag} onDone={() => setOpen(false)} />}
    </>
  );
}
