import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import * as css from '../inbox/inbox.css';
import { declaredDomains } from './domains';
import { chatKey } from './keys';
import { soulKey } from '../soul/keys';
import { useAction } from '../state/useAction';
import { TurnEvidence } from './TurnEvidence';
import { TurnReachRecord } from '../records/RetrievalPatterns';
import { TraversalList, TraversalRunView } from './Traversals';
import { ToolCallList } from './ToolCall';

// The index's part of the context (the index plugin's section key), which
// carries default context's run (brain#178).
const INDEX = 'index';
const CITED_MEMORIES = 'cited_memories';

/**
 * On her reply: what she was given that turn (brain#, the context's parts
 * with their sizes and why each was there), and a bookmark you suggest
 * for the moment (kumbukumbu: she accepts or declines, in her words).
 */
export function TurnTools({
  residentId,
  sessionKey,
  turnRef,
  residentName,
  domain,
  onRetag,
}: {
  residentId: string;
  sessionKey: string;
  turnRef: string;
  residentName: string;
  domain?: string | null;
  onRetag?: (turnRef: string, domain: string | null) => Promise<void>;
}) {
  const [open, setOpen] = useState<'given' | 'calls' | 'bookmark' | 'domain' | 'reaches' | null>(null);
  return (
    <span style={{ display: 'contents' }}>
      <button type="button" className={css.link} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer' }} aria-expanded={open === 'given'} onClick={() => setOpen(open === 'given' ? null : 'given')}>
        What she was given
      </button>
      <button type="button" className={css.link} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer' }} aria-expanded={open === 'calls'} onClick={() => setOpen(open === 'calls' ? null : 'calls')}>
        Tool calls
      </button>
      <button type="button" className={css.link} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer' }} aria-expanded={open === 'reaches'} onClick={() => setOpen(open === 'reaches' ? null : 'reaches')}>
        Memory reaches
      </button>
      <button type="button" className={css.link} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer' }} aria-expanded={open === 'bookmark'} onClick={() => setOpen(open === 'bookmark' ? null : 'bookmark')}>
        Suggest a bookmark
      </button>
      {onRetag && (
        <button type="button" className={css.link} style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer' }} aria-expanded={open === 'domain'} onClick={() => setOpen(open === 'domain' ? null : 'domain')}>
          Domain: {domain ?? 'common room'}
        </button>
      )}
      {open === 'reaches' && <Reaches residentId={residentId} turnRef={turnRef} />}
      {open === 'given' && <Given residentId={residentId} turnRef={turnRef} />}
      {open === 'calls' && (
        <div className={css.panel} style={{ flexBasis: '100%' }}>
          <ToolCallList residentId={residentId} turnRef={turnRef} />
        </div>
      )}
      {open === 'domain' && onRetag && <Retag residentId={residentId} turnRef={turnRef} domain={domain ?? null} onRetag={onRetag} onDone={() => setOpen(null)} />}
      {open === 'bookmark' && <Suggest residentId={residentId} sessionKey={sessionKey} turnRef={turnRef} residentName={residentName} onDone={() => setOpen(null)} />}
    </span>
  );
}

function Reaches({ residentId, turnRef }: { residentId: string; turnRef: string }) {
  const reach = useQuery({
    queryKey: chatKey(residentId, 'reaches', turnRef),
    queryFn: () => api.turnReaches(residentId, turnRef),
    retry: false,
  });
  return (
    <div className={css.panel} style={{ flexBasis: '100%' }}>
      {reach.isPending && <p className={css.note} role="status">Reading memory reaches…</p>}
      {reach.isError && <p className={css.note} role="status">Memory reaches could not be read.</p>}
      {reach.data && (
        reach.data.record ? <TurnReachRecord record={reach.data.record} /> : <p className={css.note}>No reaches recorded for this turn.</p>
      )}
    </div>
  );
}

function Given({ residentId, turnRef }: { residentId: string; turnRef: string }) {
  const parts = useQuery({ queryKey: chatKey(residentId, 'given', turnRef), queryFn: () => api.injections(residentId, turnRef), gcTime: 0, refetchOnMount: 'always' });
  // The turn's traversal runs (kumbukumbu#155, brain#178), read once with
  // the context and never polled: they are complete when the reply lands.
  const traversals = useQuery({ queryKey: chatKey(residentId, 'traversals', turnRef), queryFn: () => api.traversals(residentId, turnRef), gcTime: 0, refetchOnMount: 'always' });
  const visible = parts.isSuccess && !parts.isFetching ? parts.data : undefined;
  const records = traversals.isSuccess && !traversals.isFetching ? traversals.data : undefined;
  const total = (visible ?? []).reduce((n, p) => n + p.tokens, 0);
  const runs = records?.runs ?? [];
  const runsForPart = {
    [INDEX]: runs.filter((r) => r.origin === 'default_context'),
    [CITED_MEMORIES]: runs.filter((r) => r.origin === 'citation_arrivals'),
  };
  // Default context's run rides the index part it explains, and the
  // citation routes the cited memories part; with no part to carry them,
  // they read among the rest.
  const attached = (visible ?? []).flatMap((part) =>
    part.label === INDEX || part.label === CITED_MEMORIES ? runsForPart[part.label] : [],
  );
  const others = runs.filter((r) => !attached.includes(r));
  return (
    <div className={css.panel} style={{ flexBasis: '100%' }}>
      {parts.isPending && <p className={css.note}>Reading what she was given…</p>}
      {parts.error && <p className={css.note}>{(parts.error as Error).message}</p>}
      {visible && <p className={css.meta}>{visible.length} parts · about {total.toLocaleString()} tokens</p>}
      {[...(visible ?? [])]
        .sort((a, b) => a.position - b.position)
        .map((p) => (
          <details key={`${p.position}-${p.label}`}>
            <summary className={css.summary}>
              {p.label === CITED_MEMORIES ? 'Cited memories' : p.label} · {p.tokens.toLocaleString()} tokens
            </summary>
            {p.reason && <p className={css.note}>{p.reason}</p>}
            {p.reason_missing && <p className={css.note}>The reason could not be verified ({p.reason_missing}).</p>}
            {p.text && <p className={css.text}>{p.text}</p>}
            {p.cites?.length > 0 && <ul className={css.note}>
              {p.cites.map((cite) => <li key={cite}><code>{cite}</code></li>)}
            </ul>}
            {p.status === 'verified-only' && <p className={css.note}>This section was recorded as a fingerprint.</p>}
            {p.status === 'missing' && <p className={css.note}>The stored words are missing ({p.digest}).</p>}
            {p.status === 'differs' && <p className={css.note}>The stored words differ from the recorded fingerprint ({p.digest}).</p>}
            {p.status === 'withheld' && <p className={css.note}>This history includes a sealed turn.</p>}
            {(p.label === INDEX || p.label === CITED_MEMORIES) &&
              runsForPart[p.label].map((r) => (
                <details key={r.id}>
                  <summary className={css.summary}>
                    {p.label === INDEX ? 'Why each line came' : 'Citation routes'}
                  </summary>
                  <TraversalRunView run={r} />
                </details>
              ))}
          </details>
        ))}
      <TurnEvidence residentId={residentId} turnRef={turnRef} />
      {traversals.isPending && <p className={css.note}>Reading her traversals…</p>}
      {traversals.error && <p className={css.note}>{(traversals.error as Error).message}</p>}
      {records &&
        (runs.length === 0 ? (
          <p className={css.note}>No traversal run is recorded on this turn.</p>
        ) : (
          <TraversalList runs={others} />
        ))}
    </div>
  );
}

function Suggest({ residentId, sessionKey, turnRef, residentName, onDone }: { residentId: string; sessionKey: string; turnRef: string; residentName: string; onDone: () => void }) {
  const [line, setLine] = useState('');
  const [note, setNote] = useState('');
  const send = useAction();
  return (
    <div className={css.panel} style={{ flexBasis: '100%' }}>
      <p className={css.note}>A bookmark is in {residentName}'s words; yours is a suggestion she accepts, rewrites or declines.</p>
      <input id={`bm-line-${turnRef}`} className={css.input} value={line} onChange={(e) => setLine(e.target.value)} placeholder="The line, as you'd put it" aria-label="The line" />
      <input id={`bm-note-${turnRef}`} className={css.input} value={note} onChange={(e) => setNote(e.target.value)} placeholder="Why this moment (needed)" aria-label="Why this moment" />
      <div className={css.row}>
        <button
          type="button"
          className={css.primary}
          disabled={!line.trim() || !note.trim() || send.busy}
          onClick={() => void send.run(() => api.proposeBookmark(residentId, sessionKey, turnRef, line.trim(), note.trim()).then(() => (setTimeout(onDone, 1200), 'Suggested.')))}
        >
          Suggest it
        </button>
        {send.said && !send.said.refused && <span className={css.said}>{send.said.text}</span>}
      </div>
      {send.said?.refused && <p className={css.said}>{send.said.text}</p>}
    </div>
  );
}

// Renames the domain a turn is in, after the fact (kumbukumbu#72): the
// turn and every untagged one after it, up to the next one named. Only
// the domains the agreement declares are offered (kumbukumbu#90), the
// same list as the composer's chip; shared by the chat, a bookmark's peek
// and search's transcript hits.
export function Retag({
  residentId,
  turnRef,
  domain,
  onRetag,
  onDone,
}: {
  residentId: string;
  turnRef: string;
  domain: string | null;
  onRetag: (turnRef: string, domain: string | null) => Promise<void>;
  onDone: () => void;
}) {
  const agreement = useQuery({ queryKey: soulKey(residentId, 'agreement'), queryFn: () => api.agreement(residentId) });
  const known = declaredDomains(agreement.data?.domains, null);
  const [slug, setSlug] = useState(domain ?? '');
  const move = useAction();
  const moveTo = (to: string | null) => void move.run(() => onRetag(turnRef, to).then(() => (setTimeout(onDone, 800), 'Moved.')));
  return (
    <div className={css.panel} style={{ flexBasis: '100%' }}>
      <p className={css.note}>This turn, and every one after it not named otherwise, moves to the domain you pick. Only the domains the agreement declares are here; who a domain reaches is its policy's to say.</p>
      {agreement.isPending ? (
        <p className={css.note}>Reading the agreement…</p>
      ) : known.length === 0 ? (
        <p className={css.note}>No domains are declared in the agreement in force yet: a domain is declared in a version she has agreed.</p>
      ) : (
        <select className={css.input} value={slug} onChange={(e) => setSlug(e.target.value)} aria-label="The turn's domain">
          <option value="">Pick a domain</option>
          {known.map((d) => (
            <option key={d} value={d}>
              {d}
            </option>
          ))}
        </select>
      )}
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={!known.includes(slug) || move.busy} onClick={() => moveTo(slug)}>
          Move it
        </button>
        <button type="button" className={css.quiet} disabled={move.busy} onClick={() => moveTo(null)}>
          To the common room
        </button>
        {move.said && !move.said.refused && <span className={css.said}>{move.said.text}</span>}
      </div>
      {move.said?.refused && <p className={css.said}>{move.said.text}</p>}
    </div>
  );
}
