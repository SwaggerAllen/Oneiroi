import { useQuery } from '@tanstack/react-query';
import { useState, type Ref } from 'react';
import { api } from '../../api/client';
import type { QueueAction, QueueActivity, QueueMove, QueueOverview, QueueTaskPage } from '../../api/types';
import { Field, Said, Select, TextArea } from '../settings/common';
import { settingsKey } from '../settings/keys';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { draftKey, useDraft } from '../state/drafts';
import { surfaceAdditionLabel } from '../state/surfaceAdditions';
import { ActionButton, ConfirmButton, MoveConsequences, Reasons } from './actions';
import { firstMissing, handoffLine, NO_ACTIONS, nothingOpen, reasonLines, stepList, useOpenAction } from './actionList';
import { AttachPr, MergeWaiting } from './AttachPr';
import { CoderStep } from './CoderStep';
import { AskQuestion } from './Questions';
import { actName, holderChoices, holdersOf, isPrCitation, mergeGate, nameOf, outOfRuns, pin, preferredAnswerer, prReviewsAfter, prStored, PR_SPELLINGS, stepWords, waivedLine, wantsPr, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import * as w from './work.css';
import { useWorkNav, workHref, workPath } from './workRoutes';

/** Everyone an activity can be held by (holderChoices): an implement only by an attached coder (sunna#117). The holder it has now stays listed. */
export function HolderOptions({ overview, names, type, current }: { overview: QueueOverview; names: Names; type?: string; current?: string }) {
  const choices = holderChoices(overview.members, type);
  const kept = current && !choices.some((c) => c.value === current) ? [{ value: current, label: nameOf(names, current) }] : [];
  return (
    <>
      {[...kept, ...choices].map((c) => (
        <option key={c.value} value={c.value}>
          {c.label}
        </option>
      ))}
    </>
  );
}

function activityAdditions(names?: string[], by?: string | null) {
  const author = by === 'witness' ? 'the witness' : by === 'resident' ? 'the resident' : null;
  return surfaceAdditionLabel(names, author);
}

/**
 * The state lines the activity's page shows (client#52): hand-off or slot
 * wait, scheduling hold, surface additions, release words, coder facts,
 * approval, waiver, merge wait, merge gate, no pull request, reason or
 * note. Information only: what may be done is the list's.
 */
export function StepState({ task, a, names }: { task: number; a: QueueActivity; names: Names }) {
  const handoff = handoffLine(a, names);
  return (
    <>
      {handoff && <p className={css.note}>{handoff}</p>}
      {stepWords(a) && <p className={css.note}>{stepWords(a)}</p>}
      {a.surface_additions?.length ? <p className={css.note}>{activityAdditions(a.surface_additions, a.surface_additions_by)}</p> : null}
      {/* Its binding to her coder's conversation, a limit's block and its delegated runs (sunna#218, #219). */}
      <CoderStep a={a} />
      {a.type === 'review' && a.artifact && !a.artifact.startsWith('slot:') && (
        <p className={css.note}>
          Approving authorizes {a.artifact}
          {pin(a.approved_pin ?? a.pin)}
          {a.action ? ` for ${a.action}` : ''}
          {a.destination ? ` to ${a.destination}` : ''}.{' '}
          {a.awaiting_merge
            ? isPrCitation(a.artifact)
              ? a.waived_by
                ? 'Waived: it is done when the pull request merges.'
                : 'Approved: it is done when the pull request merges at that revision.'
              : ''
            : a.action === 'merge'
              ? 'Approving waits for the merge on GitHub, and is done when it merges at the revision approved.'
              : 'If it changes after you approve, this opens again.'}
        </p>
      )}
      {/* A waiver approves nothing (sunna#180): said as a waiver, apart from the merge it may wait on. */}
      {waivedLine(a, names) && <p className={css.note}>{waivedLine(a, names)}.</p>}
      <MergeWaiting task={task} a={a} names={names} attach={false} />
      {/* Why the platform has not merged its pull request yet (sunna#182). */}
      {mergeGate(a) && <p className={css.note}>{mergeGate(a)}</p>}
      {/* A merge's review that names no pull request (sunna#140): said as it stands; the attach is the list's. */}
      {!a.awaiting_merge && wantsPr(a) && <p className={css.refused}>It names no pull request, so it cannot be approved yet.</p>}
      {(a.reason || a.note) && <p className={css.meta}>{a.reason ?? a.note}</p>}
    </>
  );
}

type Move = { label: string; confirm?: string; move?: QueueMove; base?: Record<string, unknown>; noteAs?: 'reason' | 'note'; form: boolean; said: (name: string, a: QueueActivity, names: Names, fields: Record<string, unknown>) => string };

/** Each step action's words and the move it sends (sunna/queue#22): the list says whether it shows; these say how. */
const MOVES: Record<string, Move> = {
  take: { label: 'Take', move: 'take', form: false, said: (n) => `${n} is yours, active.` },
  finish: { label: 'Finish…', confirm: 'Finish', move: 'finish', form: true, said: (n) => `${n} is done.` },
  fail: { label: 'Failed', confirm: 'Mark it failed', move: 'fail', noteAs: 'reason', form: true, said: (n) => `${n} failed; it keeps its place.` },
  block: { label: 'Block…', confirm: 'Block', move: 'block', noteAs: 'reason', form: true, said: (n) => `${n} is blocked.` },
  skip: { label: 'Skip', confirm: 'Skip it', move: 'skip', form: true, said: (n) => `${n} skipped.` },
  reopen: { label: 'Reopen…', confirm: 'Reopen', move: 'reopen', form: true, said: (n) => `${n} is open again.` },
  assign: { label: 'Assign…', confirm: 'Assign', move: 'assign', form: true, said: (n, _a, names, f) => `${n} is ${nameOf(names, String(f.assignee))}'s.` },
  hand_off: { label: 'Hand it over for her', confirm: 'Hand it over', move: 'hand_off', form: true, said: (n, a, names) => `${n} is with ${nameOf(names, a.assignee)} now.` },
  own_layer: { label: 'Move to its own layer', confirm: 'Move it', move: 'own_layer', form: true, said: (n) => `${n} is in a layer of its own.` },
  attach_pr: { label: 'Attach PR', form: true, said: (n) => `A pull request is attached to ${n}.` },
  waive: { label: 'Waive', confirm: 'Waive', move: 'decide', base: { outcome: 'waived', waive_rest: true }, form: true, said: (n) => `${n} is waived, and your later reviews on this task with it.` },
  unwaive: { label: 'Unwaive', move: 'unwaive', form: false, said: (n) => `${n} is unwaived.` },
  runs_back: { label: 'Give the runs back', confirm: 'Give the runs back', move: 'runs_back', form: true, said: (n, a) => `${n} has its runs back${outOfRuns(a) ? ' and is open again' : ''}.` },
  withdraw_close: { label: 'Withdraw the waiting finish', confirm: 'Withdraw it', move: 'withdraw_close', form: true, said: (n) => `${n}'s waiting finish is withdrawn.` },
  ask: { label: 'Ask a question…', form: true, said: () => '' },
};

/** The row's order, the mock's: Ask, Block, then the primary one last; the rest under More moves. */
const ROW = ['ask', 'block', 'take', 'finish', 'reopen'];
const MORE = ['fail', 'skip', 'assign', 'hand_off', 'own_layer', 'attach_pr', 'waive', 'unwaive', 'runs_back', 'withdraw_close'];
const PRIMARY = ['take', 'finish', 'reopen'];
/** Decisions made on the document screen whose holds also appear beside Review it. */
const DECISIONS = ['approve', 'changes', 'declined', 'waive'];

/** A resident's step's runs since it last moved (sunna#101, #106), said in the give-back's form. */
function RunsCount({ a }: { a: QueueActivity }) {
  const residentId = a.assignee.startsWith('resident:') ? a.assignee.slice('resident:'.length) : null;
  const line = useQuery({ queryKey: settingsKey(residentId ?? '', 'work'), queryFn: () => api.work(residentId as string), enabled: !!residentId });
  if (!residentId || !line.data) return null;
  const runs = line.data.activity_runs?.find((r) => r.act === a.act_id)?.runs ?? 0;
  const bound = line.data.runs_an_activity ?? 20;
  return (
    <p className={css.note}>
      {runs} of {bound} runs since it last moved{outOfRuns(a) ? '; out of runs, so blocked' : ''}.
    </p>
  );
}

/**
 * Review it binds a viewer's live review even when the list gives her
 * no decisions (client#182). The list still supplies all decision holds.
 * Only an unfilled document slot disables navigation.
 */
export function DocLink({ a, list, prefix, me }: { a: QueueActivity; me: string; list: QueueAction[] | null; prefix: string }) {
  const nav = useWorkNav();
  if (!a.artifact) return null;
  const decisions = (list ?? []).filter((x) => DECISIONS.includes(x.action));
  const live = a.view === 'ready' || a.view === 'active';
  const review = a.type === 'review' && (decisions.length > 0 || (live && a.assignee === me));
  const label = review ? 'Review it' : 'Open document';
  const holds = [...new Set(decisions.filter((x) => !x.enabled).flatMap((x) => x.reasons.map((r) => r.words)))];
  if (a.artifact.startsWith('slot:'))
    return (
      <>
        <button type="button" className={`${css.secondary} ${w.held}`} aria-disabled="true" aria-describedby={`${prefix}-empty`} onClick={() => {}}>
          {label}
        </button>
        <span id={`${prefix}-empty`} className={css.meta}>
          {a.artifact} is empty
        </span>
      </>
    );
  // A review of hers is taken on the screen bound to that activity (client#41, client#182).
  const target = review ? workPath.reviewIt(a.artifact, a.act_id) : workPath.doc(a.artifact);
  return (
    <>
      {review ? (
        <button type="button" className={css.primary} aria-describedby={holds.length ? `${prefix}-holds` : undefined} onClick={() => nav(target)}>
          {label}
        </button>
      ) : (
        <a
          className={css.secondary}
          href={workHref(target)}
          aria-describedby={holds.length ? `${prefix}-holds` : undefined}
          onClick={(e) => {
            e.preventDefault();
            nav(target);
          }}
        >
          {label}
        </a>
      )}
      {holds.length > 0 && (
        <span id={`${prefix}-holds`} className={css.meta}>
          {holds.join(' ')}
        </span>
      )}
      {a.type === 'promote-to-house' && <span className={css.meta}>A promotion finishes when it is promoted.</span>}
    </>
  );
}

/**
 * A step's buttons (client#52, client#53): exactly the list's actions, in
 * the mock's order, the primary one last, the rest under More moves
 * opened in place; the reasons under them; each form in place under the
 * row it was opened from. `flat` puts every action in the row, as the
 * last layer's lines do once nothing is open.
 */
export function StepButtons({ page, a, list, names, overview, prefix, flat = false, link = true, act: given }: { page: QueueTaskPage; a: QueueActivity; list: QueueAction[]; names: Names; overview: QueueOverview; prefix: string; flat?: boolean; link?: boolean; act?: ReturnType<typeof useAct> }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const task = page.task.number;
  const own = useAct();
  // The activity's page keeps the moves' line itself, so a refusal on a step a reset removed stays said once the page reads it gone (sunna#206).
  const act = given ?? own;
  const form = useOpenAction();
  const [more, setMore] = useState(false);
  const [pressing, setPressing] = useState<string | null>(null);
  // A move's note is a draft by its step (client#31); its form opens on one.
  const [note, setNote] = useDraft(draftKey('work', 'move', task, a.act_id));
  // An implement's finish carries its PR to the merge reviews after it that name none (sunna#141); a draft like the note (client#31).
  const [result, setResult] = useDraft(draftKey('work', 'move', task, a.act_id, 'result'));
  const [assignee, setAssignee] = useState(a.assignee);
  const known = list.filter((x) => x.action in MOVES);
  const listed = flat ? known : ROW.flatMap((n) => known.filter((x) => x.action === n));
  // One primary, last in the row: the first of Take, Finish… and Reopen… the
  // list enables (else the first it gives); the others wait under More moves.
  const primaries = listed.filter((x) => PRIMARY.includes(x.action));
  const primary = flat ? undefined : (primaries.find((x) => x.enabled) ?? primaries[0]);
  const row = flat ? listed : listed.filter((x) => !PRIMARY.includes(x.action));
  const rest = flat
    ? []
    : [...primaries.filter((x) => x !== primary), ...MORE.flatMap((n) => known.filter((x) => x.action === n))];
  const reasons = reasonLines(prefix, [...row, ...(primary ? [primary] : []), ...rest]);
  const run = (x: QueueAction, fields: Record<string, unknown>) => {
    const m = MOVES[x.action];
    setPressing(x.action);
    void act
      .run(
        () =>
          qa.queueMove(task, a.act_id, m.move as QueueMove, { ...m.base, ...fields }).then(() => {
            setNote('');
            setResult('');
            form.close();
            return m.said(actName(a), a, names, fields);
          }),
        QUEUE,
      )
      .finally(() => setPressing(null));
  };
  const press = (x: QueueAction) => (MOVES[x.action].form ? form.toggle(x.action) : run(x, {}));
  const button = (x: QueueAction) => (
    <ActionButton
      key={x.action}
      a={x}
      label={MOVES[x.action].label}
      primary={x === primary}
      describedBy={reasons.of(x)}
      saving={act.busy && pressing === x.action}
      expanded={MOVES[x.action].form ? form.open === x.action : undefined}
      onPress={() => press(x)}
    />
  );
  const opened = known.find((x) => x.action === form.open && x.enabled);
  const carriesTo = a.type === 'implement' ? prReviewsAfter(page.layers, a.act_id) : [];
  return (
    <>
      <div className={w.moveRow}>
        {link && <DocLink a={a} me={overview.me} list={list} prefix={prefix} />}
        {row.map(button)}
        {rest.length > 0 && (
          <button type="button" className={css.secondary} aria-expanded={more} onClick={() => setMore(!more)}>
            {more ? 'Fewer moves' : 'More moves'}
          </button>
        )}
        {primary && button(primary)}
      </div>
      {more && rest.length > 0 && (
        <div className={w.moveRow} aria-label="More moves">
          {rest.map(button)}
        </div>
      )}
      <Reasons lines={reasons.lines} />
      {known
        .filter((x) => x.enabled && x.ends_listen && x.action !== form.open)
        .map((x) => (
          <p key={`listen-${x.action}`} className={css.meta}>
            {MOVES[x.action].label.replace('…', '')} ends the listening.
          </p>
        ))}
      {opened && opened.action === 'attach_pr' && <AttachPr task={task} a={a} />}
      {opened && opened.action === 'ask' && (
        <AskQuestion
          members={overview.members}
          preferred={preferredAnswerer(a.assignee, page.task.owner, overview.members)}
          busy={act.busy}
          onCancel={form.close}
          onAsk={(asked) => void act.run(() => qa.askQuestion(task, { asks: a.act_id, ...asked }).then((r) => (form.close(), `Asked as ${r.citation}, beside ${a.act_id}.`)), QUEUE)}
        />
      )}
      {opened && opened.action !== 'attach_pr' && opened.action !== 'ask' && (
        <div className={css.column} aria-label={MOVES[opened.action].label.replace('…', '')}>
          <TextArea cite label={opened.needs.includes('note') || opened.needs.includes('reason') ? 'Why' : 'A note (optional)'} value={note} onChange={(e) => setNote(e.target.value)} />
          {opened.action === 'assign' && (
            <Select label="Assign to" value={assignee} onChange={setAssignee}>
              <HolderOptions overview={overview} names={names} type={a.type} current={a.assignee} />
            </Select>
          )}
          {opened.action === 'finish' && carriesTo.length > 0 && (
            <div className={css.column}>
              <Field label={`Its pull request, for ${carriesTo.join(', ')} (${PR_SPELLINGS})`} value={result} onChange={(e) => setResult(e.target.value)} placeholder="github/owner/repo:pr/179" />
              <span className={css.meta}>
                {result.trim() === ''
                  ? `${carriesTo.join(', ')} reviews the merge and names no pull request yet: give it here, or attach it there later.`
                  : isPrCitation(result.trim())
                    ? `Finishing attaches ${result.trim()} to ${carriesTo.join(', ')}${prStored(result) && prStored(result) !== result.trim() ? `, stored as ${prStored(result)}` : ''}.`
                    : `That is not a pull request: it finishes all the same, and ${carriesTo.join(', ')} will ask for the PR.`}
              </span>
            </div>
          )}
          {opened.action === 'runs_back' && <RunsCount a={a} />}
          {opened.action === 'waive' && <p className={css.meta}>{a.view === 'waiting' ? 'Waived when it becomes ready, with your later reviews on this task.' : 'Waives this and your later reviews on this task.'} A waiver approves nothing; you can unwaive it.</p>}
          <MoveConsequences a={opened} />
          <div className={w.moveRow}>
            <ConfirmButton
              label={MOVES[opened.action].confirm ?? MOVES[opened.action].label}
              saving={act.busy && pressing === opened.action}
              missing={firstMissing(opened.needs, { note, reason: note, assignee: assignee === a.assignee ? '' : assignee })}
              onPress={() => {
                const m = MOVES[opened.action];
                const words = note.trim() || undefined;
                const fields: Record<string, unknown> = { [m.noteAs ?? 'note']: words };
                if (opened.action === 'assign') fields.assignee = assignee;
                if (opened.action === 'finish' && result.trim()) fields.result = result.trim();
                run(opened, fields);
              }}
            />
            <button type="button" className={css.quiet} onClick={form.close}>
              Cancel
            </button>
          </div>
        </div>
      )}
      <Said said={act.said} />
    </>
  );
}

/**
 * One block of the Now panel, for a step of the open layer (client#52):
 * its head line ("Now: 1.2 Review · Andrew · ready") with the document it
 * works on and its pin, the state lines, and the list's buttons; a viewer
 * the list gives nothing on another's step reads "1.2 is Lily's" with
 * Open document. Open step › opens the activity's page. The activity's
 * page renders the same block, from the same list, without its head.
 */
export function NowBlock({ page, a, names, overview, head = true, openStep = true, act }: { page: QueueTaskPage; a: QueueActivity; names: Names; overview: QueueOverview; head?: boolean; openStep?: boolean; act?: ReturnType<typeof useAct> }) {
  const nav = useWorkNav();
  const list = stepList(page, a.act_id);
  const prefix = `now-${a.act_id.replace(/[^A-Za-z0-9-]/g, '-')}`;
  const holder = nameOf(names, a.assignee);
  const step = workPath.activity(page.task.number, a.act_id);
  return (
    <div className={w.nowBlock} aria-label={`Now ${a.act_id}`}>
      {head && (
        <h3 className={w.nowHead}>
          Now: {a.act_id} {actName(a)} · {holder} · {a.view}
        </h3>
      )}
      {head && a.artifact && (
        <span className={css.meta}>
          {a.artifact}
          {pin(a.pin)}
        </span>
      )}
      <StepState task={page.task.number} a={a} names={names} />
      {/* Still waiting, under its holder's standing waiver on the task (sunna#184): waived when it becomes ready. */}
      {a.type === 'review' && a.view === 'waiting' && !a.waived_by && (page.waivers ?? []).includes(a.assignee) && <p className={css.note}>Waived ahead: it is waived when it becomes ready.</p>}
      {list === null ? (
        <>
          <div className={w.moveRow}>
            <DocLink a={a} me={overview.me} list={null} prefix={prefix} />
          </div>
          <p className={css.note}>{NO_ACTIONS}</p>
        </>
      ) : list.length === 0 ? (
        <>
          <p className={css.meta}>
            {a.act_id} is {holder}'s
          </p>
          <div className={w.moveRow}>
            <DocLink a={a} me={overview.me} list={list} prefix={prefix} />
          </div>
        </>
      ) : (
        <StepButtons page={page} a={a} list={list} names={names} overview={overview} prefix={prefix} act={act} />
      )}
      {openStep && (
        <a
          className={css.linkButton}
          href={workHref(step)}
          onClick={(e) => {
            e.preventDefault();
            nav(step);
          }}
        >
          Open step ›
        </a>
      )}
    </div>
  );
}

/**
 * The Now panel (client#52): a block for each step of the open layer, the
 * viewer's own first, then in layer order. With no open layer, one line
 * saying so, then the last layer's steps the list gives the viewer moves
 * on (Reopen…, Move to its own layer), each enabled or disabled as it
 * says; anyone else sees the line alone.
 */
export function NowPanel({ page, names, overview, headingRef }: { page: QueueTaskPage; names: Names; overview: QueueOverview; headingRef?: Ref<HTMLHeadingElement> }) {
  const { task, layers } = page;
  const open = task.status === 'open' && task.open_layer != null ? (layers[task.open_layer] ?? null) : null;
  const mine = holdersOf(overview.me);
  return (
    <section className={css.card} aria-label="Now">
      <h2 className={css.heading} ref={headingRef} tabIndex={-1}>
        Now
      </h2>
      {open ? (
        [...open.filter((a) => mine.includes(a.assignee)), ...open.filter((a) => !mine.includes(a.assignee))].map((a) => <NowBlock key={a.act_id} page={page} a={a} names={names} overview={overview} />)
      ) : (
        <>
          <p className={css.text}>{nothingOpen(task)}</p>
          {!page.actions && <p className={css.note}>{NO_ACTIONS}</p>}
          {(layers[layers.length - 1] ?? [])
            .filter((a) => (stepList(page, a.act_id) ?? []).length > 0)
            .map((a) => (
              <div key={a.act_id} className={w.nowBlock} aria-label={`Last layer ${a.act_id}`}>
                <span className={css.text}>
                  {a.act_id} {actName(a)} · {nameOf(names, a.assignee)} · {a.view}
                </span>
                <StepButtons page={page} a={a} list={stepList(page, a.act_id) ?? []} names={names} overview={overview} prefix={`last-${a.act_id.replace(/[^A-Za-z0-9-]/g, '-')}`} flat link={false} />
              </div>
            ))}
        </>
      )}
    </section>
  );
}
