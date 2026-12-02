import { Confirm } from '../settings/common';
import * as css from '../settings/settings.css';
import { laterWorkWords, ownLayerVerdict, reopenVerdict } from './queueText';

type Placed = { act_id: string; status: string; awaiting_merge?: boolean };

/**
 * Move to its own layer (sunna#131; the witness, 2026-12-01, task #22: a
 * promote ran beside the draft it shared): the activity out of its
 * layer into a new one directly after it, for the task's owner and a
 * witness. Where the move is not allowed it is shown disabled, with the
 * check that refuses it; the confirm says later work returns to waiting.
 * It takes the note the moves share.
 */
export function OwnLayerMove({ layers, actId, taskOpen, note, busy, onMove }: { layers: Placed[][]; actId: string; taskOpen: boolean; note: string; busy: boolean; onMove: () => void }) {
  const verdict = ownLayerVerdict(layers, actId, taskOpen);
  if (!verdict.ok)
    return (
      <div className={css.row}>
        <button type="button" className={css.quiet} disabled aria-describedby={`own-layer-${actId}`}>
          Move to its own layer
        </button>
        <span id={`own-layer-${actId}`} className={css.meta}>
          Not now: {verdict.why}.
        </span>
      </div>
    );
  return (
    <div className={css.row}>
      <Confirm label="Move to its own layer" confirm={`Move it into a layer of its own, after its own? ${laterWorkWords(layers, actId)}`} disabled={busy || !note.trim()} onConfirm={onMove} />
      {!note.trim() && <span className={css.meta}>Say why in the note first.</span>}
    </div>
  );
}

/**
 * Reopen a done or skipped activity (sunna#116, #132): while nothing in a
 * later layer has finished or been decided. Later work taken, blocked or
 * failed returns to waiting, and the confirm says so.
 */
export function ReopenFinished({ layers, actId, note, busy, onReopen }: { layers: Placed[][]; actId: string; note: string; busy: boolean; onReopen: () => void }) {
  const verdict = reopenVerdict(layers, actId);
  if (!verdict.ok)
    return (
      <div className={css.row}>
        <button type="button" className={css.quiet} disabled aria-describedby={`reopen-${actId}`}>
          Reopen
        </button>
        <span id={`reopen-${actId}`} className={css.meta}>
          Not now: {verdict.why}.
        </span>
      </div>
    );
  return (
    <div className={css.row}>
      <Confirm label="Reopen" confirm={`Reopen it? ${laterWorkWords(layers, actId)}`} disabled={busy || !note.trim()} onConfirm={onReopen} />
      {!note.trim() && <span className={css.meta}>Say why in the note first.</span>}
    </div>
  );
}
