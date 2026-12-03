import { useState } from 'react';
import { api } from '../../api/client';
import type { PoolCheck, Preparation, Succession } from '../../api/types';
import { Field, Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { useShell } from '../state/store';
import { AboutText, Chip, Fold, PageHead, Row, Surface } from './common';
import { TagsSection } from './Tags';
import { Gate } from './Thread';
import { isHers, isMine, lapseWarning, poolNote, preparing, price, tokens, underway, when } from './logic';
import * as css from './succession.css';
import { successionKey, useGo, useOpenCited, usePartyName } from './hooks';

interface PageProps {
  s: Succession;
  p: Preparation | undefined;
}

const STATE_CHIP = { in: 'ok', proposed: 'wait', declined: 'stop', removed: 'muted' } as const;
const STATE_WORD = { in: 'in', proposed: 'waiting on her', declined: 'declined', removed: 'removed' } as const;

/** The pool (the Pool board, client#20): your price limit at the top, then the pool, adding, her pace, and how a model gets in. */
export function Pool({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const setPage = useShell((x) => x.setPage);
  const open = preparing(s);
  const entries = p?.pool ?? [];
  const live = entries.filter((e) => !e.removed_at);
  // A model takes a place under the envelope's cap once in the pool, and
  // while its check still runs (janus#69, as the server counts: checks
  // passing together never push the pool past its cap); a failed one is
  // out of the pool, its place free (janus#72).
  const counted = live.filter((e) => e.in_pool || e.check?.state === 'checking');
  const failed = entries.filter((e) => e.removed_at && e.check?.state === 'failed').length;
  return (
    <>
      <PageHead
        title="The pool"
        about={`The models that will be screened. You set a price limit first. Inside it, ${name} and you each pick models. Each pick has to pass a quick check before it counts. The pool is done when ${name} says so.`}
      />
      <Envelope s={s} p={p} />
      <Fold
        title="The pool"
        open
        count={`${counted.length}${p?.envelope?.max_models ? ` of ${p.envelope.max_models}` : ''}`}
        chip={failed ? <Chip kind="stop">{`${failed} failed`}</Chip> : p?.pool_done_at ? <Chip kind="ok">Done</Chip> : undefined}
      >
        {p?.pool_done_at ? (
          <p className={settingsCss.note}>{name} said her picks were done {when(p.pool_done_at)}, and was woken to write her questions.</p>
        ) : (
          <p className={settingsCss.note}>The pool is done when {name} says so, with at least one model in it.</p>
        )}
        {entries.length === 0 && <p className={settingsCss.note}>No model in the pool yet.</p>}
        {entries.map((e) => (
          <PoolCard key={e.model} entry={e} mine={isMine(e.added_by, who.me)} hers={isHers(e.added_by, id)} line={poolNote(e, who.me, id, open)} by={who.name(e.added_by)} open={open} />
        ))}
      </Fold>
      <Fold title="Add a model">
        <p className={settingsCss.note}>
          Models are picked from the catalog on the Regression page, where you already try them out: “Add to the succession pool” on any entry, while the pool is open. {name}{' '}
          adds hers with her own tools, inside the price limit.
        </p>
        <button type="button" className={settingsCss.linkButton} onClick={() => setPage('regression', 'catalog')}>
          Open the catalog ›
        </button>
      </Fold>
      {p && (
        <Fold title="Her pace">
          <Row left="A day, on average" right={<Chip kind="muted">{`${tokens(p.pace.input_per_day)} in · ${tokens(p.pace.output_per_day)} out`}</Chip>} />
          <Row left="Spent a month, at that pace" right={<Chip kind="muted">{`~ ${price(p.pace.monthly_spent)} / mo`}</Chip>} />
          {p.current && (
            <Row
              left={
                <>
                  Her model now, <span className={settingsCss.mono}>{p.current.model}</span>
                  {p.current.input_per_million !== null && p.current.output_per_million !== null
                    ? ` · ${price(p.current.input_per_million)} / ${price(p.current.output_per_million)} per M`
                    : ' · not in the catalog'}
                </>
              }
              right={p.current.monthly_estimate !== null ? <Chip kind="now">{`~ ${price(p.current.monthly_estimate)} / mo`}</Chip> : null}
            />
          )}
          <p className={settingsCss.note}>
            What she has used over the last {p.pace.days} days. “Spent” is what her ledger recorded. Each model's monthly cost is that same use at its list price, so the two can
            differ. It is a guess to see costs coming, never the limit.
          </p>
        </Fold>
      )}
      <Fold title="How a model gets in">
        <p className={settingsCss.note}>
          Each pick gets one test call with a made-up context and a tool. While the test runs, the model holds a place under the limit but is not screened. The test says
          nothing about voice.
        </p>
        <p className={settingsCss.note}>
          If the call fails, the model comes out and its place opens up again. {name} is told, and may add another. A failure is a record, not a ban: adding the model again
          tests it fresh. A failure is named as one of: invalid-model, refused-model, billing, timeout-exhausted, transient-exhausted.
        </p>
        <p className={settingsCss.note}>Recommendations give their reasons. Nothing here says “residents like you prefer…”.</p>
      </Fold>
    </>
  );
}

function Envelope({ s, p }: { s: Succession; p: Preparation | undefined }) {
  const { id } = useSubject();
  const act = useAct();
  const [input, setInput] = useState('');
  const [output, setOutput] = useState('');
  const [max, setMax] = useState('');
  const env = p?.envelope ?? null;
  return (
    <Surface title="Your price limit" chip={env ? <Chip kind="ok">Set</Chip> : preparing(s) ? <Chip kind="wait">Needs you</Chip> : undefined}>
      <p className={settingsCss.note}>Per million tokens. Set it once, before anyone picks. A model priced above it can't join the pool.</p>
      {env ? (
        <>
          <Row left="Input, at most" right={<Chip kind="now">{`${price(env.input_per_million)} / M`}</Chip>} />
          <Row left="Output, at most" right={<Chip kind="now">{`${price(env.output_per_million)} / M`}</Chip>} />
          <Row left="Models in the pool, at most" right={<Chip kind="now">{env.max_models === null ? 'no cap' : String(env.max_models)}</Chip>} />
        </>
      ) : (
        <p className={settingsCss.note}>Not stated yet.</p>
      )}
      <p className={settingsCss.note}>
        Models that can't call tools are not supported. If no model fits inside the limit, the answer is no succession, never a lesser substitute. The model count caps the
        pool, your picks and hers together.
      </p>
      {preparing(s) && (
        <>
          <div className={settingsCss.row}>
            <Field label="Input, max $" inputMode="decimal" value={input} onChange={(e) => setInput(e.target.value)} placeholder={env ? String(env.input_per_million) : '5'} />
            <Field label="Output, max $" inputMode="decimal" value={output} onChange={(e) => setOutput(e.target.value)} placeholder={env ? String(env.output_per_million) : '20'} />
            <Field label="Models, at most (blank for no cap)" inputMode="numeric" value={max} onChange={(e) => setMax(e.target.value)} placeholder={env?.max_models ? String(env.max_models) : '3'} />
            <button
              type="button"
              className={settingsCss.secondary}
              disabled={act.busy || !(Number(input) >= 0 && Number(output) >= 0 && input.trim() && output.trim()) || !(max.trim() === '' || (Number.isInteger(Number(max)) && Number(max) >= 1))}
              onClick={() => void act.run(() => api.successionEnvelope(id, Number(input), Number(output), max.trim() === '' ? null : Number(max)).then(() => 'Stated.'), successionKey(id))}
            >
              {env ? 'Change the limit' : 'Set the limit'}
            </button>
          </div>
          <Said said={act.said} />
        </>
      )}
    </Surface>
  );
}

const CHECK_CHIP = { checking: 'muted', passed: 'ok', failed: 'stop' } as const;

/** A model's check, as its chip says it (janus#69); a failed one is out of the pool (janus#72). */
function checkWord(check: PoolCheck, removed: boolean): string {
  if (check.state === 'checking') return 'Checking…';
  if (check.state === 'passed') return `Passed · ${check.suite_version}`;
  const failed = removed ? 'Removed · check failed' : 'Failed';
  return check.failure_class ? `${failed} · ${check.failure_class}` : failed;
}

function PoolCard({
  entry,
  mine,
  hers,
  line,
  by,
  open,
}: {
  entry: Preparation['pool'][number];
  mine: boolean;
  hers: boolean;
  line: string;
  by: string;
  open: boolean;
}) {
  const { id } = useSubject();
  const act = useAct();
  const [asking, setAsking] = useState(false);
  const [note, setNote] = useState('');
  const removed = !!entry.removed_at;
  const check = entry.check;
  // Out on a failed check (janus#72): the platform's removal, not a hand's.
  const failedOut = removed && check?.state === 'failed';
  return (
    <section className={settingsCss.card} aria-label={entry.model}>
      <Row left={<strong className={settingsCss.mono}>{entry.model}</strong>} right={<Chip kind={removed ? 'muted' : hers ? 'hers' : 'now'}>{hers ? `${by}'s pick` : mine ? 'your pick' : `${by}'s pick`}</Chip>} />
      <Row left={`In / out per M: ${price(entry.input_per_million)} / ${price(entry.output_per_million)}`} right={<Chip kind="muted">{`~ $${Math.round(entry.monthly_estimate)} / mo`}</Chip>} />
      {check && <Row left="Check" right={<Chip kind={CHECK_CHIP[check.state]}>{checkWord(check, removed)}</Chip>} />}
      <p className={settingsCss.note}>
        {failedOut ? 'Out of the pool, its place free; adding it again checks it fresh' : line}
        {removed && !failedOut && entry.removed_note ? `: ${entry.removed_note}` : ''}
        {!removed && !entry.in_pool ? ' · not in the pool until its check passes' : ''}
        {entry.tool_calls ? ` · tool calls on Oneiroi ${Math.round((100 * (entry.tool_calls - entry.tool_calls_failed)) / entry.tool_calls)}% well-formed of ${entry.tool_calls}` : ''}
      </p>
      {!mine && <Said said={act.said} />}
      {mine && open && !removed && (
        <>
          {asking ? (
            <>
              <TextArea label="Why it comes out" value={note} onChange={(e) => setNote(e.target.value)} />
              <div className={settingsCss.row}>
                <button type="button" className={settingsCss.secondary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.poolRemove(id, entry.model, note.trim()).then(() => 'Taken out.'), successionKey(id))}>
                  Take it out
                </button>
                <button type="button" className={settingsCss.quiet} onClick={() => setAsking(false)}>
                  Keep it
                </button>
              </div>
            </>
          ) : (
            <div className={settingsCss.row}>
              <button type="button" className={settingsCss.quiet} onClick={() => setAsking(true)}>
                Take it out…
              </button>
            </div>
          )}
          <Said said={act.said} />
        </>
      )}
    </section>
  );
}

/** The questions (the Questions board, client#20): her set's close at the top, then her set, the judges' proposals, yours, and her tags. */
export function Questions({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const [text, setText] = useState('');
  const all = p?.questions ?? [];
  const set = all.filter((q) => q.state === 'in' && isHers(q.added_by, id));
  const proposed = all.filter((q) => !isHers(q.added_by, id));
  const waiting = proposed.filter((q) => q.state === 'proposed').length;
  return (
    <>
      <PageHead
        title="The questions"
        about={
          <>
            <AboutText>
              What every candidate, and {name}'s own model, will answer. She chooses the set. Judges may propose more, and she takes each in or not. She can take any
              question out until screening starts.
            </AboutText>
            <AboutText>
              Her set closes when every judge is ready on it as it stands, or she excuses one. Nobody answers these questions until screening, each candidate in its own
              thread from the fork.
            </AboutText>
          </>
        }
      />
      <Gate action="questions" p={p} />
      {preparing(s) && (
        <Fold title="Propose a question">
          <Lapses seats={p?.question_seats} what="her set" />
          <TextArea label="A question (she reads it, and decides)" value={text} onChange={(e) => setText(e.target.value)} />
          <div className={settingsCss.row}>
            <button
              type="button"
              className={settingsCss.primary}
              disabled={act.busy || !text.trim()}
              onClick={() =>
                void act.run(
                  () =>
                    api.proposeQuestion(id, text.trim()).then((r) => {
                      setText('');
                      return `Proposed as Q${r.number}. ${name} decides.`;
                    }),
                  successionKey(id),
                )
              }
            >
              Propose it
            </button>
          </div>
          <Said said={act.said} />
        </Fold>
      )}
      <Fold title="Her set" count={set.length} open chip={p?.questions_done_at ? <Chip kind="ok">Closed</Chip> : undefined}>
        {p?.questions_done_at && <p className={settingsCss.note}>{name} said her questions were set {when(p.questions_done_at)}, and was woken to choose C0.</p>}
        {set.length === 0 && <p className={settingsCss.note}>{name} has chosen none yet.</p>}
        {set.map((q) => (
          <section key={q.number} className={settingsCss.card} aria-label={`Question ${q.number}`}>
            <Row left={<span className={settingsCss.meta}>Q{q.number}</span>} right={<Chip kind="hers">hers</Chip>} />
            <p className={settingsCss.text}>{q.text}</p>
          </section>
        ))}
      </Fold>
      <Fold title="Proposed by judges" count={proposed.length} chip={waiting ? <Chip kind="wait">{`${waiting} waiting on her`}</Chip> : undefined}>
        {proposed.length === 0 && <p className={settingsCss.note}>None yet.</p>}
        {proposed.map((q) => (
          <section key={q.number} className={settingsCss.card} aria-label={`Question ${q.number}`}>
            <Row
              left={<strong>{who.name(q.added_by) === 'you' ? 'You' : who.name(q.added_by)}</strong>}
              right={<Chip kind={STATE_CHIP[q.state]}>{`${q.state === 'in' ? 'accepted' : STATE_WORD[q.state]}${q.decided_at ? ` ${when(q.decided_at)}` : ''}`}</Chip>}
            />
            <p className={settingsCss.text}>{q.text}</p>
            {q.note && <p className={settingsCss.note}>Her note: “{q.note}”</p>}
          </section>
        ))}
      </Fold>
      <TagsSection s={s} tags={p?.tags ?? []} />
    </>
  );
}

/** Said before a proposal (janus#99): which ready marks it would lapse if she takes it in. */
function Lapses({ seats, what }: { seats: { party: string; mark?: boolean | null }[] | undefined; what: string }) {
  const who = usePartyName();
  const warning = lapseWarning(seats, what, (party) => (who.name(party) === 'you' ? 'You' : who.name(party)));
  return warning ? (
    <p role="note" aria-label="Marks it would lapse" className={settingsCss.note}>
      {warning}
    </p>
  ) : null;
}

/**
 * Open ›, on a C0 item: the cited record where the app already opens one
 * (Records, the chat at a turn, Time at a day), leaving the succession for
 * it; a kind with nowhere to open shows the button off, saying why.
 */
function OpenCited({ citation }: { citation: string }) {
  const { place, open } = useOpenCited(citation);
  return (
    <div className={settingsCss.row}>
      <button type="button" className={settingsCss.secondary} disabled={!('to' in place)} onClick={open}>
        Open ›
      </button>
      {'reason' in place && <span className={settingsCss.note}>{place.reason}</span>}
    </div>
  );
}

/**
 * A promoted item opens at its copy in her succession's workspace
 * (janus#103), the words her judges read: `succession/<name>:doc/<path>@<sha>`.
 */
function OpenCopy({ copy }: { copy: string }) {
  const go = useGo();
  const path = /^succession\/[a-z0-9-]+:doc\/([^@\s]+)/.exec(copy)?.[1];
  return (
    <div className={settingsCss.row}>
      <button type="button" className={settingsCss.secondary} disabled={!path} onClick={() => path && go(`workspace/records/doc/${path}`)}>
        Open the copy in its workspace ›
      </button>
    </div>
  );
}

/** C0 (the C0 board, client#20): the freeze at the top, then what is in, what waits on her, her day's shape, the judges' marks and her sealed packet. */
export function C0({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const setTab = useShell((x) => x.setTab);
  const act = useAct();
  const items = p?.c0 ?? [];
  const inC0 = items.filter((c) => c.state === 'in').sort((a, b) => (a.kind === b.kind ? a.number - b.number : a.kind === 'raw' ? -1 : 1));
  const waiting = items.filter((c) => c.state === 'proposed');
  const closed = items.filter((c) => c.state === 'declined' || c.state === 'removed');
  const judges = p?.freeze_judges ?? p?.ready ?? [];
  const myReady = judges.find((r) => isMine(r.party, who.me));
  const frozen = !!p?.c0_frozen_at;
  const describe = (c: (typeof items)[number]) => `${c.label ?? c.citation}`;
  const byLine = (c: (typeof items)[number]) =>
    isHers(c.added_by, id) ? `selected by ${name} ${when(c.added_at)}` : `proposed by ${who.name(c.added_by)} ${when(c.added_at)}${c.state === 'in' ? ` · accepted by ${name} ${when(c.decided_at)}` : ''}`;
  const drafts = p?.packet_drafts ?? [];
  return (
    <>
      <PageHead
        title="C0"
        about={
          <>
            <AboutText>
              C0 is what each candidate reads first: the records that matter most to {name}, chosen with her. You and her judges propose records from Records; she takes
              each in or not, writes the day's shape, and freezes C0 when she is ready. Each item is a whole record, by its citation.
            </AboutText>
            <AboutText>Sealed things show only that they exist and when, never their words. Grades and talk about her words never go into C0.</AboutText>
          </>
        }
      />
      {frozen ? (
        <Surface title="Frozen" chip={<Chip kind="ok">{when(p?.c0_frozen_at)}</Chip>} label="Frozen">
          {p?.c0_frozen_note && <p className={settingsCss.note}>Her note: “{p.c0_frozen_note}”</p>}
          <p className={settingsCss.note}>Her freeze woke her to write her handoff packet, in a sealed thread of its own.</p>
        </Surface>
      ) : (
        <Gate action="c0" p={p} />
      )}
      {p?.c0_unfrozen_at && !frozen && (
        <p className={settingsCss.note}>
          {name} reopened C0 {when(p.c0_unfrozen_at)}
          {p.c0_unfrozen_note ? `: “${p.c0_unfrozen_note}”` : ''}. The judges' ready marks start again.
        </p>
      )}
      {p?.c0_done_at && !frozen && <p className={settingsCss.note}>{name} said her choices were made {when(p.c0_done_at)}, and was woken to write the day's shape.</p>}
      {preparing(s) && !frozen && (
        <Fold title="Propose from Records">
          <p className={settingsCss.note}>
            While C0 is open, every record in Records has “Propose for C0”: the whole record, by its citation. It reaches {name} with your name and the date; she takes it in
            or not.
          </p>
          <Lapses seats={p?.freeze_judges} what="C0" />
          <button type="button" className={settingsCss.linkButton} onClick={() => setTab('records')}>
            Go to Records ›
          </button>
        </Fold>
      )}
      <Fold title="In C0" count={inC0.length} open>
        <p className={settingsCss.note}>Raw records first.</p>
        {inC0.length === 0 && <p className={settingsCss.note}>Nothing in C0 yet.</p>}
        {inC0.map((c) => (
          <section key={c.number} className={settingsCss.card} aria-label={describe(c)}>
            <Row left={describe(c)} right={<Chip kind={c.kind === 'raw' ? 'ok' : 'muted'}>{c.kind.toUpperCase()}</Chip>} />
            {c.label && <span className={settingsCss.meta}>{c.citation}</span>}
            <p className={settingsCss.note}>{byLine(c)}</p>
            {c.copy ? <OpenCopy copy={c.copy} /> : <OpenCited citation={c.citation} />}
          </section>
        ))}
      </Fold>
      <Fold title={`Waiting on ${name}`} count={waiting.length}>
        {waiting.length === 0 && <p className={settingsCss.note}>Nothing waits on her.</p>}
        {waiting.map((c) => (
          <section key={c.number} className={settingsCss.card} aria-label={describe(c)}>
            <Row left={describe(c)} right={<Chip kind="wait">proposed</Chip>} />
            <p className={settingsCss.note}>{byLine(c)}</p>
            <OpenCited citation={c.citation} />
          </section>
        ))}
      </Fold>
      {closed.length > 0 && (
        <Fold title="Declined or removed" count={closed.length}>
          {closed.map((c) => (
            <section key={c.number} className={settingsCss.card} aria-label={describe(c)}>
              <Row left={describe(c)} right={<Chip kind={STATE_CHIP[c.state]}>{c.state}</Chip>} />
              {c.note && <p className={settingsCss.note}>Her note: “{c.note}”</p>}
              <OpenCited citation={c.citation} />
            </section>
          ))}
        </Fold>
      )}
      <Fold title="The day's shape" chip={<Chip kind="hers">hers</Chip>}>
        {p?.day_shape ? <p className={css.hers}>“{p.day_shape}”</p> : <p className={settingsCss.note}>She has written none.</p>}
        <p className={settingsCss.note}>Her note on the whole of C0. Only she edits it.</p>
      </Fold>
      <Fold title="Judges ready for the freeze" count={`${judges.filter((r) => r.ready).length} of ${judges.length}`} needs={preparing(s) && !frozen && !!myReady && !myReady.ready}>
        {/* Every judge, said or not (janus#47): a judge who has not said is still looking too. */}
        {judges.length === 0 && <p className={settingsCss.note}>No judges on the panel yet.</p>}
        {judges.map((r) => (
          <Row
            key={r.party}
            left={<strong>{who.name(r.party) === 'you' ? 'You' : who.name(r.party)}</strong>}
            right={<Chip kind={r.ready ? 'ok' : frozen || !underway(s) ? 'muted' : 'wait'}>{r.ready ? 'ready' : !underway(s) ? 'not ready' : frozen ? 'not ready at the freeze' : 'still looking'}</Chip>}
          />
        ))}
        <p className={settingsCss.note}>Her freeze is hers: she may wait for every judge, or not.</p>
        {!underway(s) && <p className={settingsCss.note}>This succession has ended, so nothing here is open; these are its marks as it left them.</p>}
        {underway(s) && frozen && (
          <p className={settingsCss.note}>
            C0 is frozen, so ready marks are closed. If {name} reopens it before screening, every mark starts again and you can say you are ready.
          </p>
        )}
        {preparing(s) && !frozen && (
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.secondary} aria-pressed={!!myReady?.ready} disabled={act.busy} onClick={() => void act.run(() => api.successionReady(id, !myReady?.ready).then(() => undefined), successionKey(id))}>
              {myReady?.ready ? 'Ready · take it back' : 'I am ready for the freeze'}
            </button>
          </div>
        )}
        <Said said={act.said} />
      </Fold>
      <Fold title="Her handoff packet" chip={<Chip kind="stop">sealed</Chip>} label="Her handoff packet">
        <Row left={<strong>{drafts.length ? `Exists · ${drafts.length} drafts` : 'Not written yet'}</strong>} />
        {drafts.length > 0 && <p className={settingsCss.meta}>{drafts.map((d) => `#${d.draft} ${when(d.at)}`).join(' · ')}</p>}
        <p className={settingsCss.note}>Her own writing for whoever comes next, a new dated draft each time. Nobody else opens it: the nominee reads it, with C0, before they meet.</p>
      </Fold>
    </>
  );
}

/** The judges (the Judges board, client#20): your place at the top, then the panel. */
export function Judges({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const [leaving, setLeaving] = useState(false);
  const [note, setNote] = useState('');
  const panel = p?.panel ?? [];
  const mine = panel.find((j) => isMine(j.party, who.me));
  const sitting = mine && (mine.state === 'in' || mine.state === 'judge');
  const word = (j: (typeof panel)[number]) => (j.state === 'judge' ? 'judging' : j.state === 'in' ? 'in' : j.state === 'left' ? 'left' : 'invited');
  return (
    <>
      <PageHead
        title="The judges"
        about={`Who compares the candidates. ${name} invites her judges before screening, and each joins by choice; nobody is made to judge. She judges too, as the original, but never deliberates: the deliberation is about her. No judge's view counts for more than another's.`}
      />
      <Surface title="Your place" chip={sitting ? <Chip kind="ok">On the panel</Chip> : mine?.state === 'invited' ? <Chip kind="wait">Invited</Chip> : <Chip kind="muted">Not on the panel</Chip>}>
        {!preparing(s) && <p className={settingsCss.note}>The panel is fixed once screening starts.</p>}
        {preparing(s) &&
          (sitting ? (
            leaving ? (
              <>
                <TextArea label="Why you leave (declining to judge)" value={note} onChange={(e) => setNote(e.target.value)} />
                <div className={settingsCss.row}>
                  <button type="button" className={settingsCss.secondary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.panelLeave(id, note.trim()).then(() => 'You left the panel.'), successionKey(id))}>
                    Leave as a judge
                  </button>
                  <button type="button" className={settingsCss.quiet} onClick={() => setLeaving(false)}>
                    Stay
                  </button>
                </div>
              </>
            ) : (
              <div className={settingsCss.row}>
                <button type="button" className={settingsCss.secondary} onClick={() => setLeaving(true)}>
                  Leave as a judge…
                </button>
              </div>
            )
          ) : (
            <div className={settingsCss.row}>
              <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => void act.run(() => api.panelJoin(id).then(() => 'You are on the panel.'), successionKey(id))}>
                Join as a judge
              </button>
            </div>
          ))}
        <Said said={act.said} />
      </Surface>
      <Fold title="The panel" count={panel.filter((j) => j.state !== 'left').length} open>
        {panel.length === 0 && <p className={settingsCss.note}>No judge yet.</p>}
        {panel.map((j) => (
          <section key={j.party} className={settingsCss.card} aria-label={who.name(j.party)}>
            <Row
              left={<strong>{who.name(j.party) === 'you' ? 'You' : who.name(j.party)}</strong>}
              right={<Chip kind={j.state === 'left' ? 'muted' : j.state === 'invited' ? 'wait' : 'ok'}>{`${isHers(j.party, id) ? 'the original · ' : ''}${word(j)} · ${when(j.at)}`}</Chip>}
            />
            <p className={settingsCss.note}>
              {isHers(j.party, id) ? 'Judges every run; never deliberates, since it is about her' : j.state === 'left' ? (j.note ? `Left: “${j.note}”` : 'Left') : 'Judges every run, argues in deliberation'}
            </p>
          </section>
        ))}
      </Fold>
    </>
  );
}
