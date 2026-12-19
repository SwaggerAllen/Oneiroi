import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { ReachRecord, ReachSummary, RetrievalPatternCount } from '../../api/retrievalPatterns';
import * as css from '../inbox/inbox.css';

export function PatternCounts({ residentId, operator = false }: { residentId: string; operator?: boolean }) {
  const patterns = useQuery({
    queryKey: ['retrieval-patterns', operator ? 'operator' : 'witness', residentId],
    queryFn: () => (operator ? api.opsRetrievalPatterns(residentId) : api.retrievalPatterns(residentId)),
    retry: false,
  });

  if (patterns.isPending) return <p className={css.note} role="status">Reading retrieval patterns…</p>;
  if (patterns.isError) return <p className={css.note} role="status">Retrieval patterns could not be read.</p>;
  const { counts, summary, unproven_tools: unproven } = patterns.data;
  return (
    <section aria-label="Retrieval pattern counts">
      <Summary summary={summary} />
      {unproven.length > 0 && <p className={css.note}>Unproven tool coverage · {unproven.join(', ')}</p>}
      {counts.length === 0 ? (
        <p className={css.note}>No retrieval patterns recorded.</p>
      ) : (
        <details>
          <summary className={css.summary}>Count breakdown</summary>
          <ul>
            {counts.map((count, index) => <li key={index}><CountLine count={count} /></li>)}
          </ul>
        </details>
      )}
    </section>
  );
}

function CountLine({ count }: { count: RetrievalPatternCount }) {
  const labels = [
    count.day,
    count.conversation_kind,
    count.target_kind,
    count.class,
    count.outcome,
    count.via,
    count.version,
    count.unknown_reason,
    count.connection_type,
    count.hops === null ? null : `${count.hops} hops`,
    count.flag ? 'no-memory flag' : null,
  ].filter(Boolean);
  return <>{count.count.toLocaleString()} · {labels.join(' · ')}</>;
}

export function TurnReachRecord({ record }: { record: ReachRecord }) {
  return (
    <>
      <Summary summary={record.summary} />
      {record.distinct_target_upper_bound && (
        <p className={css.note}>Some targets are unidentified. The row count is an upper bound on distinct targets.</p>
      )}
      {record.rows.length > 0 && (
        <ul>
          {record.rows.map((row, index) => (
            <li key={row.citation ?? index}>
              {row.citation ? <code>{row.citation}</code> : row.target_kind ?? 'Unidentified target'}
              {' · '}{row.class}{' · '}{row.outcome}{' · '}{row.version}{' · first reached via '}{row.via}
              {row.shape.length > 0 && <> · {row.shape.join(' → ')}</>}
              {row.grain === 'session' && <> · whole-session identity</>}
              {row.unknown_reason && <> · {row.unknown_reason}</>}
              {row.connection && <> · {row.connection.label} ({row.connection.type}, {row.connection.hops} hop)</>}
            </li>
          ))}
        </ul>
      )}
      {record.markers.length > 0 && (
        <ul aria-label="Reach markers">
          {record.markers.map(({ tool, outcome }, index) => <li key={index}>{tool} · {outcome}</li>)}
        </ul>
      )}
      {record.filing_numbers.length > 0 && (
        <p className={css.note}>Not-found filings · {record.filing_numbers.map((number) => `#${number}`).join(', ')}</p>
      )}
    </>
  );
}

function Summary({ summary }: { summary: ReachSummary }) {
  return (
    <div aria-label="Retrieval summary">
      <p className={css.meta}>Misses (lower bound) · {summary.misses.toLocaleString()}</p>
      {summary.unknown_by_reason.length > 0 && (
        <ul aria-label="Unknown records by reason">
          {summary.unknown_by_reason.map(({ reason, count }) => <li key={reason ?? ''}>{reason ?? 'Unspecified'} · {count}</li>)}
        </ul>
      )}
      {summary.incomplete_by_tool.length > 0 && (
        <ul aria-label="Incomplete reaches by tool">
          {summary.incomplete_by_tool.map(({ tool, count }) => <li key={tool}>{tool} · {count}</li>)}
        </ul>
      )}
    </div>
  );
}
