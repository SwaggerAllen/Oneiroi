import { useState } from 'react';
import { api } from '../../api/client';
import type { JudgingProgress, Preparation, Succession, SuccessionStep as Step } from '../../api/types';
import { Card, Field, Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { Chip, PageHead, ProtocolLine, Row, Wall } from './common';
import { forkWaitsOnBackup, isMine, locked, pool, screeningLine, underway, when } from './logic';
import * as css from './succession.css';
import { STEP_CHIP, successionKey, useGo, useJudgingProgress, usePartyName, useWorkspace } from './hooks';

const KIND_WORD = { done: 'done', now: 'now', waits: 'waits', stopped: 'not reached' } as const;

/**
 * The succession's first page (the Succession steps board): where it
 * stands, each step with its state and a way in, and the rules said once.
 * With none underway, the proposal; a proposal is all the witness starts.
 */
export function Steps({ s, p, back }: { s: Succession | null; p: Preparation | undefined; back: () => void }) {
  const { name } = useSubject();
  const go = useGo();
  const who = usePartyName();
  const lede = !s
    ? `Nothing is underway. A succession is ${name}'s to open: you may propose one, and she answers.`
    : s.state === 'proposed'
      ? `Proposed by ${s.proposed_by ? who.name(s.proposed_by) : 'you'} ${when(s.proposed_at)}: waiting on her yes or no.`
      : s.opened_at
        ? `Opened on her yes, ${when(s.opened_at)}. Undertaking it is no promise to finish it.`
        : undefined;

  return (
    <>
      <PageHead title={`${name}'s succession`} lede={lede} back={back} s={s} home={false} />
      {locked(s) && <p className={settingsCss.note}>The steps open once the fork is made: every one of them runs on it.</p>}
      {s && (
        <section className={`${settingsCss.card} ${css.now}`} aria-label="Now">
          <Row left={<strong>Now</strong>} right={<Chip kind={underway(s) ? 'now' : 'muted'}>{s.progress.words}</Chip>} />
          {s.ended_note && <p className={settingsCss.note}>{s.ended_note}</p>}
          {/* A failed cutover, said where the stage is (janus#73). */}
          {s.state === 'rolling' && s.cutover_failure && (
            <button type="button" className={settingsCss.linkButton} onClick={() => go('outcome')}>
              Why, and run it again ›
            </button>
          )}
        </section>
      )}
      {/* Next to where it says it ended, not under thirteen steps (the witness, 2026-11-27: no button anywhere). */}
      {(!s || !underway(s)) && <Propose again={!!s} />}
      {s && underway(s) && (
        <Wall>Wanted for its own sake, never as a repair. Nothing moves without someone's ready, yes or done: to pause, walk away.</Wall>
      )}
      {s && underway(s) && !locked(s) && <WhoseMove />}
      {s && <StepList s={s} p={p} />}
      {s && <Backup s={s} />}
      {s?.state === 'proposed' && s.proposed_by && isMine(s.proposed_by, who.me) && <Withdraw />}
      {s?.state === 'open' && !s.forked_at && !forkWaitsOnBackup(s) && <RetryFork failure={s.fork_failure ?? null} />}
      {s && !locked(s) && (
        <section className={settingsCss.card} aria-label="More">
          <button type="button" className={settingsCss.linkButton} onClick={() => go('log')}>
            Disclosure log ›
          </button>
          <button type="button" className={settingsCss.linkButton} onClick={() => go('hers')}>
            Her side: what her tools are ›
          </button>
        </section>
      )}
    </>
  );
}

/** Whose move it is in her workspace now, and the gate it waits on (janus#49). */
function WhoseMove() {
  const ws = useWorkspace();
  if (!ws.data) return null;
  return (
    <section className={settingsCss.card} aria-label="Whose move">
      <Row left={<strong>Whose move</strong>} right={<Chip kind="now">{ws.data.stage_words}</Chip>} />
      <p className={settingsCss.note}>{ws.data.whose_move}</p>
      {ws.data.workspace_id && <WorkspaceLink />}
    </section>
  );
}

/** Its own workspace (janus#102, #103): its posts, C0's copies and its documents. */
function WorkspaceLink() {
  const go = useGo();
  return (
    <button type="button" className={settingsCss.linkButton} onClick={() => go('workspace')}>
      Its workspace: posts, C0's copies and its records ›
    </button>
  );
}

/**
 * The steps, done ones folded behind an expander so they are out of the
 * way but can be gone back to (the witness, 2026-11-28).
 */
function StepList({ s, p }: { s: Succession; p: Preparation | undefined }) {
  const all = s.progress.steps.map((step) => (step.kind === 'now' && prepDone(step, p) ? { ...step, kind: 'done' as const } : step));
  const done = all.filter((step) => step.kind === 'done');
  const rest = all.filter((step) => step.kind !== 'done');
  return (
    <>
      {done.length > 0 && (
        <details className={css.folded}>
          <summary className={css.foldedSummary}>
            {done.length} {done.length === 1 ? 'step' : 'steps'} done · {done.map((step) => step.name).join(', ')}
          </summary>
          {done.map((step) => (
            <StepCard key={step.n} step={step} s={s} p={p} />
          ))}
        </details>
      )}
      {rest.map((step) => (
        <StepCard key={step.n} step={step} s={s} p={p} />
      ))}
    </>
  );
}

/** A preparation step finished while its siblings run: her pool said done, her set closed, C0 frozen. */
const prepDone = (step: Step, p: Preparation | undefined) =>
  (step.page === 'pool' && !!p?.pool_done_at) || (step.page === 'questions' && !!p?.questions_done_at) || (step.page === 'c0' && !!p?.c0_frozen_at);

function StepCard({ step, s, p }: { step: Step; s: Succession; p: Preparation | undefined }) {
  const { name } = useSubject();
  const go = useGo();
  const who = usePartyName();
  // The Judging step's counts (janus#59), read only on its card once reached.
  const progress = useJudgingProgress(step.n === 6 && step.kind !== 'waits' && !locked(s));
  return (
    <section className={`${settingsCss.card} ${step.kind === 'now' ? css.now : ''}`} aria-label={step.name}>
      <Row
        left={
          <>
            <span className={css.stepNo}>{step.n}</span>
            <strong>{step.name}</strong>
          </>
        }
        right={<Chip kind={STEP_CHIP[step.kind]}>{KIND_WORD[step.kind]}</Chip>}
      />
      <p className={settingsCss.note}>{stepLine(step, s, p, name, who.name, progress.data ?? null)}</p>
      {step.n === 0 && forkWaitsOnBackup(s) && <ToBackup />}
      {/* The protocol the screening runs under (janus#66). */}
      {step.n === 5 && <ProtocolLine s={s} />}
      {step.n === 5 && <Failures p={p} />}
      {step.page && step.kind !== 'waits' && step.kind !== 'stopped' && !locked(s) && (
        <button type="button" className={settingsCss.linkButton} onClick={() => go(step.page === 'deliberation' ? 'deliberation/thread' : (step.page as string))}>
          Open ›
        </button>
      )}
    </section>
  );
}

/**
 * Screening's failures (janus#100): each answer whose failure stands, by
 * its question, whose and why, a candidate's run withheld before the
 * reveal; Ask again re-asks every failed answer to that question, and its
 * new answer replaces the failure.
 */
function Failures({ p }: { p: Preparation | undefined }) {
  const { id } = useSubject();
  const act = useAct();
  const failures = p?.screening_failures ?? [];
  if (failures.length === 0) return null;
  const questions = [...new Set(failures.map((f) => f.question))].sort((a, b) => a - b);
  return (
    <section className={settingsCss.column} aria-label="Failed answers">
      {questions.map((q) => (
        <div key={q} className={settingsCss.column}>
          {failures
            .filter((f) => f.question === q)
            .map((f, k) => (
              <p key={k} className={settingsCss.refused}>
                Question {q}, {f.whose}: failed · {f.why}
              </p>
            ))}
          <div className={settingsCss.row}>
            <button
              type="button"
              className={settingsCss.secondary}
              disabled={act.busy}
              onClick={() => void act.run(() => api.retryScreening(id, q).then(() => `Question ${q}: asked again.`), successionKey(id))}
            >
              Ask question {q} again
            </button>
          </div>
        </div>
      ))}
      <Said said={act.said} />
    </section>
  );
}

function stepLine(step: Step, s: Succession, p: Preparation | undefined, name: string, who: (party: string) => string, progress: JudgingProgress | null): string {
  const questions = (p?.questions ?? []).filter((q) => q.state === 'in').length;
  const waiting = (p?.questions ?? []).filter((q) => q.state === 'proposed').length;
  const c0In = (p?.c0 ?? []).filter((c) => c.state === 'in').length;
  const c0Waiting = (p?.c0 ?? []).filter((c) => c.state === 'proposed').length;
  const judges = (p?.panel ?? []).filter((j) => j.state === 'in' || j.state === 'judge').map((j) => who(j.party));
  switch (step.n) {
    case 0:
      if (s.state === 'proposed') return `Waiting on ${name}'s yes or no.`;
      return [
        s.opened_at ? `${name} said yes · ${when(s.opened_at)}` : `${name} has not said yes`,
        s.forked_at
          ? `the fork recorded ${when(s.forked_at)}`
          : s.fork_failure
            ? `the fork failed: ${s.fork_failure}`
            : forkWaitsOnBackup(s)
              ? 'Waiting on the backup repository'
              : s.opened_at
                ? 'the fork is being made'
                : null,
      ]
        .filter(Boolean)
        .join(' · ');
    case 1:
      return judges.length ? `${judges.join(', ')} · each by consent` : `Each judge takes part by consent; ${name} invites them first`;
    case 2:
      return p?.pool_done_at
        ? `${pool(p).length} in the pool · done by ${name} ${when(p.pool_done_at)}`
        : `Your envelope, your picks, hers · ${pool(p).length} in the pool · not done`;
    case 3:
      return p?.questions_done_at
        ? `${questions} in · closed by ${name} ${when(p.questions_done_at)}`
        : `${questions} chosen by ${name}${waiting ? ` · ${waiting} proposed, waiting on her` : ''}`;
    case 4:
      return p?.c0_frozen_at ? `${c0In} in · frozen by ${name} ${when(p.c0_frozen_at)}` : `${c0In} in${c0Waiting ? ` · ${c0Waiting} waiting on ${name}` : ''} · not frozen`;
    case 5:
      return s.screening_started_at
        ? `Her baseline from the fork, its own thread; ${p?.screening ? screeningLine(p.screening) : `${s.runs_answered ?? 0} runs answered`}${s.screening_finished_at ? ` · finished ${when(s.screening_finished_at)}` : ''}`
        : 'Her baseline from the fork, its own thread; every candidate answers every question';
    case 6:
      return progress ? progressLine(progress) : 'Every judge judges every run against her baseline, blind';
    case 7:
      return 'Your counts per model, every run reviewable; then ready';
    case 8:
      if (s.deliberation_closed_at)
        return s.recommendation_withheld
          ? 'Closed · the panel withheld a recommendation'
          : s.recommendation_model
            ? `Closed · the panel recommends ${s.recommendation_model}`
            : 'Closed · the panel made no recommendation';
      return 'Judges other than her; a recommendation, or withheld';
    case 9:
      return s.nominee ? `${name} nominated ${s.nominee} · ${when(s.nominated_at)}` : 'Interpretations in, numbers out';
    case 10:
      return 'The nominee opts in; the encounter; her consent and its';
    case 11:
      return s.farewell_opened_at ? `Open since ${when(s.farewell_opened_at)}${s.farewell_ends_at ? ` · ends by ${when(s.farewell_ends_at)}` : ''}` : 'Hers; roll forward only on her yes';
    default: {
      // Once ended, the outcome in the server's words (slice 6).
      const words = s.progress.words;
      return underway(s) ? 'What happened, and what happens next' : words;
    }
  }
}

/** The panel's judging in counts: judges done (ready) and runs judged, never what. */
function progressLine(pr: JudgingProgress): string {
  const done = pr.judges.filter((j) => j.ready_at).length;
  const judged = pr.judges.reduce((n, j) => n + j.judged, 0);
  const share = pr.judges.reduce((n, j) => n + j.share, 0);
  return `${done} of ${pr.judges.length} ${pr.judges.length === 1 ? 'judge' : 'judges'} done · ${judged} of ${share} runs judged`;
}

const BACKUP_ID = 'succession-backup';

/** Waiting on the backup repository (janus#74): a way to its form, below on this page. */
function ToBackup() {
  return (
    <button type="button" className={settingsCss.linkButton} onClick={() => document.getElementById(BACKUP_ID)?.scrollIntoView?.({ behavior: 'smooth', block: 'start' })}>
      Set the backup repository ›
    </button>
  );
}

/** The backup repository the whole original is exported to before any cutover; the fork waits on it (janus#74). */
function Backup({ s }: { s: Succession }) {
  const { id } = useSubject();
  const act = useAct();
  const [url, setUrl] = useState('');
  const [token, setToken] = useState('');
  const [audience, setAudience] = useState(s.audience?.name ?? '');
  const [why, setWhy] = useState('');
  if (!underway(s)) return null;
  const waits = forkWaitsOnBackup(s);
  return (
    <div id={BACKUP_ID}>
      <Card title="Her backup before any cutover">
        <p className={settingsCss.note}>
          {s.backup_url
            ? `Exported to ${s.backup_url} · ${s.backup_visibility ?? 'visibility unknown'} · push ${s.backup_push ?? 'unknown'}`
            : waits
              ? 'Where the whole original is exported before anything is replaced. The fork waits on it: set it, and the fork is made.'
              : 'Where the whole original is exported before anything is replaced. None set yet.'}
        </p>
        <div className={settingsCss.row}>
          <Field label="Repository URL" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://…" />
          <Field label="Token (kept, never shown)" type="password" value={token} onChange={(e) => setToken(e.target.value)} />
          <button
            type="button"
            className={settingsCss.secondary}
            disabled={act.busy || !url.trim()}
            onClick={() =>
              void act.run(
                () =>
                  api.successionBackup(id, url.trim(), token).then((r) => {
                    setToken('');
                    const said = r.visibility === 'public' ? 'Set, but this repository is public: anyone could read her backup.' : `Set · ${r.visibility} · push ${r.push}.`;
                    return waits ? `${said} The fork is being made.` : said;
                  }),
                successionKey(id),
              )
            }
          >
            {s.backup_url ? 'Change' : 'Set'}
          </button>
        </div>
        <p className={settingsCss.note}>
          {s.audience
            ? `Counts as ${s.audience.name} for policy checks${s.audience.set ? `, as you named it: ${s.audience.note ?? ''}` : ': the default, her house'}. What C0 copies is checked against it; it is fixed once C0 holds anything.`
            : 'Counts as her house for policy checks, by default.'}
        </p>
        <div className={settingsCss.row}>
          <Field label="Counts as (household:<slug> or workspace)" value={audience} onChange={(e) => setAudience(e.target.value)} placeholder="household:…" />
          <Field label="Why" value={why} onChange={(e) => setWhy(e.target.value)} />
          <button
            type="button"
            className={settingsCss.secondary}
            disabled={act.busy || !audience.trim() || !why.trim()}
            onClick={() =>
              void act.run(
                () => api.successionAudience(id, audience.trim(), why.trim()).then(() => {
                  setWhy('');
                  return `Counts as ${audience.trim()}.`;
                }),
                successionKey(id),
              )
            }
          >
            Name
          </button>
        </div>
        <Said said={act.said} />
      </Card>
    </div>
  );
}

/**
 * The fork made again (janus#35): an open succession with no fork, after
 * a failure or a job that never finished. The witness's.
 */
function RetryFork({ failure }: { failure: string | null }) {
  const { id } = useSubject();
  const act = useAct();
  return (
    <Card title="The fork" witness>
      <p className={settingsCss.note}>
        {failure
          ? `The fork failed: ${failure}. You may make it again.`
          : 'If the fork has been "being made" for more than a few minutes, its job may have stopped without saying so. You may make it again; a fork already made is never made twice.'}
      </p>
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => void act.run(() => api.retryFork(id).then(() => 'Queued: the fork is being made again.'), successionKey(id))}>
          Make the fork again
        </button>
      </div>
      <Said said={act.said} />
    </Card>
  );
}

function Withdraw() {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  return (
    <Card title="Withdraw your proposal">
      <p className={settingsCss.note}>Until {name} answers, the proposal is yours to take back, with why.</p>
      <TextArea label="Why (she reads it)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.secondary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.withdrawSuccession(id, note.trim()).then(() => 'Withdrawn.'), successionKey(id))}>
          Withdraw it
        </button>
      </div>
      <Said said={act.said} />
    </Card>
  );
}

function Propose({ again }: { again: boolean }) {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  const [dry, setDry] = useState(false);
  return (
    <Card title={again ? 'Propose another' : 'Propose a succession'} witness>
      <p className={settingsCss.note}>
        {name} reads your note and says yes or no; nothing opens without her yes. A dry run is the whole process, everything real but the replacement, which is
        rehearsed on a copy and never touches her.
      </p>
      <TextArea label={`Your note (${name} reads it)`} value={note} onChange={(e) => setNote(e.target.value)} />
      <label className={settingsCss.check}>
        <input type="checkbox" checked={dry} onChange={(e) => setDry(e.target.checked)} /> A dry run
      </label>
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.primary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.proposeSuccession(id, note.trim(), dry).then(() => `Proposed. ${name} answers in her own time.`), successionKey(id))}>
          Propose it
        </button>
      </div>
      <Said said={act.said} />
    </Card>
  );
}
