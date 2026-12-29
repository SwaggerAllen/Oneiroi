import { useState } from 'react';
import type { QueueAction, QueueActivity, QueueMerge, QueueMergeFact, QueueOverview, QueueQuestion, QueueRangeDiff, QueueReset, QueueResetSeen, QueueTaskPage } from '../../api/types';
import { draftKey, useDraft } from '../state/drafts';
import type { Said as SaidValue } from '../state/useAction';
import { Confirm, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { actName, factHeading, factLines, glyph, historyLine, nameOf, removedBy, resetLine, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import { ActionButton, Reasons } from './actions';
import { reasonLines } from './actionList';
import { useWorkNav, workPath } from './workRoutes';
import { WorkBack } from './WorkBack';
import * as w from './work.css';

// Task #56 (sunna#198 to #207): the merge pass's facts beside
// resolve-conflicts, the resolution range-diff, the witness's two reset
// buttons, the resets' inventory, and a step a reset removed.

const when = (iso: string) => new Date(iso).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

/** One return, refusal or re-run (sunna#201, #204): its heading, the server's line as given, and its particulars. */
export function MergeFact({ f }: { f: QueueMergeFact }) {
  return (
    <div className={css.column} aria-label={factHeading(f)}>
      <p className={css.subheading}>
        {factHeading(f)}
        <span className={css.meta}> · {when(f.at)}</span>
      </p>
      {f.words && <p className={css.text}>{f.words}</p>}
      {factLines(f).map((line) => (
        <span key={line} className={css.meta}>
          {line}
        </span>
      ))}
    </div>
  );
}

/**
 * The merge pass beside resolve-conflicts (sunna#201 to #204): the
 * latest return, refusal or re-run, the bounce count, and an escalated
 * pull request with the witness's question beside it; every fact below,
 * oldest first. A pull request whose checks are still running shows no
 * return: that is a refusal, never a return.
 */
export function MergeFacts({ merge, layers, questions, task, all = true }: { merge: QueueMerge; layers: QueueActivity[][]; questions: QueueQuestion[]; task: number; all?: boolean }) {
  const nav = useWorkNav();
  const resolve = layers.flat().find((a) => a.type === 'resolve-conflicts');
  // The witness's question is the one whose citation the escalation names (sunna#197, #203); the platform asked it.
  const question = merge.escalation ? questions.find((q) => q.citation === merge.escalation) : undefined;
  return (
    <div className={css.column} aria-label="The merge pass">
      <p className={css.meta}>
        {resolve ? `Beside ${resolve.act_id} ${actName(resolve)} · ` : ''}Bounce count {merge.bounces}
      </p>
      {merge.latest ? <MergeFact f={merge.latest} /> : <p className={css.note}>Nothing returned, refused or re-run yet.</p>}
      {merge.escalated && (
        <p className={css.refused}>
          Escalated to the witness: it is out of the merge pass until his answer releases it for another try; withdrawn unanswered, it stays escalated for him to handle by hand.
          {merge.escalation && (
            <>
              {' '}
              <button type="button" className={css.linkButton} onClick={() => nav(workPath.activity(task, merge.escalation as string))}>
                The witness's question, {merge.escalation}
                {question?.decision ? `: ${question.decision}` : ''} ›
              </button>
            </>
          )}
        </p>
      )}
      {all && merge.facts.length > 1 && (
        <details>
          <summary className={css.meta}>Every return, refusal and re-run · {merge.facts.length}</summary>
          <div className={css.column}>
            {merge.facts.map((f, i) => (
              <MergeFact key={`${f.at}-${i}`} f={f} />
            ))}
          </div>
        </details>
      )}
    </div>
  );
}

/** The resolution range-diff (sunna#202): the old base and approved head against the new base and head, the review's main evidence after a return. */
export function RangeDiff({ diff }: { diff: QueueRangeDiff }) {
  return (
    <section className={css.card} aria-label="The resolution range-diff">
      <h2 className={css.heading}>The resolution range-diff</h2>
      <p className={css.note}>The main evidence after the return: what was approved, on its old base, against the new head on the new base.</p>
      <p className={css.meta}>
        Approved {diff.old_head?.slice(0, 7) ?? 'unknown'} on {diff.old_base?.slice(0, 7) ?? 'unknown'} · now {diff.new_head.slice(0, 7)} on {diff.new_base?.slice(0, 7) ?? 'unknown'}
      </p>
      <code className={css.mono} style={{ overflowWrap: 'anywhere' }}>
        {diff.command}
      </code>
    </section>
  );
}

/** The template reset's choice in words: its confirm, and what the page says once it is done. */
function resetOnto(own: string | null, chosen: string | null): { label: string; confirm: string; done: (task: number) => string } | null {
  const onto = chosen ?? own;
  if (!onto) return null;
  if (onto === own)
    return {
      label: 'Update to current template',
      confirm: `Rebuild it on its own template, ${own}, at its current version? Refused if anything has started.`,
      done: (task) => `Task #${task} is rebuilt on ${own}'s current version.`,
    };
  return {
    label: `Reset onto ${onto}`,
    confirm: `Rebuild it on ${onto} at its current version, in place of ${own ?? 'no template'}? Refused if anything has started.`,
    done: (task) => `Task #${task} is rebuilt on ${onto}'s current version.`,
  };
}

/**
 * The witness's two reset buttons on one task (sunna#205, #206): each
 * with an optional typed reason, acting on its confirm with no dry run
 * and no preview; a refusal is the server's words. The house's queue
 * alone, and only a witness sees them. The template reset's list (the
 * witness, 2026-12-11: "a drop down that lets us reset to an existing
 * template instead of the original one") holds the house's templates,
 * its own first and chosen; a task opened from no template has none
 * chosen, and its reset waits until one is. Its own is sent as no
 * template, as the server reads it (sunna#205, amended).
 */
export function ResetTask({ task, own, templates, reset, resetDocuments }: { task: number; own: string | null; templates: QueueOverview['templates']; reset?: QueueAction; resetDocuments?: QueueAction }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const template = useAct();
  const documents = useAct();
  const [why, setWhy] = useDraft(draftKey('work', 'task', task, 'reset-template'));
  const [whyDocs, setWhyDocs] = useDraft(draftKey('work', 'task', task, 'reset-documents'));
  // '' is the task's own template (or, with none, nothing chosen yet).
  const [chosen, setChosen] = useState('');
  const onto = resetOnto(own, chosen || null);
  const others = templates.filter((t) => t.name !== own);
  const busy = template.busy || documents.busy;
  const held = reasonLines(`reset-${task}`, [reset, resetDocuments].filter((x): x is QueueAction => !!x));
  return (
    <section className={css.card} aria-label="Reset the task">
      <h2 className={css.heading}>Reset</h2>
      <p className={css.note}>Yours as a witness, on this task alone. Neither shows a preview: each acts on its confirm and is written in the history.</p>
      {reset && !reset.enabled && <ActionButton a={reset} label="Update to current template" describedBy={held.of(reset)} onPress={() => {}} />}
      {reset?.enabled && <div className={css.column}>
        <Select label="Reset onto" value={chosen} onChange={setChosen}>
          {own ? <option value="">{own} (its own template)</option> : <option value="">Choose a template: it was opened from none</option>}
          {others.map((t) => (
            <option key={t.name} value={t.name}>
              {t.title ? `${t.title} (${t.name})` : t.name}
            </option>
          ))}
        </Select>
        <TextArea cite label="Why, for Update to current template (optional)" value={why} maxLength={4000} onChange={(e) => setWhy(e.target.value)} />
        <div className={css.row}>
          <Confirm
            // A new choice asks afresh: its confirm names the template it chose.
            key={chosen}
            label={onto?.label ?? 'Update to current template'}
            confirm={onto?.confirm ?? ''}
            disabled={busy || !onto}
            onConfirm={() => {
              if (!onto) return;
              void template.run(() => qa.queueResetTemplate(task, why, chosen || null).then(() => (setWhy(''), setChosen(''), onto.done(task))), QUEUE);
            }}
          />
        </div>
        {!own && !chosen && <p className={css.note}>Opened from no template: choose one to reset it onto.</p>}
        <Said said={template.said} />
      </div>}
      {resetDocuments && !resetDocuments.enabled && <ActionButton a={resetDocuments} label="Reset documents" describedBy={held.of(resetDocuments)} onPress={() => {}} />}
      {resetDocuments?.enabled && <div className={css.column}>
        <TextArea cite label="Why, for Reset documents (optional)" value={whyDocs} maxLength={4000} onChange={(e) => setWhyDocs(e.target.value)} />
        <div className={css.row}>
          <Confirm
            label="Reset documents"
            confirm="Detach its generated documents and rebuild it as not started? A taken step is cancelled, an open question closed unanswered."
            disabled={busy}
            onConfirm={() => void documents.run(() => qa.queueResetDocuments(task, whyDocs).then(() => (setWhyDocs(''), `Task #${task}'s documents are detached, and it is rebuilt as not started.`)), QUEUE)}
          />
        </div>
        <Said said={documents.said} />
      </div>}
      <Reasons lines={held.lines} />
    </section>
  );
}

/** One reset's inventory (sunna#206): what it detached, cancelled and closed, each slot at the click, the ids it replaced, and the live record it read. */
function ResetEntry({ r, names }: { r: QueueResetSeen; names: Names }) {
  const slots = Object.entries(r.slots);
  return (
    <li className={css.item}>
      <span className={css.text}>{resetLine(r, names)}</span>
      {r.detached.length > 0 && <span className={css.meta}>Detached: {r.detached.join(', ')}</span>}
      {r.cancelled.length > 0 && <span className={css.meta}>Cancelled: {r.cancelled.map((c) => (c.holder ? `${c.act_id} (${nameOf(names, c.holder)})` : c.act_id)).join(', ')}</span>}
      {/* Open questions withdrawn by the platform (sunna#197, #206), by citation. */}
      {r.closed.length > 0 && <span className={css.meta}>Withdrawn: {r.closed.map((c) => (c.answerer ? `${c.question} (${nameOf(names, c.answerer)})` : c.question)).join(', ')}</span>}
      {slots.length > 0 && <span className={css.meta}>Slots at the click: {slots.map(([slot, citation]) => `${slot} ${citation}`).join(', ')}</span>}
      {r.removed.length > 0 && <span className={css.meta}>Replaced: {r.removed.join(', ')}</span>}
      {r.record.length > 0 && (
        <details>
          <summary className={css.meta}>The record at the click · {r.record.length}</summary>
          <ul className={css.list}>
            {r.record.map((a) => (
              <li key={a.act_id} className={css.meta}>
                {a.act_id} {actName({ name: a.name, type: a.type })} · {a.type} · {a.status}
                {a.assignee ? ` · ${nameOf(names, a.assignee)}` : ''}
                {a.decision ? ` · ${a.decision}` : ''}
                {a.pin ? ` @${a.pin.slice(0, 7)}` : ''}
                {a.artifact ? ` · ${a.artifact}` : ''}
                {a.answer ? `: ${a.answer}` : ''}
              </li>
            ))}
          </ul>
        </details>
      )}
    </li>
  );
}

/** The task's resets, oldest first (sunna#205, #206): how a later reader knows what to re-add to which slot. */
export function Resets({ resets, names }: { resets: QueueReset[]; names: Names }) {
  if (resets.length === 0) return null;
  return (
    <details className={css.card} aria-label="Resets">
      <summary className={css.heading}>Resets · {resets.length}</summary>
      <ul className={css.list}>
        {resets.map((r, i) => (
          <ResetEntry key={`${r.at}-${i}`} r={r} names={names} />
        ))}
      </ul>
    </details>
  );
}

const REMOVED_WORDS = { cancelled: 'Cancelled', replaced: 'Replaced' } as const;

/**
 * A step a reset removed (sunna#205, #206), reached by its old id: shown
 * as cancelled or replaced, naming the reset, with its history; no moves.
 * A question it withdrew opens on its own page by its citation (sunna#197). A move made on it from a page read before the reset
 * is refused, and the refusal stays here.
 */
export function RemovedStep({ page, actId, names, refusal }: { page: QueueTaskPage; actId: string; names: Names; refusal: SaidValue }) {
  const found = removedBy(page.resets ?? [], actId);
  const number = page.task.number;
  if (!found) return null;
  const { reset, how, whose } = found;
  const record = reset.record.find((a) => a.act_id === actId);
  const which = reset.kind === 'template' ? 'template reset' : 'document reset';
  const of = `the ${which} of ${reset.at.slice(0, 10)}${reset.reason ? ` (${reset.reason})` : ''}`;
  const line =
    how === 'cancelled'
      ? `Cancelled by ${of}: ${whose ? `${nameOf(names, whose)}'s` : "its holder's"} work on it stopped there, and a later move on it is refused.`
      : `Replaced by ${of}: the rebuilt task's steps have new ids, and a move on this one is refused.`;
  return (
    <>
      <WorkBack parent={workPath.task(number)} labels={{ [workPath.task(number)]: page.task.title }} />
      <span className={w.meta}>{actId} · removed by a reset</span>
      {record && (
        <span className={w.typeWord}>
          {glyph(record.type)} {record.type}
        </span>
      )}
      <h1 className={w.pageTitle}>{record ? actName({ name: record.name, type: record.type }) : actId}</h1>
      <section className={css.card} aria-label="Where it stands">
        <p className={css.subheading}>{REMOVED_WORDS[how]}</p>
        <p className={css.note}>{line}</p>
        <Said said={refusal} />
      </section>
      <section className={css.card} aria-label="History">
        <h2 className={css.heading}>History</h2>
        <ul className={css.list}>
          {page.history
            .filter((h) => h.act_id === actId)
            .map((h, i) => (
              <li key={i} className={css.meta} style={{ padding: '4px 0' }}>
                {when(h.at)} · {historyLine(h, names)}
              </li>
            ))}
        </ul>
      </section>
    </>
  );
}
