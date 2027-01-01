import { useState } from 'react';
import { Field, Said } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAction } from '../state/useAction';
import { useQueueSpace } from './queueSpace';
import { isPrCitation, mergeWait, prStored, PR_SPELLINGS, type Names } from './queueText';

type Review = { act_id: string; artifact: string | null; awaiting_merge?: boolean; waived_by?: string | null; status: string; type: string; action: string | null };

/**
 * A pull request attached to a merge's review (sunna#139): in place of
 * an open slot, or of a document named by mistake (task #12, 2026-12-04),
 * before the decision or while an approval waits on its merge. A pull
 * request that has merged already settles the waiting review at once.
 * The field takes all three spellings (sunna#212): the code scope's
 * `github/<owner>/<repo>:pr/<n>`, the pull request's address, and the
 * legacy `github:pr/<n>`; nothing else is sent. It shows the full form it
 * is stored as when the client can compute it; the legacy form names the
 * platform's repository, which only the server knows, so its stored form
 * is the review's artifact as read after the attach.
 */
export function AttachPr({ task, a }: { task: number; a: Review }) {
  const { key, api: qa } = useQueueSpace();
  const act = useAction(key);
  const named = isPrCitation(a.artifact);
  const [pr, setPr] = useState('');
  const given = pr.trim();
  const stored = prStored(given);
  const attach = () =>
    void act.run(
      () =>
        qa.queueMove(task, a.act_id, 'attach_pr', { artifact: given }).then(() => {
          setPr('');
          const as = stored && stored !== given ? `, stored as ${stored}` : '';
          return a.awaiting_merge ? `${given} is attached${as}; it settles when it has merged.` : `${given} is attached to ${a.act_id}${as}.`;
        }),
      key,
    );
  return (
    <div className={css.column} aria-label="Attach the PR">
      <Field label={named ? `Replace ${a.artifact} with (${PR_SPELLINGS})` : `The pull request (${PR_SPELLINGS})`} value={pr} onChange={(e) => setPr(e.target.value)} placeholder="github/owner/repo:pr/179" />
      {given !== '' && !isPrCitation(given) && <span className={css.meta}>That is not a pull request: github/owner/repo:pr/179, https://github.com/owner/repo/pull/179, or github:pr/179.</span>}
      {isPrCitation(given) && <span className={css.meta}>{stored ? `Stored as ${stored}.` : "Stored in its full form, github/<owner>/<repo>:pr/<n>, with the platform's repository."}</span>}
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={act.busy || !isPrCitation(given) || given === a.artifact || (!!stored && stored === a.artifact)} onClick={attach}>
          {named ? 'Replace the PR' : 'Attach the PR'}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** An approved (or waived, sunna#180) merge's review waiting (sunna#118, #140): the line, and, when the caller's list offers it (`attach`, client#53), the attach right there when it can't see what it waits for. */
export function MergeWaiting({ task, a, names, attach = false }: { task: number; a: Review; names?: Names; attach?: boolean }) {
  const line = mergeWait(a, names);
  if (!line) return null;
  return (
    <div className={css.column}>
      <p className={isPrCitation(a.artifact) ? css.note : css.refused}>{line}</p>
      {attach && !isPrCitation(a.artifact) && <AttachPr task={task} a={a} />}
    </div>
  );
}
