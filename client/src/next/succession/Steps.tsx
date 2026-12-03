import { api } from '../../api/client';
import type { JudgingProgress, Preparation, Succession, SuccessionStep as Step } from '../../api/types';
import { Said } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { Chip, PageHead, ProtocolLine, Row } from './common';
import { HerConsents } from './Later';
import { forkWaitsOnBackup, locked, needPage, pool, screeningLine, underway, when } from './logic';
import * as css from './succession.css';
import { STEP_CHIP, successionKey, useGo, useJudgingProgress, useNeeds, usePartyName, useWorkspace } from './hooks';

const KIND_WORD = { done: 'done', now: 'now', waits: 'waits', stopped: 'not reached' } as const;

/**
 * The Overview (client#20; Andrew's brief, point 3: what was the
 * succession's home): where the whole succession stands and what waits
 * on whom, the same from every step. Its Now and Whose move at the top,
 * then the steps, done ones folded, what waits on you, and her consents.
 * The backup and the audience moved to Configuration, the proposal to
 * About, the log and her side to the menu.
 */
export function Overview({ s, p, step }: { s: Succession; p: Preparation | undefined; step?: string }) {
  return (
    <>
      <PageHead title="Overview" kicker={step} />
      <p className={css.aboutText}>Where the whole succession stands, and what is waiting on whom. It looks the same from every step.</p>
      <section className={settingsCss.cardWitness} aria-label="Now">
        <Row left={<strong>Now</strong>} right={<Chip kind={underway(s) ? 'now' : 'muted'}>{s.progress.words}</Chip>} />
        {s.ended_note && <p className={settingsCss.note}>{s.ended_note}</p>}
        {/* A failed cutover, said where the stage is (janus#73). */}
        {s.state === 'rolling' && s.cutover_failure && <ToOutcome />}
        {underway(s) && !locked(s) && <WhoseMove />}
      </section>
      <StepList s={s} p={p} />
      <WaitingOnYou />
      {/* Her consents where her succession is read (janus#119). */}
      <HerConsents />
    </>
  );
}

function ToOutcome() {
  const go = useGo();
  return (
    <button type="button" className={settingsCss.linkButton} onClick={() => go('outcome')}>
      Why, and run it again ›
    </button>
  );
}

/** What of the succession waits on you (the bell's entries), each opening its page. */
function WaitingOnYou() {
  const go = useGo();
  const { entries } = useNeeds();
  if (entries.length === 0) return null;
  return (
    <section className={css.about} aria-label="Waiting on you">
      <h2 className={css.aboutHead}>Waiting on you</h2>
      {entries.map((e, i) => (
        <button key={`${e.kind}-${e.ref}-${i}`} type="button" className={css.waiting} onClick={() => go(needPage(e))}>
          <span style={{ flex: 1 }}>{e.about.words ?? 'Open the succession'}</span>
          <span aria-hidden>›</span>
        </button>
      ))}
    </section>
  );
}

/** Whose move it is in her workspace now, and the gate it waits on (janus#49). */
function WhoseMove() {
  const ws = useWorkspace();
  if (!ws.data) return null;
  return (
    <div className={css.whose} aria-label="Whose move" role="group">
      <Row left={<strong>Whose move</strong>} right={<Chip kind="hers">{ws.data.stage_words}</Chip>} />
      <p className={settingsCss.note}>{ws.data.whose_move}</p>
    </div>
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

