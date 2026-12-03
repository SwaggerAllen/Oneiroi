import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { OpsResident, SnapshotRebuild, SnapshotVerify } from '../../api/types';
import { operatorKey } from './keys';
import { foldLine, matchLine, rebuildLine, snapshotLine } from './logic';
import { Card, Confirm, SaidLine } from './parts';
import { useOp } from './useOp';
import * as css from './operator.css';

/**
 * Each resident's snapshot (client#25; Andrew, 2026-12-03: "a button I
 * can hit per resident from the operator UI. Verify mode would be nice
 * as well"). The list is every resident on the platform
 * (`GET /v1/ops/residents`; Andrew: "we'll need something platform
 * wide"), by household then name.
 */
export function Residents() {
  const residents = useQuery({ queryKey: operatorKey('residents'), queryFn: api.opsResidents });
  const list = residents.data?.residents ?? [];
  return (
    <Card title={`RESIDENTS · ${list.length}`} label="Residents">
      <p className={css.note}>
        Verify folds her whole stream in memory and compares it with the saved snapshot; it writes nothing. Rebuild discards the snapshot without reading it, folds the
        stream, records a fresh one at the head and restarts her aggregate, so her next command starts from it. Both say shapes and sizes, never her words.
      </p>
      {residents.isPending && <p className={css.note}>Reading…</p>}
      {residents.isError && <p className={css.refused}>The residents could not be read.</p>}
      {list.map((r) => (
        <ResidentRow key={r.id} r={r} />
      ))}
    </Card>
  );
}

function ResidentRow({ r }: { r: OpsResident }) {
  const op = useOp();
  const [verified, setVerified] = useState<SnapshotVerify | null>(null);
  const [rebuilt, setRebuilt] = useState<SnapshotRebuild | null>(null);
  const verify = () => {
    setVerified(null);
    setRebuilt(null);
    void op.run(() => api.verifySnapshot(r.id).then(setVerified));
  };
  const rebuild = () => {
    setVerified(null);
    setRebuilt(null);
    void op.run(() => api.rebuildSnapshot(r.id).then(setRebuilt));
  };
  return (
    <div className={css.failure} aria-label={r.name} role="group">
      <div className={css.row} style={{ borderBottom: 'none', padding: 0 }}>
        <span className={css.stack}>
          <span>{r.name}</span>
          <span className={css.note}>
            {r.household ?? 'No household'} · {r.witness ? `witnessed by ${r.witness}` : 'no witness'}
            {r.snapshotted ? '' : ' · not snapshotted'}
          </span>
          <span className={css.mono}>{r.id}</span>
        </span>
        <span className={css.inline}>
          <button type="button" className={css.button} disabled={op.busy} onClick={verify}>
            Verify snapshot
          </button>
          <Confirm label="Rebuild snapshot" confirm={`Rebuild ${r.name}'s snapshot`} disabled={op.busy} onConfirm={rebuild} />
        </span>
      </div>
      {op.busy && <p className={css.note}>Folding her stream…</p>}
      {verified && <Verified v={verified} />}
      {rebuilt && <Rebuilt r={rebuilt} />}
      <SaidLine said={op.said} />
    </div>
  );
}

/** A verify's answer, plainly: the snapshot, whether it matches, each difference, and the fold. */
export function Verified({ v }: { v: SnapshotVerify }) {
  return (
    <div className={css.detail} role="status" aria-label="Verified">
      <ul className={css.lines}>
        <li>{snapshotLine(v.snapshot)}</li>
        <li>{matchLine(v)}</li>
        <li className={css.mono}>{foldLine(v.events_folded, v.ms, v.head)}</li>
      </ul>
      {v.differences.length > 0 && (
        <ul className={css.logged} aria-label="Differences">
          {v.differences.map((d) => (
            <li key={d.field}>
              <span className={css.mono}>{d.field}</span> {d.detail}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/** A rebuild's answer: the previous version and the recorded one, and the fold. */
export function Rebuilt({ r }: { r: SnapshotRebuild }) {
  return (
    <div className={css.detail} role="status" aria-label="Rebuilt">
      <ul className={css.lines}>
        <li>Rebuilt: {rebuildLine(r)}</li>
        <li className={css.mono}>{foldLine(r.events_folded, r.ms)}</li>
      </ul>
    </div>
  );
}
