import { useState } from 'react';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAction } from '../state/useAction';
import { useQueueSpace } from './queueSpace';
import { isPrCitation, mergeWait, type Names } from './queueText';

type Review = { act_id: string; artifact: string | null; awaiting_merge?: boolean; waived_by?: string | null; status: string; type: string; action: string | null };

/**
 * A pull request attached to a merge's review (sunna#139): in place of
 * an open slot, or of a document named by mistake (task #12, 2026-12-04),
 * before the decision or while an approval waits on its merge. A pull
 * request that has merged already settles the waiting review at once.
 * The field takes `github:pr/<n>` or the pull request's address, and
 * nothing else is sent.
 */
export function AttachPr({ task, a }: { task: number; a: Review }) {
  const { key, api: qa } = useQueueSpace();
  const act = useAction(key);
  const named = isPrCitation(a.artifact);
  const [pr, setPr] = useState('');
  const given = pr.trim();
  const attach = () =>
    void act.run(
      () =>
        qa.queueMove(task, a.act_id, 'attach_pr', { artifact: given }).then(() => {
          setPr('');
          return a.awaiting_merge ? `${given} is attached; it settles when it has merged.` : `${given} is attached to ${a.act_id}.`;
        }),
      key,
    );
  return (
    <div className={css.column} aria-label="Attach the PR">
      <Field label={named ? `Replace ${a.artifact} with (github:pr/<n> or its address)` : 'The pull request (github:pr/<n> or its address)'} value={pr} onChange={(e) => setPr(e.target.value)} placeholder="github:pr/179" />
      {given !== '' && !isPrCitation(given) && <span className={css.meta}>That is not a pull request: github:pr/179, or https://github.com/owner/repo/pull/179.</span>}
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || !isPrCitation(given) || given === a.artifact} onClick={attach}>
          {named ? 'Replace the PR' : 'Attach the PR'}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** An approved (or waived, sunna#180) merge's review waiting (sunna#118, #140): the line, and the attach right there when it can't see what it waits for. */
export function MergeWaiting({ task, a, names }: { task: number; a: Review; names?: Names }) {
  const line = mergeWait(a, names);
  if (!line) return null;
  return (
    <div className={css.column}>
      <p className={isPrCitation(a.artifact) ? css.note : css.refused}>{line}</p>
      {!isPrCitation(a.artifact) && <AttachPr task={task} a={a} />}
    </div>
  );
}
