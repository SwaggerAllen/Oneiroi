import { useState } from 'react';
import type { QueueActivity } from '../../api/types';
import { actName, nameOf, type Names } from './queueText';
import { LAYERS_AFTER_OPEN, layerLineWords, layerRange, stepView } from './actionList';
import { QueueCopy } from './SpaceCopy';
import * as w from './work.css';

/**
 * The layers as the mock's compact list (client#85): one line a layer,
 * or one a step where a layer has several; the open layer bold; the open
 * layer and the four after it shown, the rest folded into one line with
 * show N; the finished layers before the open one folded into one line
 * too ("1–4 · done · show"). With nothing open, every layer but the last
 * reads as finished. Each line opens its step, and is read as "layer 3 of
 * 10, review, Andrew, waiting, gate"; each step line carries its step's
 * copy control beside it, the fold lines none.
 */
export function LayerList({ layers, open, names, onOpen }: { layers: QueueActivity[][]; open: number | null; names: Names; onOpen: (id: string) => void }) {
  const [early, setEarly] = useState(false);
  const [late, setLate] = useState(false);
  const total = layers.length;
  const at = open ?? Math.max(total - 1, 0);
  const until = late ? total : Math.min(total, at + 1 + LAYERS_AFTER_OPEN);
  const from = early ? 0 : at;
  return (
    <ol className={w.layerList} aria-label="Layers">
      {!early && at > 0 && (
        <li>
          <button type="button" className={w.layerFold} aria-expanded={false} onClick={() => setEarly(true)}>
            {layerRange(1, at)} · done · show
          </button>
        </li>
      )}
      {layers.slice(from, until).flatMap((layer, k) => {
        const i = from + k;
        return layer.map((a) => (
          <li key={a.act_id} className={w.layerRow}>
            <button
              type="button"
              className={i === open ? w.layerLineOpen : w.layerLine}
              aria-label={`layer ${i + 1} of ${total}, ${a.type}, ${nameOf(names, a.assignee)}, ${stepView(a)}${a.type === 'review' && a.gated ? ', gate' : ''}: ${a.act_id} ${actName(a)}`}
              onClick={() => onOpen(a.act_id)}
            >
              {layerLineWords(a, names)}
            </button>
            {/* Its step's citation, beside the line and never inside it (client#71, client#72). */}
            <QueueCopy kind="step" target={a.act_id} />
          </li>
        ));
      })}
      {until < total && (
        <li>
          <button type="button" className={w.layerFold} aria-expanded={false} onClick={() => setLate(true)}>
            {layerRange(until + 1, total)} · show {total - until}
          </button>
        </li>
      )}
    </ol>
  );
}
