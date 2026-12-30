import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { TurnLearning } from '../../api/types';
import * as css from '../inbox/inbox.css';
import { memoryKey } from '../records/keys';
import { useTabHref } from '../state/nav';
import { bookmarkNumber, duplicatesLine, endpoint, failureWords, isAbsent, provenanceWords, readingWords, ABSENT } from './learning';

type Props = { residentId: string; turnRef: string; target?: string };
type Fact = TurnLearning['facts'][number];
type Origin = NonNullable<NonNullable<Fact['evidence']>['origins']>[number];

// The shared turn-evidence view (client#55): chat's Memory evidence, Use's
// Latest turn evidence (narrowed to one target) and the turn's page
// (client#54, unfiltered). One account-scoped read each time it opens,
// never kept between openings and never polled. Never display cached
// evidence while a fresh check is pending, or after a refusal.
export function TurnEvidence(props: Props) {
  const [open, setOpen] = useState(false);
  const linkTo = useTabHref();
  return (
    <details onToggle={(event) => setOpen(event.currentTarget.open)} style={{ overflowWrap: 'anywhere' }}>
      <summary className={css.summary}>{props.target ? 'Latest turn evidence' : 'Memory evidence'}</summary>
      {open && (
        <>
          <TurnRecord {...props} />
          <p className={css.note}>
            <a href={linkTo({ tab: 'soul', path: `memory/turn/${props.turnRef}` })}>The whole record</a>
          </p>
        </>
      )}
    </details>
  );
}

const source = (value: string) => ({ both: 'feedback and output', text: 'output', list: 'feedback' })[value] ?? value;
const when = (iso: string) => new Date(iso).toLocaleString();

/** A record named in the turn: a bookmark links to its page in Memory; any other is its citation, whole and unlinked. */
function Cite({ value }: { value: string | number }) {
  const linkTo = useTabHref();
  const n = bookmarkNumber(value);
  return n ? <a href={linkTo({ tab: 'soul', path: `memory/${n}` })}>{endpoint(value)}</a> : <>{endpoint(value)}</>;
}

function pathText(path: Origin['path']) {
  if (path == null) return 'path not recorded';
  if (!path.length) return 'empty path';
  return path.map((hop) => [
    hop.from != null && endpoint(hop.from), hop.label || hop.type, hop.to != null && endpoint(hop.to),
  ].filter(Boolean).join(' → ')).join(' · ');
}

function FactView({ fact }: { fact: Fact }) {
  const e = fact.evidence;
  if (e?.routes?.length) {
    return e.routes.map((route, i) => (
      <FactView key={i} fact={{ target: fact.target, stage: fact.stage, ...route }} />
    ));
  }
  const budget = e?.budget;
  return (
    <div className={css.thread}>
      <p className={css.note}><strong>{fact.stage}</strong> via {fact.via} · <time dateTime={fact.at}>{fact.at}</time></p>
      {e && <p className={css.meta}>{[
        e.revision != null && `Revision ${e.revision}`,
        e.pinned != null && (e.pinned ? 'Pinned' : 'Unpinned'),
        e.pinned_at && `Pinned ${e.pinned_at}`,
        e.pinned_at === null && 'Unpinned',
        e.requested && `Requested ${e.requested}`,
        e.path && `Opened ${e.path}`,
        e.pin && `Historical pin ${e.pin}`,
        e.anchor && `Anchor ${e.anchor}`,
        e.span?.length && `Span ${e.span.join(', ')}`,
        e.lineage && `Lineage ${e.lineage}`,
        e.score != null && `Score ${e.score}`,
        e.deduplicated && 'Deduplicated',
      ].filter(Boolean).join(' · ')}</p>}
      {budget && <p className={css.note}>{budget.outcome} · {budget.spent} of {budget.tokens} estimated tokens · {budget.lines} line limit</p>}
      {e?.origins?.map((o, i) => (
        <p key={i} className={css.note}>
          {[
            o.origin, o.person, o.topic, o.alias, o.target,
            o.pin && `Historical pin ${o.pin}`,
            o.anchor && `Anchor ${o.anchor}`,
            o.weight != null && `weight ${o.weight}`,
            pathText(o.path),
          ].filter(Boolean).join(' · ')}
        </p>
      ))}
    </div>
  );
}

/** The turn's record, read once on open: its states, then the view. */
export function TurnRecord({ residentId, turnRef, target }: Props) {
  const query = useQuery({
    queryKey: memoryKey(residentId, 'turn', turnRef),
    queryFn: () => api.turnLearning(residentId, turnRef),
    gcTime: 0,
    retry: false,
    refetchOnMount: 'always',
    // Read on open, never again while open (client#54).
    refetchOnWindowFocus: false,
    refetchOnReconnect: false,
  });
  if (query.isPending || query.isFetching) return <p className={css.note}>Reading the turn…</p>;
  // A refusal shows nothing of an earlier read (client#54).
  if (query.isError) return <p className={css.note}>{failureWords(query.error)}</p>;
  // Judged on the whole answer, before Use narrows it, and never naming the run.
  if (isAbsent(query.data)) return <p className={css.note}>{ABSENT}</p>;
  return <RecordView record={query.data} turnRef={turnRef} target={target} />;
}

function RecordView({ record, turnRef, target }: { record: TurnLearning; turnRef: string; target?: string }) {
  const linkTo = useTabHref();
  const facts = new Map<string, Fact[]>();
  for (const f of record.facts) {
    if (target && f.target !== target) continue;
    const items = facts.get(f.target) ?? [];
    items.push(f);
    facts.set(f.target, items);
  }
  const citations = new Set(record.cited?.map((c) => c.target));
  const changes = record.changes?.filter((c) => !target || endpoint(c.from) === target || endpoint(c.to) === target);
  // The turn's whole-turn lines show only on the whole record; Use keeps one target's part (client#55 Where).
  const whole = !target;
  const failure = whole ? record.settlement_failure : undefined;
  const duplicates = whole ? duplicatesLine(record.duplicates) : null;
  return (
    <div className={css.panel}>
      <p className={css.meta}>{record.identity ?? turnRef}</p>
      {whole && record.at && <p className={css.meta}>Recorded <time dateTime={record.at}>{when(record.at)}</time></p>}
      {record.reading != null && (
        <p className={css.note}>Feedback · {readingWords(record.reading)}{record.provenance != null && ` · ${provenanceWords(record.provenance)}`}</p>
      )}
      {duplicates && <p className={css.note}>{duplicates}</p>}
      {whole && record.refused?.map((r, i) => (
        <p key={i} className={css.note}>Refused · {r.name} · {r.reason}</p>
      ))}
      {failure && (
        <div className={css.thread}>
          <p className={css.note}>Her feedback could not be settled{failure.reason != null && ` · ${failure.reason}`}</p>
          <p className={css.meta}>
            {failure.failed_at && <>Failed <time dateTime={failure.failed_at}>{when(failure.failed_at)}</time> · </>}
            {failure.resolved_at ? <>Resolved <time dateTime={failure.resolved_at}>{when(failure.resolved_at)}</time>{failure.how && ` · ${failure.how}`}</> : 'Not resolved since'}
          </p>
        </div>
      )}
      {record.used?.filter((u) => (!target || u.target === target) && !citations.has(u.target)).map((u) => (
        <p key={u.target} className={css.note}>Used · <Cite value={u.target} /> · {source(u.source)}</p>
      ))}
      {record.cited?.filter((c) => !target || c.target === target).map((c) => (
        <p key={c.target} className={css.note}>Use citation · <Cite value={c.target} /> · {source(c.source)}</p>
      ))}
      {changes?.length === 0 && <p className={css.note}>No weight changes recorded.</p>}
      {changes?.map((c, i) => (
        <p key={i} className={css.note}><Cite value={c.from} /> → <Cite value={c.to} /> · {c.step} · {c.before ?? 'none'} → {c.after ?? 'none'}</p>
      ))}
      {record.missing?.filter((m) => !target || (!m.target && !m.targets) || m.target === target || m.targets?.includes(target)).map((m, i) => (
        <p key={i} className={css.note}>{m.kind.replaceAll('_', ' ')} {m.target ?? (m.targets && (target ?? m.targets.join(', ')))}</p>
      ))}
      {Object.entries(record.returned ?? {}).map(([ref, origin]) => {
        if ((target && ref !== target) || facts.get(ref)?.some((f) => f.evidence?.origins?.length)) return null;
        const paths = record.paths?.[ref];
        return <p key={ref} className={css.note}><Cite value={ref} /> · {origin} · {paths ? paths.map(pathText).join(' / ') : 'path not recorded'}</p>;
      })}
      {Array.from(facts, ([ref, rows]) => (
        <details key={ref} open={!!target}>
          <summary className={css.summary}>{ref} · {rows.map((row) => row.stage).join(' · ')}</summary>
          {/* A bookmark links to its page here, never inside the summary, whose click is the toggle (client#55 Links). */}
          {bookmarkNumber(ref) && <p className={css.note}>Its page · <Cite value={ref} /></p>}
          {rows.map((row, i) => <FactView key={i} fact={row} />)}
        </details>
      ))}
      {record.session_key && (
        <p className={css.note}>
          <a href={linkTo({ tab: 'chat', path: `turn/${record.session_key}/${record.turn_ref}` })}>Open the turn in chat ›</a>
        </p>
      )}
    </div>
  );
}
