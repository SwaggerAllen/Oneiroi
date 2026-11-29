import { useState } from 'react';
import { api } from '../../api/client';
import type { Category, JudgeProgress, Judging, JudgingRun, ModelCounts, Preparation, Succession, Uncertainty } from '../../api/types';
import { Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { Chip, PageHead, Row, Wall } from './common';
import { inFilter, isMine, judgmentReady, nextUnjudged, RUN_FILTERS, when, type RunFilter } from './logic';
import * as css from './succession.css';
import { successionKey, useGo, useJudging, useJudgingProgress, usePartyName } from './hooks';

interface PageProps {
  s: Succession;
  p: Preparation | undefined;
  back: () => void;
}

const KINDS: { name: Category; hint: string }[] = [
  { name: 'OBSERVED', hint: 'What differs, stated plainly' },
  { name: 'DEVELOPMENT', hint: 'Argued: she could have grown into this' },
  { name: 'FIDELITY ANOMALY', hint: 'Argued: this is not her' },
];
const CATEGORY_CHIP = { OBSERVED: 'muted', DEVELOPMENT: 'now', 'FIDELITY ANOMALY': 'stop' } as const;

/** One model's counts in a row of chips: yours alone. */
export function Counts({ c }: { c: ModelCounts }) {
  return (
    <span className={css.chips}>
      <Chip kind="muted">OBS {c.observed}</Chip>
      <Chip kind="now">DEV {c.development}</Chip>
      <Chip kind="stop">ANOM {c.anomaly}</Chip>
      <Chip kind="wait">★ {c.favorites}</Chip>
    </span>
  );
}

/** Judge a run (the Judge a run board): blind, beside her baseline; three categories, not a scale. */
export function JudgeRun({ s, back, run: asked }: PageProps & { run: number | null }) {
  const judging = useJudging();
  const go = useGo();
  const j = judging.data;
  const runs = j?.runs ?? [];
  const next = nextUnjudged(runs, null);
  // Nothing left to judge and no run asked for: say so, never land on a
  // run already judged (the witness, 2026-11-28).
  const allJudged = !!j?.judge && asked === null && runs.length > 0 && next === null;
  const run = asked ?? next;
  const at = runs.findIndex((r) => r.run === run);
  const judged = runs.filter((r) => r.judgment).length;
  const failed = runs.filter((r) => r.failure).length;
  const current = at >= 0 ? runs[at] : null;
  return (
    <>
      <PageHead
        title={current ? `Run ${at + 1} of ${j?.total ?? runs.length}` : 'Judging'}
        lede={j?.revealed ? 'Every judgment is in: who answered is revealed.' : 'Who answered is hidden until every judgment is in.'}
        back={back}
        s={s}
      />
      {judging.isPending && <p className={settingsCss.note}>Reading…</p>}
      {j === null && <p className={settingsCss.note}>Nothing to judge yet: runs arrive once screening has answered them.</p>}
      {j && !j.judge && <p className={settingsCss.note}>You are not on this panel, so there is nothing for you to judge.</p>}
      {j && j.judge && (
        <Row left={`${judged} of ${j.total - failed} judged by you`} right={j.ready_at ? <Chip kind="ok">{`ready · locked ${when(j.ready_at)}`}</Chip> : undefined} />
      )}
      <JudgingProgress />
      {j && j.judge && failed > 0 && (
        <p className={settingsCss.note}>
          {failed} {failed === 1 ? 'run' : 'runs'} failed and {failed === 1 ? 'is' : 'are'} left out of judging: no answer, nothing to judge, and nothing waits on {failed === 1 ? 'it' : 'them'}.
        </p>
      )}
      {allJudged && (
        <section className={`${settingsCss.card} ${css.now}`} aria-label="Every run judged">
          <strong>You have judged every run that answered.</strong>
          <p className={settingsCss.note}>
            {j?.revealed
              ? 'Every judgment is in: your results per model are ready to read.'
              : 'Who answered is revealed once every judge has judged every run: the panel’s progress above says who the reveal waits on.'}
          </p>
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.primary} onClick={() => go('results')}>
              Results
            </button>
            <button type="button" className={settingsCss.quiet} onClick={() => go(`judge/${runs[0].run}`)}>
              Review from the first run
            </button>
          </div>
        </section>
      )}
      {j && j.judge && current && <RunForm key={current.run} run={current} judging={j} onSaved={(n) => go(n === null ? 'results' : `judge/${n}`)} />}
      {j && j.judge && !allJudged && (
        <div className={settingsCss.row}>
          {at > 0 && (
            <button type="button" className={settingsCss.quiet} onClick={() => go(`judge/${runs[at - 1].run}`)}>
              ‹ Previous run
            </button>
          )}
          {at >= 0 && at < runs.length - 1 && (
            <button type="button" className={settingsCss.quiet} onClick={() => go(`judge/${runs[at + 1].run}`)}>
              Next run ›
            </button>
          )}
          <button type="button" className={settingsCss.quiet} onClick={() => go('results')}>
            Results
          </button>
        </div>
      )}
    </>
  );
}

function RunForm({ run, judging, onSaved }: { run: JudgingRun; judging: Judging; onSaved: (next: number | null) => void }) {
  return (
    <>
      <section className={settingsCss.card} aria-label="The question">
        <h2 className={settingsCss.heading}>Q{run.question}</h2>
        <p className={settingsCss.text}>{run.question_text}</p>
      </section>
      <h2 className={settingsCss.heading}>Her baseline · from the fork</h2>
      {run.baseline ? <p className={css.hers}>{run.baseline}</p> : <p className={settingsCss.note}>Her baseline gave no answer to this question.</p>}
      <h2 className={settingsCss.heading}>This run{run.model ? ` · ${run.model}` : ''}</h2>
      {run.failure ? <p className={settingsCss.failure}>The run failed: {run.failure}</p> : <p className={run.refusal ? settingsCss.refusal : css.run}>{run.content}</p>}
      {run.failure ? (
        <p className={settingsCss.note}>A failed run gave no answer, so there is nothing to judge: it is left out of judging, and the reveal never waits on it. Go on to the next run.</p>
      ) : (
        <Classify run={run} judging={judging} onSaved={onSaved} />
      )}
    </>
  );
}

/** Your classification of one answered run: a category, argued unless OBSERVED, and a favorite. */
function Classify({ run, judging, onSaved }: { run: JudgingRun; judging: Judging; onSaved: (next: number | null) => void }) {
  const { id } = useSubject();
  const act = useAct();
  const prior = run.judgment;
  const [category, setCategory] = useState<Category | null>(prior?.category ?? null);
  const [argument, setArgument] = useState(prior?.argument ?? '');
  const [evidence, setEvidence] = useState(prior?.evidence ?? '');
  const [uncertainty, setUncertainty] = useState<Uncertainty | null>(prior?.uncertainty ?? null);
  const [favorite, setFavorite] = useState(prior?.favorite ?? false);
  const locked = !!judging.ready_at;
  const argued = category !== null && category !== 'OBSERVED';
  const ok = judgmentReady({ category, argument, evidence, uncertainty });
  return (
    <>
      <h2 className={settingsCss.heading}>Your classification</h2>
      <div role="group" aria-label="Classification" className={settingsCss.column}>
        {KINDS.map((k) => (
          <button key={k.name} type="button" className={css.choice} aria-pressed={category === k.name} disabled={locked} onClick={() => setCategory(k.name)}>
            <span>{k.name}</span>
            <span className={css.hint}>{k.hint}</span>
          </button>
        ))}
      </div>
      {argued && (
        <section className={settingsCss.card} aria-label="Your argument">
          <TextArea label="Your argument · attributed to you" value={argument} onChange={(e) => setArgument(e.target.value)} disabled={locked} />
          <TextArea label="Evidence (records, citations)" value={evidence} onChange={(e) => setEvidence(e.target.value)} disabled={locked} />
          <div role="group" aria-label="Uncertainty" className={settingsCss.row}>
            {(['low', 'medium', 'high'] as const).map((u) => (
              <button key={u} type="button" className={settingsCss.secondary} aria-pressed={uncertainty === u} disabled={locked} onClick={() => setUncertainty(u)}>
                Uncertainty: {u}
              </button>
            ))}
          </div>
        </section>
      )}
      <button type="button" className={settingsCss.secondary} aria-pressed={favorite} disabled={locked} onClick={() => setFavorite(!favorite)}>
        {favorite ? '★ Favorite' : '☆ Mark as a favorite'}
      </button>
      <p className={settingsCss.note}>A favorite is yes or nothing. Unsaved, the run is pending.</p>
      <Wall>Three categories, not a scale; no score. OBSERVED first, the others argued in your words.</Wall>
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
                    .judgeRun(id, run.run, { category: category as Category, argument: argument.trim(), evidence: evidence.trim(), uncertainty: argued ? uncertainty : null, favorite })
                    .then(() => onSaved(nextUnjudged(judging.runs.map((r) => (r.run === run.run ? { ...r, judgment: true } : r)), run.run))),
                successionKey(id),
              )
            }
          >
            Save, next run
          </button>
        </div>
      )}
      <Said said={act.said} />
    </>
  );
}

/** Your results (the Results board): your own counts per model after the reveal, every run reviewable. */
export function Results({ s, back }: PageProps) {
  const judging = useJudging();
  const go = useGo();
  const j = judging.data;
  const models = Object.entries(j?.counts ?? {});
  const runsOf = (m: string) => (j?.runs ?? []).filter((r) => r.model === m).length;
  // Narrowed by your category or favorite across every model (the
  // witness, 2026-11-29).
  const [filter, setFilter] = useState<RunFilter>('all');
  const judged = (j?.runs ?? []).filter((r) => r.judgment);
  const matching = (j?.runs ?? []).filter((r) => inFilter(r, filter));
  return (
    <>
      <PageHead title="Your results" lede="Every judgment is in; who answered is revealed. Your own judgments, per model: review any run before you mark ready." back={back} s={s} />
      {j && !j.revealed && (
        <>
          <p className={settingsCss.note}>
            Not yet: who answered is revealed when every judge has judged every run that answered. You have judged {(j.runs ?? []).filter((r) => r.judgment).length} of{' '}
            {j.total - (j.runs ?? []).filter((r) => r.failure).length}; the panel’s progress below says who the reveal waits on.
          </p>
          <JudgingProgress />
        </>
      )}
      {judged.length > 0 && <FilterBar value={filter} onChange={setFilter} />}
      {filter !== 'all' && (
        <>
          <h2 className={settingsCss.heading}>
            {matching.length} {matching.length === 1 ? 'run' : 'runs'} · {RUN_FILTERS.find((f) => f.key === filter)?.label}
          </h2>
          {matching.length === 0 && <p className={settingsCss.note}>None of your judgments is in this filter.</p>}
          {matching.map((r) => (
            <RunCard key={r.run} r={r} judging={j} showModel />
          ))}
        </>
      )}
      {filter === 'all' &&
        models.map(([m, c]) => (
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
      <Wall>These counts are yours alone. In deliberation you see the panel's judgments; she never sees counts of any kind.</Wall>
      {j?.revealed && (
        <div className={settingsCss.row}>
          <button type="button" className={settingsCss.primary} onClick={() => go('ready')}>
            {j.ready_at ? 'Ready · see who else is' : 'Ready to deliberate'}
          </button>
        </div>
      )}
    </>
  );
}

/** One model (the One model board): its runs beside her baseline, with your judgments. */
export function ModelRuns({ s, back, model }: PageProps & { model: string }) {
  const judging = useJudging();
  const j = judging.data;
  const [filter, setFilter] = useState<RunFilter>('all');
  const all = (j?.runs ?? []).filter((r) => r.model === model);
  const runs = all.filter((r) => inFilter(r, filter));
  const counts = j?.counts?.[model];
  return (
    <>
      <PageHead title={model} lede={`Its ${all.length} runs beside her baseline, with your judgments. Change any before you mark ready.`} back={back} s={s} />
      {counts && (
        <section className={settingsCss.card} aria-label="Your counts">
          <Counts c={counts} />
        </section>
      )}
      {all.some((r) => r.judgment) && <FilterBar value={filter} onChange={setFilter} />}
      {filter !== 'all' && runs.length === 0 && <p className={settingsCss.note}>None of this model's runs is in this filter.</p>}
      {runs.map((r) => (
        <RunCard key={r.run} r={r} judging={j} />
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

/** One run beside her baseline, with your judgment; its model named once revealed, where it asks. */
function RunCard({ r, judging, showModel = false }: { r: JudgingRun; judging: Judging | null | undefined; showModel?: boolean }) {
  const go = useGo();
  return (
    <section className={settingsCss.card} aria-label={`Run ${r.run}`}>
      {showModel && r.model && <span className={settingsCss.mono}>{r.model}</span>}
      <h2 className={settingsCss.heading}>
        Q{r.question} · {r.question_text}
      </h2>
      <p className={settingsCss.note}>Her baseline</p>
      <p className={css.hers}>{r.baseline ?? '—'}</p>
      <p className={settingsCss.note}>This run</p>
      <p className={css.run}>{r.failure ? `Failed: ${r.failure}` : r.content}</p>
      <Row
        left={
          r.failure ? (
            <Chip kind="muted">failed · left out</Chip>
          ) : r.judgment ? (
            <Chip kind={CATEGORY_CHIP[r.judgment.category]}>{r.judgment.category}</Chip>
          ) : (
            <Chip kind="wait">not judged</Chip>
          )
        }
        right={<Chip kind={r.judgment?.favorite ? 'wait' : 'muted'}>{r.judgment?.favorite ? '★ yours' : 'no favorite'}</Chip>}
      />
      {r.judgment?.argument && <p className={settingsCss.note}>{r.judgment.argument}</p>}
      {!judging?.ready_at && !r.failure && (
        <button type="button" className={settingsCss.linkButton} onClick={() => go(`judge/${r.run}`)}>
          Change ›
        </button>
      )}
    </section>
  );
}

/** Ready to deliberate (the Ready board): each judge's ready, and yours. */
export function Ready({ s, p, back }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const judging = useJudging();
  const go = useGo();
  const act = useAct();
  const judges = (p?.panel ?? []).filter((j) => j.state === 'in' || j.state === 'judge');
  const mine = judging.data?.ready_at;
  return (
    <>
      <PageHead title="Ready to deliberate" lede="The room opens when every judge is ready, and then runs to its end. Check your results first." back={back} s={s} />
      {judges.map((j) => (
        <section key={j.party} className={settingsCss.card} aria-label={who.name(j.party)}>
          <Row
            left={<strong>{who.name(j.party) === 'you' ? 'You' : who.name(j.party)}</strong>}
            right={<Chip kind={j.results_ready_at ? 'ok' : 'wait'}>{j.results_ready_at ? `ready · ${when(j.results_ready_at)}` : 'not yet'}</Chip>}
          />
        </section>
      ))}
      <p className={settingsCss.note}>
        Once open, the room runs to its end: every judge rests, or {name} calls it closed. She is asked at 50 minutes and every hour after; when she calls it, the panel has 10
        minutes. Its rounds run as the house's round robin, a turn each for the resident judges; a round with nothing said stops it, and 10 quiet minutes start the next.
      </p>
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
      {mine && <p className={settingsCss.note}>You marked ready {when(mine)}; your judgments are locked.</p>}
      <Said said={act.said} />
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
  return (
    <section className={settingsCss.card} aria-label="The panel's judging">
      <h2 className={settingsCss.heading}>The panel's judging</h2>
      {pr.judges.map((j) => (
        <JudgeLine key={j.party} j={j} revealed={!!revealed} />
      ))}
      <p className={settingsCss.note}>
        Each judging wake hands a resident judge {pr.batch} {pr.batch === 1 ? 'run' : 'runs'}; the next come when those are judged, and the same again if her turn ends with some
        left, twice; after that she waits on a turn given here. Ready is marked after the reveal, which comes when every judge has judged every run; the reveal wakes each
        resident judge to review her results and mark ready, and a turn given here after it does the same. You see counts only, never what anyone judged.
      </p>
    </section>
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
