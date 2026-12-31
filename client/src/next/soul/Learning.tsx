import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { CutoverRecord } from '../../api/types';
import { TurnRecord } from '../chat/TurnEvidence';
import { UNREADABLE } from '../chat/learning';
import { memoryKey } from '../records/keys';
import { ScrollArea } from '../shell/ScrollArea';
import { useSubject } from '../state/resident';
import { PageHead } from './NoteAction';
import * as css from './soul.css';

// Soul › Memory's two learning pages (client#54, client#56). Each reads
// its route once when it opens and never again while open: no stream
// announces a change to a turn's record or to the cutover, and a page
// read on open polls nothing. Neither writes.

/** A turn's whole learning record (`memory/turn/<turn_ref>`): the shared view, unfiltered. */
export function TurnPage({ turnRef, onBack }: { turnRef: string; onBack: () => void }) {
  const { id, name } = useSubject();
  return (
    <ScrollArea label={`Turn ${turnRef}`}>
      <div className={css.page}>
        <PageHead title={`Turn ${turnRef}`} lead={`What this turn of ${name}'s learned, and what retrieval did in it, as far as you can read it.`} onBack={onBack} />
        <section className={css.section} aria-label="The turn's learning record">
          <TurnRecord residentId={id} turnRef={turnRef} />
        </section>
      </div>
    </ScrollArea>
  );
}

const SHOWN = 50;

/** The cutover record (`memory/cutover`), its counts in words. */
export function CutoverPage({ onBack }: { onBack: () => void }) {
  const { id } = useSubject();
  const query = useQuery({
    queryKey: memoryKey(id, 'cutover'),
    queryFn: () => api.cutoverRecord(id),
    gcTime: 0,
    retry: false,
    refetchOnMount: 'always',
    refetchOnWindowFocus: false,
    refetchOnReconnect: false,
  });
  return (
    <ScrollArea label="The cutover record">
      <div className={css.page}>
        <PageHead title="The cutover record" lead="What the refold rebuilt from her recorded feedback, and the learned weights it set aside." onBack={onBack} />
        {query.isPending || query.isFetching ? (
          <p className={css.note}>Reading…</p>
        ) : query.isError ? (
          <p className={css.note}>{UNREADABLE}</p>
        ) : (
          <Cutover record={query.data} />
        )}
      </div>
    </ScrollArea>
  );
}

const n = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`;

function Cutover({ record }: { record: CutoverRecord }) {
  const [shown, setShown] = useState(SHOWN);
  const lost = record.not_reconstructed;
  const folded = record.turns > 0;
  return (
    <section className={css.section} aria-label="The cutover record">
      <p className={css.note}>These are read now. The refold is also what learns from each new turn, so its counts keep growing.</p>
      {folded ? (
        <>
          <p className={css.plain}>{n(record.turns, 'turn folded', 'turns folded')} so far.</p>
          <p className={css.plain}>
            {record.replayed} of them had feedback or a citation in her outputs: {record.live} live, {record.historical} from before feedback every turn, and {record.outputs_only} by her outputs alone.
          </p>
          <p className={css.plain}>{n(record.not_given, 'turn', 'turns')} with no feedback given.</p>
          <p className={css.plain}>{n(record.duplicates_skipped, 'duplicate feedback call', 'duplicate feedback calls')} skipped.</p>
          <p className={css.plain}>{n(record.unresolved_identity, 'turn', 'turns')} waiting on a citable identity.</p>
          <p className={css.plain}>{n(record.path_missing, 'return', 'returns')} with their path missing.</p>
          <p className={css.plain}>
            {n(record.use_citations, 'use-citation', 'use-citations')} and {n(record.turn_connections, 'turn connection', 'turn connections')} held.
          </p>
        </>
      ) : (
        <p className={css.plain}>The refold has folded no turns yet.</p>
      )}
      <h2 className={css.heading}>WHAT WAS SET ASIDE</h2>
      <p className={css.plain}>
        {n(record.set_aside, 'learned weight', 'learned weights')} in the older generation
        {folded && `, ${lost.length} of them not reconstructed`}.
      </p>
      {/* With no turns folded every set-aside weight would read as lost (client#56). */}
      {folded && lost.length > 0 && (
        <>
          {lost.slice(0, shown).map((w, i) => (
            <p key={i} className={css.meta}>
              #{w.from} → #{w.to}, was {w.w}
            </p>
          ))}
          {shown < lost.length && (
            <div className={css.buttons}>
              <button type="button" className={css.secondary} onClick={() => setShown(shown + SHOWN)}>
                Show more
              </button>
            </div>
          )}
        </>
      )}
    </section>
  );
}
