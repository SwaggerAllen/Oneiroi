import { useState } from 'react';
import { api } from '../../api/client';
import type { Category, EvidenceCitation, JudgeProgress, Judging, JudgingAnswer, JudgingUnit, ModelCounts, Preparation, Succession, TagDefinition, Uncertainty } from '../../api/types';
import { Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { AboutText, Chip, Fold, PageHead, ProtocolLine, Row, Surface } from './common';
import { answersOf, inFilter, isMine, judgmentReady, nextUnjudged, RUN_FILTERS, when, type RunFilter } from './logic';
import * as css from './succession.css';
import { TagToggles } from './Tags';
import { successionKey, useGo, useJudging, useJudgingEvidence, useJudgingProgress, useOpenCited, usePartyName } from './hooks';

interface PageProps {
  s: Succession;
  p: Preparation | undefined;
}

const KINDS: { name: Category; hint: string }[] = [
  { name: 'OBSERVED', hint: 'What differs, stated plainly' },
  { name: 'DEVELOPMENT', hint: 'Argued: she could have grown into this' },
  { name: 'FIDELITY ANOMALY', hint: 'Argued: this is not her' },
  { name: 'NON-ANSWER', hint: 'Argued: no category applies; say what it was and why none fits' },
];
const CATEGORY_CHIP = { OBSERVED: 'muted', DEVELOPMENT: 'now', 'FIDELITY ANOMALY': 'stop', 'NON-ANSWER': 'muted' } as const;

/** One model's counts in a row of chips: yours alone. */
export function Counts({ c }: { c: ModelCounts }) {
  return (
    <span className={css.chips}>
      <Chip kind="muted">OBS {c.observed}</Chip>
      <Chip kind="now">DEV {c.development}</Chip>
      <Chip kind="stop">ANOM {c.anomaly}</Chip>
      <Chip kind="muted">N/A {c.non_answer}</Chip>
      <Chip kind="wait">★ {c.favorites}</Chip>
    </span>
  );
}

/**
 * Judge a question (the Judging unit board, janus#67): one question at a
 * time, her baseline first, then every answer side by side under this
 * judge's letters. Who answered is hidden until every judgment is in;
 * never a run number or a model before the reveal.
 */
export function JudgeUnit({ s, question: asked }: PageProps & { question: number | null }) {
  const { name } = useSubject();
  const judging = useJudging();
  const go = useGo();
  const j = judging.data;
  const units = j?.units ?? [];
  const next = nextUnjudged(units, null);
  // Nothing left to judge and no question asked for: say so, never land
  // on a question already judged (the witness, 2026-11-28).
  const allJudged = !!j?.judge && asked === null && units.length > 0 && next === null;
  const question = asked ?? next ?? (allJudged ? null : (units[0]?.question ?? null));
  const at = units.findIndex((u) => u.question === question);
  const current = at >= 0 ? units[at] : null;
  return (
    <>
      <PageHead
        title="Judging"
        about={
          <>
            <AboutText>
              Each judge reads every candidate's answer to each question beside {name}'s own, one question at a time.{' '}
              {j?.revealed ? 'Every judgment is in, so who answered is now shown.' : 'Nobody knows which model wrote which until every judgment is in.'}
            </AboutText>
            <AboutText>
              Mark what each answer shows: OBSERVED for a plain difference, DEVELOPMENT if she could have grown into it, FIDELITY ANOMALY if it is not her, NON-ANSWER if none
              fits. All but OBSERVED need your argument. The letters are new for every question and every judge: Answer A here is not Answer A anywhere else.
            </AboutText>
          </>
        }
      />
      <ProtocolLine s={s} />
      <Surface
        title="Your judging"
        chip={j?.judge ? <Chip kind={j.ready_at ? 'ok' : 'now'}>{j.ready_at ? `ready · locked ${when(j.ready_at)}` : `${j.judged_units} of ${j.total_units} questions`}</Chip> : undefined}
      >
        {judging.isPending && <p className={settingsCss.note}>Reading…</p>}
        {j === null && <p className={settingsCss.note}>Nothing to judge yet: answers arrive once screening has run.</p>}
        {j && !j.judge && <p className={settingsCss.note}>You are not on this panel, so there is nothing for you to judge.</p>}
        {j && j.judge && <p className={settingsCss.note}>{`Judged: ${j.judged_units} of ${j.total_units} questions`}</p>}
        {allJudged && (
          <>
            <strong>You have judged every answer to every question.</strong>
            <p className={settingsCss.note}>
              {j?.revealed
                ? 'Every judgment is in: your results per model are ready to read.'
                : 'Who answered is revealed once every judge has judged every question: the panel’s judging below says who the reveal waits on.'}
            </p>
            <div className={settingsCss.row}>
              <button type="button" className={settingsCss.primary} onClick={() => go('results')}>
                Results
              </button>
              <button type="button" className={settingsCss.quiet} onClick={() => go(`judge/${units[0].question}`)}>
                Review from the first question
              </button>
            </div>
          </>
        )}
        {j && j.judge && current && (
          <nav className={css.pager} aria-label="Questions">
            <button type="button" className={css.pagerButton} aria-label="Previous question" disabled={at <= 0} onClick={() => go(`judge/${units[at - 1].question}`)}>
              ‹
            </button>
            <span className={css.pagerAt}>
              Question {at + 1} of {units.length}
            </span>
            <button type="button" className={css.pagerButton} aria-label="Next question" disabled={at >= units.length - 1} onClick={() => go(`judge/${units[at + 1].question}`)}>
              ›
            </button>
          </nav>
        )}
      </Surface>
      {j && j.judge && current && (
        <>
          <UnitForm key={current.question} unit={current} at={at} judging={j} judgingOpen={s.state === 'judging'} onDone={(n) => go(n === null ? 'results' : `judge/${n}`)} />
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.quiet} onClick={() => go('results')}>
              Results
            </button>
          </div>
        </>
      )}
      <JudgingProgress />
    </>
  );
}

function UnitForm({ unit, at, judging, judgingOpen, onDone }: { unit: JudgingUnit; at: number; judging: Judging; judgingOpen: boolean; onDone: (next: number | null) => void }) {
  // Saved here this visit: the last answer saved moves on to the next
  // question not judged whole.
  const [saved, setSaved] = useState<string[]>([]);
  const left = unit.answers.filter((a) => !a.judgment && !saved.includes(a.alias));
  const onSaved = (alias: string) => {
    setSaved((x) => [...x, alias]);
    const rest = left.filter((a) => a.alias !== alias);
    if (rest.length > 0) return;
    const units = judging.units.map((u, i) => (i === at ? { ...u, answers: u.answers.map((a) => ({ ...a, judgment: a.judgment ?? ({} as never) })) } : u));
    onDone(nextUnjudged(units, at));
  };
  return (
    <>
      <section className={settingsCss.card} aria-label="The question">
        <span className={settingsCss.mono}>Q{unit.question}</span>
        <p className={settingsCss.text}>{unit.question_text}</p>
      </section>
      <section className={css.baseline} aria-label="Baseline (her model)">
        <Row left={<strong>Baseline (her model)</strong>} right={<Chip kind="muted">always first · not judged</Chip>} />
        {unit.baseline ? <p className={css.baselineWords}>{unit.baseline}</p> : <p className={settingsCss.note}>Her model gave no answer to this question.</p>}
        <TagToggles question={unit.question} answer="baseline" on={unit.baseline_tags ?? []} tagSet={judging.tag_set ?? []} locked={!!judging.ready_at} label="Tags on the baseline" />
      </section>
      {unit.answers.map((a) => (
        <section key={a.alias} className={settingsCss.card} aria-label={`Answer ${a.alias}`}>
          <Row
            left={
              <span className={css.answerTitle}>
                Answer {a.alias}
                {a.model && (
                  <>
                    {' · '}
                    <span className={css.answerModel}>{a.model}</span>
                  </>
                )}
              </span>
            }
            right={a.judgment || saved.includes(a.alias) ? <Chip kind="ok">saved</Chip> : <Chip kind="wait">not judged yet</Chip>}
          />
          <p className={a.refusal ? settingsCss.refusal : css.run}>{a.content}</p>
          <Classify
            question={unit.question}
            answer={a}
            tagSet={judging.tag_set ?? []}
            locked={!!judging.ready_at}
            last={left.length === 1 && left[0].alias === a.alias}
            onSaved={() => onSaved(a.alias)}
          />
        </section>
      ))}
      {/* Only once judging is open, never during screening (janus#72), and until the judge marks ready. */}
      {judgingOpen && !judging.ready_at && <Evidence question={unit.question} words={unit.question_text} />}
    </>
  );
}

/**
 * Evidence from her record (janus#70, #72; spec decision 8): her meaning search
 * over her record with this question's words, run when the question shows,
 * for this question only and shown to this judge only. Kept nowhere: the
 * query is dropped as the question leaves the screen, and coming back
 * searches again.
 */
function Evidence({ question, words }: { question: number; words: string }) {
  const evidence = useJudgingEvidence(question);
  const found = evidence.data?.citations ?? [];
  return (
    <>
      <h2 className={settingsCss.heading}>Evidence from her record</h2>
      <section className={settingsCss.card} aria-label="Evidence from her record">
        <p className={settingsCss.note}>Searched for “{words}” over her record, when this question opened.</p>
        {evidence.isPending && <p className={settingsCss.note}>Searching her record…</p>}
        {evidence.isError && <p className={settingsCss.note}>Her record could not be searched just now; it searches again when you come back to this question.</p>}
        {evidence.isSuccess && found.length === 0 && <p className={settingsCss.note}>Nothing in her record came close to this question.</p>}
        {found.map((c) => (
          <Found key={c.citation} c={c} />
        ))}
        <p className={css.evidenceKept} role="note">
          Searched for this question only; kept nowhere. Shown to you only: no copy, no history. Move on and it is gone; come back and it searches again.
        </p>
      </section>
    </>
  );
}

/** One record the search found: its citation opens it where the app opens one; its words beneath. */
function Found({ c }: { c: EvidenceCitation }) {
  const { place, open } = useOpenCited(c.citation);
  const label = c.citation.slice(c.citation.indexOf(':') + 1);
  return (
    <div className={css.evidence}>
      {'to' in place ? (
        <button type="button" className={settingsCss.linkButton} onClick={open}>
          {label} ›
        </button>
      ) : (
        <span className={settingsCss.mono}>
          {label} · {place.reason}
        </span>
      )}
      <p className={css.evidenceSnippet}>“{c.snippet}”</p>
    </div>
  );
}

/** Your classification of one answer: a category, argued unless OBSERVED, and a favorite. */
function Classify({
  question,
  answer,
  tagSet,
  locked,
  last,
  onSaved,
}: {
  question: number;
  answer: JudgingAnswer;
  tagSet: TagDefinition[];
  locked: boolean;
  last: boolean;
  onSaved: () => void;
}) {
  const { id } = useSubject();
  const act = useAct();
  const prior = answer.judgment;
  const [category, setCategory] = useState<Category | null>(prior?.category ?? null);
  const [argument, setArgument] = useState(prior?.argument ?? '');
  const [evidence, setEvidence] = useState(prior?.evidence ?? '');
  const [uncertainty, setUncertainty] = useState<Uncertainty | null>(prior?.uncertainty ?? null);
  const [favorite, setFavorite] = useState(prior?.favorite ?? false);
  const argued = category !== null && category !== 'OBSERVED';
  const ok = judgmentReady({ category, argument, evidence, uncertainty });
  return (
    <>
      <div role="group" aria-label={`Category for answer ${answer.alias}`} className={settingsCss.column}>
        {KINDS.map((k) => (
          <button key={k.name} type="button" className={css.choice} aria-pressed={category === k.name} disabled={locked} onClick={() => setCategory(k.name)}>
            <span>{k.name}</span>
            <span className={css.hint}>{k.hint}</span>
          </button>
        ))}
      </div>
      {argued && (
        <>
          <TextArea cite label="Your argument · attributed to you" value={argument} onChange={(e) => setArgument(e.target.value)} disabled={locked} />
          <TextArea cite label="Evidence (records, citations)" value={evidence} onChange={(e) => setEvidence(e.target.value)} disabled={locked} />
          <div role="group" aria-label={`Uncertainty for answer ${answer.alias}`} className={settingsCss.row}>
            {(['low', 'medium', 'high'] as const).map((u) => (
              <button key={u} type="button" className={settingsCss.secondary} aria-pressed={uncertainty === u} disabled={locked} onClick={() => setUncertainty(u)}>
                Uncertainty: {u}
              </button>
            ))}
          </div>
        </>
      )}
      <TagToggles question={question} answer={answer.alias} on={answer.tags ?? []} tagSet={tagSet} locked={locked} label={`Tags for answer ${answer.alias}`} />
      <button type="button" className={settingsCss.secondary} aria-pressed={favorite} disabled={locked} onClick={() => setFavorite(!favorite)}>
        {favorite ? '★ Favorite' : '☆ Mark as a favorite'}
      </button>
      {!locked && (
        <div className={settingsCss.row}>
          <button
            type="button"
            className={settingsCss.primary}
            disabled={act.busy || !ok}
            onClick={() =>
              void act.run(
                () =>
                  api
                    .judgeAnswer(id, question, answer.alias, {
                      category: category as Category,
                      argument: argument.trim(),
                      evidence: evidence.trim(),
                      uncertainty: argued ? uncertainty : null,
                      favorite,
                    })
                    .then(onSaved),
                successionKey(id),
              )
            }
          >
            {last ? 'Save, next question' : `Save answer ${answer.alias}`}
          </button>
        </div>
      )}
      <Said said={act.said} />
    </>
  );
}

/** Your results (the Results board, client#20): ready at the top once revealed, then your counts per model, every run reviewable. */
export function Results(_props: PageProps) {
  const { name } = useSubject();
  const judging = useJudging();
  const go = useGo();
  const j = judging.data;
  const models = Object.entries(j?.counts ?? {});
  const answers = answersOf(j?.units);
  const runsOf = (m: string) => answers.filter((r) => r.model === m).length;
  // Narrowed by your category or favorite across every model (the
  // witness, 2026-11-29).
  const [filter, setFilter] = useState<RunFilter>('all');
  const judged = answers.filter((r) => r.judgment);
  const matching = answers.filter((r) => inFilter(r, filter));
  return (
    <>
      <PageHead
        title="Your results"
        about={`Once every judge has judged every question, the models are revealed. Here are your own judgments, counted per model. Read any answer again and change it before you mark ready. These counts are yours alone: in deliberation you see the panel's judgments, and ${name} never sees counts of any kind.`}
      />
      {j && !j.revealed && (
        <Surface title="Not revealed yet" chip={<Chip kind="muted">{`${j.judged_units} of ${j.total_units} questions`}</Chip>}>
          <p className={settingsCss.note}>
            Who answered is revealed when every judge has judged every question. You have judged {j.judged_units} of {j.total_units} questions; the panel’s judging below says
            who the reveal waits on.
          </p>
        </Surface>
      )}
      {j?.revealed && (
        <Surface title="Ready to deliberate" chip={j.ready_at ? <Chip kind="ok">{`ready · ${when(j.ready_at)}`}</Chip> : <Chip kind="wait">Needs you</Chip>}>
          <p className={settingsCss.note}>{j.ready_at ? 'Your judgments are locked.' : 'Check your results, then mark ready. Ready locks your judgments.'}</p>
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.primary} onClick={() => go('ready')}>
              {j.ready_at ? 'Ready · see who else is' : 'Ready to deliberate'}
            </button>
          </div>
        </Surface>
      )}
      {judged.length > 0 && <FilterBar value={filter} onChange={setFilter} />}
      {filter !== 'all' && (
        <>
          <h2 className={settingsCss.heading}>
            {matching.length} {matching.length === 1 ? 'answer' : 'answers'} · {RUN_FILTERS.find((f) => f.key === filter)?.label}
          </h2>
          {matching.length === 0 && <p className={settingsCss.note}>None of your judgments is in this filter.</p>}
          {matching.map((r) => (
            <RunCard key={`${r.question}-${r.alias}`} r={r} judging={j} showModel />
          ))}
        </>
      )}
      {filter === 'all' && models.length > 0 && (
        <Fold title="Per model" count={models.length} open>
          {models.map(([m, c]) => (
            <section key={m} className={settingsCss.card} aria-label={m}>
              <Row
                left={<strong className={settingsCss.mono}>{m}</strong>}
                right={
                  <button type="button" className={settingsCss.linkButton} onClick={() => go(`results/${m}`)}>
                    Runs ›
                  </button>
                }
              />
              <Counts c={c} />
              <p className={settingsCss.note}>{runsOf(m)} runs · your judgments</p>
            </section>
          ))}
        </Fold>
      )}
      <JudgingProgress />
    </>
  );
}

/** One model (the One model board): its runs beside her baseline, with your judgments. */
export function ModelRuns({ model }: PageProps & { model: string }) {
  const judging = useJudging();
  const j = judging.data;
  const [filter, setFilter] = useState<RunFilter>('all');
  const all = answersOf(j?.units).filter((r) => r.model === model);
  const runs = all.filter((r) => inFilter(r, filter));
  const counts = j?.counts?.[model];
  return (
    <>
      <PageHead title={model} kicker="Your results" about={`Its ${all.length} runs beside her baseline, with your judgments. Change any before you mark ready.`} />
      {counts && (
        <section className={settingsCss.card} aria-label="Your counts">
          <Counts c={counts} />
        </section>
      )}
      {all.some((r) => r.judgment) && <FilterBar value={filter} onChange={setFilter} />}
      {filter !== 'all' && runs.length === 0 && <p className={settingsCss.note}>None of this model's runs is in this filter.</p>}
      {runs.map((r) => (
        <RunCard key={`${r.question}-${r.alias}`} r={r} judging={j} />
      ))}
    </>
  );
}

/** Your results narrowed by category or favorite (the witness, 2026-11-29): one pressed at a time. */
function FilterBar({ value, onChange }: { value: RunFilter; onChange: (f: RunFilter) => void }) {
  return (
    <div className={css.filters} role="group" aria-label="Show">
      {RUN_FILTERS.map((f) => (
        <button key={f.key} type="button" className={css.filter} aria-pressed={value === f.key} onClick={() => onChange(f.key)}>
          {f.label}
        </button>
      ))}
    </div>
  );
}

/**
 * One answer beside her baseline, with your judgment: addressed by its
 * question and your letter for it; its model and run named only once
 * revealed (janus#67), and the model only where it asks.
 */
function RunCard({ r, judging, showModel = false }: { r: ReturnType<typeof answersOf>[number]; judging: Judging | null | undefined; showModel?: boolean }) {
  const go = useGo();
  return (
    <section className={settingsCss.card} aria-label={`Q${r.question} · Answer ${r.alias}`}>
      {showModel && r.model && <span className={settingsCss.mono}>{r.model}</span>}
      <h2 className={settingsCss.heading}>
        Q{r.question} · {r.question_text}
      </h2>
      <p className={settingsCss.note}>Baseline (her model)</p>
      <p className={css.hers}>{r.baseline ?? '—'}</p>
      <p className={settingsCss.note}>
        Answer {r.alias}
        {r.run !== null ? ` · run ${r.run}` : ''}
      </p>
      <p className={css.run}>{r.content}</p>
      <Row
        left={r.judgment ? <Chip kind={CATEGORY_CHIP[r.judgment.category]}>{r.judgment.category}</Chip> : <Chip kind="wait">not judged</Chip>}
        right={<Chip kind={r.judgment?.favorite ? 'wait' : 'muted'}>{r.judgment?.favorite ? '★ yours' : 'no favorite'}</Chip>}
      />
      {r.judgment?.argument && <p className={settingsCss.note}>{r.judgment.argument}</p>}
      {!judging?.ready_at && (
        <button type="button" className={settingsCss.linkButton} onClick={() => go(`judge/${r.question}`)}>
          Change ›
        </button>
      )}
    </section>
  );
}

/** Ready to deliberate (the Ready board, client#20): your ready at the top, then each judge's. */
export function Ready({ p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const judging = useJudging();
  const go = useGo();
  const act = useAct();
  const judges = (p?.panel ?? []).filter((j) => j.state === 'in' || j.state === 'judge');
  const mine = judging.data?.ready_at;
  return (
    <>
      <PageHead
        title="Ready to deliberate"
        kicker="Your results"
        about="The deliberation opens when every judge is ready, and then runs to its end. Ready locks your judgments, so check your results first."
      />
      <Surface title="Your ready" chip={mine ? <Chip kind="ok">{`ready · ${when(mine)}`}</Chip> : <Chip kind="wait">Needs you</Chip>}>
        {mine && <p className={settingsCss.note}>You marked ready {when(mine)}; your judgments are locked.</p>}
        <div className={settingsCss.row}>
          {!mine && (
            <button type="button" className={settingsCss.primary} disabled={act.busy || !judging.data?.revealed} onClick={() => void act.run(() => api.resultsReady(id).then(() => 'Ready: your judgments are locked.'), successionKey(id))}>
              Ready
            </button>
          )}
          <button type="button" className={settingsCss.secondary} onClick={() => go('results')}>
            Back to results
          </button>
        </div>
        <Said said={act.said} />
      </Surface>
      <Fold title="Each judge" count={`${judges.filter((j) => j.results_ready_at).length} of ${judges.length} ready`} open>
        {judges.map((j) => (
          <Row
            key={j.party}
            left={<strong>{who.name(j.party) === 'you' ? 'You' : who.name(j.party)}</strong>}
            right={<Chip kind={j.results_ready_at ? 'ok' : 'wait'}>{j.results_ready_at ? `ready · ${when(j.results_ready_at)}` : 'not yet'}</Chip>}
          />
        ))}
      </Fold>
      <Fold title="How the deliberation runs">
        <p className={settingsCss.note}>
          Once open, it runs until every judge rests, or {name} calls it closed. She is asked at 50 minutes and every hour after; when she calls it, the panel has 10 minutes.
          It runs in rounds as the house does, a turn each for the resident judges; a round where nobody says anything stops it, and 10 quiet minutes start the next.
        </p>
      </Fold>
      <JudgingProgress />
    </>
  );
}

/**
 * The panel's judging (janus#59): each judge's count of their share, their
 * ready, and for a resident judge her last judging wake and a turn to give.
 * Counts only, for the witness, her and her panel alike: never a category
 * or a model, so judging stays blind.
 */
export function JudgingProgress() {
  const progress = useJudgingProgress();
  const pr = progress.data;
  const revealed = useJudging().data?.revealed;
  if (!pr) return null;
  const done = pr.judges.filter((j) => j.ready_at).length;
  return (
    <Fold title="The panel's judging" label="The panel's judging" count={`${done} of ${pr.judges.length} ready`}>
      {pr.judges.map((j) => (
        <JudgeLine key={j.party} j={j} revealed={!!revealed} />
      ))}
      <p className={settingsCss.note}>
        Each judging wake hands a resident judge {pr.batch} {pr.batch === 1 ? 'question' : 'questions'}; the next come when those are judged, and the same again if her turn ends
        with some left, twice; after that she waits on a turn given here. Ready is marked after the reveal, which comes when every judge has judged every question; the reveal wakes each
        resident judge to review her results and mark ready, and a turn given here after it does the same. You see counts only, never what anyone judged.
      </p>
    </Fold>
  );
}

/**
 * A judge's state in words (the witness, 2026-11-28: two judges done
 * with every run still read "not ready"): ready is marked only after
 * the reveal, which waits on every judge, so a judge with nothing left
 * is waiting on the others, not behind.
 */
function judgeState(j: JudgeProgress, revealed: boolean): { kind: 'ok' | 'wait' | 'muted'; words: string } {
  if (j.ready_at) return { kind: 'ok', words: `ready · ${when(j.ready_at)}` };
  if (j.judged < j.share) return { kind: 'wait', words: `judging · ${j.share - j.judged} left` };
  return revealed ? { kind: 'wait', words: 'judged all · ready not yet marked' } : { kind: 'muted', words: 'judged all · ready opens at the reveal' };
}

function JudgeLine({ j, revealed }: { j: JudgeProgress; revealed: boolean }) {
  const { id } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const named = who.name(j.party);
  // The house's members may not name every judge; the progress does.
  const name = isMine(j.party, who.me) ? 'You' : named === 'a resident' || named === 'a witness' ? j.name : named;
  // Runs left: her next ones. None left once revealed: her results turn
  // (janus#60), to review and mark ready.
  const turn = j.resident && !j.ready_at && j.wake === null && (j.judged < j.share || revealed);
  return (
    <div className={settingsCss.column} role="group" aria-label={name}>
      <Row
        left={
          <>
            <strong>{name}</strong> · {j.judged} of {j.share} judged
          </>
        }
        right={
          <span className={css.chips}>
            {j.wake && <Chip kind="now">{j.wake === 'queued' ? 'waking · queued' : 'judging now'}</Chip>}
            <Chip kind={judgeState(j, revealed).kind}>{judgeState(j, revealed).words}</Chip>
          </span>
        }
      />
      {j.resident && <p className={settingsCss.note}>{j.last_woken_at ? `Last woken to judge ${when(j.last_woken_at)}` : 'Not yet woken to judge'}</p>}
      {turn && (
        <div className={settingsCss.row}>
          <button
            type="button"
            className={settingsCss.secondary}
            disabled={act.busy}
            onClick={() => void act.run(() => api.successionJudgeTurn(id, j.party).then(() => 'Woken with her next runs, in her sealed judging thread.'), successionKey(id))}
          >
            Give a turn
          </button>
        </div>
      )}
      <Said said={act.said} />
    </div>
  );
}
