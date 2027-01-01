import { CopyCitation } from '../shell/CopyCitation';
import { documentParts } from '../shell/copy';
import { ProposeFromReach } from '../shell/picker/ProposePromotion';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { Button, Menu, MenuItem, MenuTrigger, Popover } from 'react-aria-components';
import { api, RequestFailed } from '../../api/client';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { Markdown, UseCitations } from '../chat/Markdown';
import { targetsFor, type Citation } from '../chat/cite';
import type { LibraryDocument } from '../../api/types';
import { DocumentTasks, ThreadBar } from '../house/DocumentScreen';
import * as reactCss from '../chat/reacts.css';
import { ScrollArea } from '../shell/ScrollArea';
import { useSubject } from '../state/resident';
import { BackBar } from './BackBar';
import { Conversation } from './Conversation';
import { proposedLine, whoseWords } from './classify';
import { ProposeDomain } from './ProposeClass';
import { Annotations, Correct } from './MemoryReports';
import { ProposeForC0 } from '../succession/Touches';
import * as css from './records.css';
import { recordsKey } from './keys';
import { soulKey } from '../soul/keys';
import { useAction } from '../state/useAction';

/**
 * A record, read (ui-structures.md D): markdown with her citations as
 * links that open the cited record in this tab's stack, what it cites,
 * and what cites it; its history, the editor under a lease, and reacts
 * on the page itself (seshat#54, #55, kumbukumbu#61).
 */
export function Viewer({
  residentId,
  slug,
  path,
  onCite,
  onOpen,
  onBack,
  onGone,
}: {
  residentId: string;
  slug: string;
  path: string;
  onCite: (c: Citation) => void;
  onOpen: (path: string) => void;
  onBack: () => void;
  /** After a remove: the record is gone, so not back to it. */
  onGone: () => void;
}) {
  const read = useQuery({
    queryKey: recordsKey(residentId, 'doc', path, 'full'),
    queryFn: () => api.documentRead(residentId, path),
    // The author's session may settle use-citations after the document's write notice.
    refetchInterval: PUSHED_FALLBACK_MS,
    // A document just written or moved is registered a moment later.
    retry: (n, e) => n < 4 && e instanceof RequestFailed && e.status === 404,
    retryDelay: 600,
  });
  const targets = targetsFor(slug, path);
  const citedBy = useQuery({
    queryKey: recordsKey(residentId, 'cited-by', path),
    queryFn: () => Promise.all(targets.map((t) => api.citedBy(residentId, t))).then((rows) => rows.flat()),
  });

  const { name } = useSubject();
  const doc = read.data?.document;
  const lease = read.data?.lease ?? null;
  const folder = path.split('/')[0];
  const fromPaths = [...new Set((citedBy.data ?? []).map((r) => r.from_path))];

  return (
    <ScrollArea label={path}>
      <div className={css.viewer}>
        <BackBar onBack={onBack} />
        <div className={css.meta}>
          {targets[targets.length - 1]}
          {doc ? ` · v${doc.versions}` : ''}
          {doc?.written_at ? ` · ${new Date(doc.written_at).toLocaleString()}` : ''}
          {doc?.written_by ? ` · by ${doc.written_by}` : ''}
        </div>
        {read.data && (
          <div className={css.tools}>
            {read.data.commit && <span>Showing {read.data.commit.slice(0, 12)}</span>}
            <CopyCitation header scope={slug} {...documentParts(path, read.data.content)} pin={read.data.commit} />
          </div>
        )}
        {/* The one document screen's task line and thread (screen:next-house, sunna#91, seshat#107). */}
        <DocumentTasks citation={`${slug}:${path}`} />
        <h1 className={css.title}>{doc?.title ?? path.split('/').pop()?.replace(/\.md$/, '')}</h1>
        {/* Her witness asks her to promote it, while it reads promotable (client#51). */}
        <ProposeFromReach owner={{ id: residentId, slug, name }} path={path} />
        <div className={css.tools}>
          <button type="button" className={css.quiet} onClick={() => onOpen(`history/${path}`)}>
            History
          </button>
          <button type="button" className={css.quiet} onClick={() => onOpen(`edit/${path}`)}>
            Edit
          </button>
          <a className={css.quiet} style={{ display: 'inline-flex', alignItems: 'center', textDecoration: 'none' }} href={api.downloadUrl(residentId, path)} download>
            Download
          </a>
          <DocActions residentId={residentId} path={path} kind={doc?.kind ?? folder} onMoved={(to) => onOpen(`doc/${to}`)} onRemoved={onGone} />
          <DocReacts residentId={residentId} path={path} residentName={name} />
          {/* A correction (seshat#135, #136): his own human/ document's lands, hers is a proposal. */}
          {doc && <Correct residentId={residentId} subject={path} onOpen={onOpen} />}
          {lease && (
            <span className={css.leaseNote}>
              {lease.state === 'taken' ? `${name} took the lease to write` : lease.waiting_at ? `${name} is waiting on this file` : 'Open in an editor'}
            </span>
          )}
        </div>
        {doc && <DocClass residentId={residentId} path={path} doc={doc} name={name} />}
        {/* While her succession's preparation is open (screen:next-succession). */}
        {doc && <ProposeForC0 citation={`${slug}:${path}`} />}
        {read.isPending && <p className={css.note}>Reading…</p>}
        {read.error && <p className={css.note}>This record couldn't be read.</p>}
        {doc && <Annotations residentId={residentId} subject={path} />}
        {read.data && (
          <>
            {path.startsWith('human-correspondence/') ? <Conversation text={read.data.content} onCite={onCite} /> : <Markdown text={read.data.content} onCite={onCite} />}
            <UseCitations citations={read.data.use_citations} onCite={onCite} />
          </>
        )}

        {(read.data?.references.length ?? 0) > 0 && (
          <div className={css.links}>
            <span className={css.linksLabel}>CITES</span>
            {read.data?.references.map((r, i) => (
              <button
                key={`${r.target}-${i}`}
                type="button"
                className={css.chip}
                data-broken={!r.resolved}
                title={r.resolved ? (r.label ?? r.target) : (r.reason ?? 'unresolved')}
                onClick={() => onCite({ slug: r.target.split(':')[0], kind: r.kind, ref: r.ref })}
              >
                {r.kind}/{r.ref}
              </button>
            ))}
          </div>
        )}
        {fromPaths.length > 0 && (
          <div className={css.links}>
            <span className={css.linksLabel}>CITED BY</span>
            {fromPaths.map((from) => (
              <button key={from} type="button" className={css.chip} onClick={() => onOpen(`doc/${from}`)}>
                {from}
              </button>
            ))}
          </div>
        )}
        <ThreadBar citation={`${slug}:${path}`} />
      </div>
    </ScrollArea>
  );
}

/** Reacts on the page itself (kumbukumbu#61): a react wakes nobody. */
function DocReacts({ residentId, path, residentName }: { residentId: string; path: string; residentName: string }) {
  const key = recordsKey(residentId, 'reacts', path);
  const reacts = useQuery({ queryKey: key, queryFn: () => api.documentReacts(residentId, path) });
  const vocabulary = useQuery({
    queryKey: soulKey(residentId, 'reacts-vocabulary'),
    queryFn: () => api.reactVocabulary(residentId),
    staleTime: 10 * 60_000,
  });
  const add = useAction(key);
  const meaning = new Map((vocabulary.data ?? []).map((v) => [v.emoji, v.meaning]));
  return (
    <div className={reactCss.row}>
      {(reacts.data ?? []).map((r) => (
        <span key={r.number} className={r.by === 'witness' ? reactCss.mine : reactCss.hers} title={meaning.get(r.emoji)}>
          {r.emoji} {r.by === 'witness' ? 'you' : residentName}
        </span>
      ))}
      <MenuTrigger>
        <Button className={reactCss.add} aria-label="React to this record">
          React
        </Button>
        <Popover className={reactCss.popover} placement="bottom start">
          <Menu className={reactCss.menu} aria-label="Reacts" onAction={(emoji) => void add.run(() => api.react(residentId, { kind: 'document', path }, String(emoji)).then(() => undefined))}>
            {(vocabulary.data ?? []).map((v) => (
              <MenuItem key={v.emoji} id={v.emoji} className={reactCss.item} textValue={v.meaning}>
                <span className={reactCss.emoji}>{v.emoji}</span>
                <span>{v.meaning}</span>
              </MenuItem>
            ))}
          </Menu>
        </Popover>
      </MenuTrigger>
    </div>
  );
}

/**
 * Her classification of the document, and his proposal (seshat#102,
 * #103): he proposes one of the declared domains or the common room
 * (`ProposeDomain`, shared with her records, kumbukumbu#135), and it
 * waits on her answer.
 */
function DocClass({ residentId, path, doc, name }: { residentId: string; path: string; doc: LibraryDocument; name: string }) {
  const c = doc.classification;
  const p = doc.proposal;
  return (
    <div className={css.meta}>
      {c ? `Domain: ${c.domain ? `${c.domain} (${whoseWords(c.person, name)})` : 'the common room'}, classified by ${name}` : `Not classified by ${name}: its domain is its birth`}
      {p && ` · ${proposedLine(p.domain, name)}`}{' '}
      <ProposeDomain residentId={residentId} name={name} again={!!p} send={(domain, whose, note) => api.proposeClassification(residentId, path, domain, whose, note)} />
    </div>
  );
}

// Kinds whose documents stay where they are (the old library's rule; the server says the rest).
const STAYS = new Set(['mail', 'feeds', 'correspondence', 'journal', 'memory', 'originals', 'scenes']);

/** Move to another path, and so another kind (seshat#39); remove a scratch or human document (seshat#33). */
function DocActions({ residentId, path, kind, onMoved, onRemoved }: { residentId: string; path: string; kind: string; onMoved: (to: string) => void; onRemoved: () => void }) {
  const [moving, setMoving] = useState(false);
  const [to, setTo] = useState(path);
  const [confirming, setConfirming] = useState(false);
  // One action for both: the line under them is the last one's refusal.
  const act = useAction(recordsKey(residentId));
  const move = () => void act.run(() => api.moveDocument(residentId, path, to.trim()).then((r) => onMoved(r.to)));
  const remove = () => void act.run(() => api.removeDocument(residentId, path).then(() => onRemoved()));
  const removable = kind === 'scratch' || kind === 'human';
  return (
    <>
      {!STAYS.has(kind) && (
        <button type="button" className={css.quiet} aria-expanded={moving} onClick={() => setMoving(!moving)}>
          Move
        </button>
      )}
      {removable && (
        <button type="button" className={css.quiet} onClick={() => (confirming ? remove() : setConfirming(true))} onBlur={() => setConfirming(false)}>
          {confirming ? 'Remove it for good' : 'Remove'}
        </button>
      )}
      {moving && (
        <span className={css.restore} style={{ flexBasis: '100%' }}>
          <input id="move-to" className={css.input} value={to} onChange={(e) => setTo(e.target.value)} aria-label="Move to" />
          <button type="button" className={css.action} disabled={!to.trim() || to.trim() === path || act.busy} onClick={move}>
            Move it
          </button>
        </span>
      )}
      {act.said && <span className={css.note}>{act.said.text}</span>}
    </>
  );
}
