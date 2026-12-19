import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api, RequestFailed, type ToolUseAudience } from '../../api/client';
import { soulKey } from '../soul/keys';
import * as css from './records.css';

export function ToolUse({ audience }: { audience: ToolUseAudience }) {
  const [open, setOpen] = useState(false);
  const title = audience === 'platform' ? 'Platform tool-use sums' : audience === 'household' ? 'Household tool-use sums' : 'Tool-use counts';
  return (
    <section aria-label={title}>
      <button type="button" className={css.folder} aria-expanded={open} onClick={() => setOpen(!open)}>
        <span className={css.folderName}>{title}</span>
      </button>
      {open && <Report audience={audience} />}
    </section>
  );
}

// Read a snapshot on opening. Never push a notice per call or share a
// cached report between readers. Agreement notices invalidate her read.
function Report({ audience }: { audience: ToolUseAudience }) {
  const [filter, setFilter] = useState('');
  const report = useQuery({
    queryKey: typeof audience === 'string' ? ['tool-use', audience] : soulKey(audience.resident, 'agreement', 'tool-use'),
    queryFn: () => api.toolUse(audience),
    retry: false,
    gcTime: 0,
  });
  if (report.isFetching) return <p role="status">Reading counts…</p>;
  if (report.isError && typeof audience !== 'string' && report.error instanceof RequestFailed && report.error.status === 403) {
    return <p role="status">Your agreement does not give you this read.</p>;
  }
  const rows = report.data?.counts.filter((r) => [r.period, r.family, r.action, r.kind, r.outcome, r.turn_kind, r.model].join(' ').toLowerCase().includes(filter.trim().toLowerCase()));
  return (
    <>
      {audience === 'platform' && <p className={css.note}>Anonymized sums have no direct resident or household identifiers. With few residents, you may still infer whose counts these are.</p>}
      <button type="button" className={css.quiet} onClick={() => void report.refetch()}>Refresh counts</button>
      {report.isError ? <p role="alert">Counts could not be read.</p> : (
        <>
          <p className={css.note}>UTC days and older monthly totals. Only participating residents are included.</p>
          <label>Filter counts <input type="search" value={filter} onChange={(e) => setFilter(e.target.value)} /></label>
          {rows?.length ? <ul>{rows.map((r) => (
            <li key={JSON.stringify(r)}>
              <strong>{r.calls.toLocaleString()} · {r.family} {r.action}</strong>
              <p className={css.note}>{r.period} · {r.kind} · {r.outcome} · {r.turn_kind} · {r.model === 'unrecorded' ? 'model unrecorded' : r.model}</p>
            </li>
          ))}</ul> : <p className={css.note}>No matching tool calls.</p>}
        </>
      )}
    </>
  );
}
