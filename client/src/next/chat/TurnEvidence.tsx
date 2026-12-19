import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { TurnLearning } from '../../api/types';
import * as css from '../inbox/inbox.css';
import { memoryKey } from '../records/keys';

type Props = { residentId: string; turnRef: string; target?: string };
type Fact = TurnLearning['facts'][number];
type Origin = NonNullable<NonNullable<Fact['evidence']>['origins']>[number];

// One account-scoped read on expansion. Never display cached evidence
// while a fresh check is pending, or after a refusal.
export function TurnEvidence(props: Props) {
  const [open, setOpen] = useState(false);
  return (
    <details onToggle={(event) => setOpen(event.currentTarget.open)} style={{ overflowWrap: 'anywhere' }}>
      <summary className={css.summary}>{props.target ? 'Latest turn evidence' : 'Memory evidence'}</summary>
      {open && <Evidence {...props} />}
    </details>
  );
}

const source = (value: string) => ({ both: 'feedback and output', text: 'output', list: 'feedback' })[value] ?? value;
// A numeric endpoint is a historical bookmark number (kumbukumbu#220).
const endpoint = (value: string | number) => typeof value === 'number' ? `bookmark/${value}` : value;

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

function Evidence({ residentId, turnRef, target }: Props) {
  const query = useQuery({
    queryKey: memoryKey(residentId, 'turn', turnRef),
    queryFn: () => api.turnLearning(residentId, turnRef),
    gcTime: 0,
    retry: false,
    refetchOnMount: 'always',
  });
  if (query.isPending || query.isFetching) return <p className={css.note}>Reading the turn…</p>;
  if (query.isError) return <p className={css.note}>No record available.</p>;
  const record = query.data;
  const facts = new Map<string, Fact[]>();
  for (const f of record.facts) {
    if (target && f.target !== target) continue;
    const items = facts.get(f.target) ?? [];
    items.push(f);
    facts.set(f.target, items);
  }
  const citations = new Set(record.cited?.map((c) => c.target));
  const changes = record.changes?.filter((c) => !target || endpoint(c.from) === target || endpoint(c.to) === target);
  return (
    <div className={css.panel}>
      <p className={css.meta}>{record.identity ?? turnRef}</p>
      {record.reading && <p className={css.note}>Feedback · {record.reading}{record.provenance && ` · ${record.provenance}`}</p>}
      {Array.from(facts, ([ref, rows]) => (
        <details key={ref} open={!!target}>
          <summary className={css.summary}>{ref} · {rows.map((row) => row.stage).join(' · ')}</summary>
          {rows.map((row, i) => <FactView key={i} fact={row} />)}
        </details>
      ))}
      {Object.entries(record.returned ?? {}).map(([ref, origin]) => {
        if ((target && ref !== target) || facts.get(ref)?.some((f) => f.evidence?.origins?.length)) return null;
        const paths = record.paths?.[ref];
        return <p key={ref} className={css.note}>{ref} · {origin} · {paths ? paths.map(pathText).join(' / ') : 'path not recorded'}</p>;
      })}
      {record.used?.filter((u) => (!target || u.target === target) && !citations.has(u.target)).map((u) => (
        <p key={u.target} className={css.note}>Used · {u.target} · {source(u.source)}</p>
      ))}
      {record.cited?.filter((c) => !target || c.target === target).map((c) => (
        <p key={c.target} className={css.note}>Use citation · {c.target} · {source(c.source)}</p>
      ))}
      {record.missing?.filter((m) => !target || (!m.target && !m.targets) || m.target === target || m.targets?.includes(target)).map((m, i) => (
        <p key={i} className={css.note}>{m.kind.replaceAll('_', ' ')} {m.target ?? (m.targets && (target ?? m.targets.join(', ')))}</p>
      ))}
      {changes?.length === 0 && <p className={css.note}>No weight changes recorded.</p>}
      {changes?.map((c, i) => (
        <p key={i} className={css.note}>{endpoint(c.from)} → {endpoint(c.to)} · {c.step} · {c.before ?? 'none'} → {c.after ?? 'none'}</p>
      ))}
    </div>
  );
}
