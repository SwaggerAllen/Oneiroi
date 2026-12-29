import { useState } from 'react';
import { api } from '../../api/client';
import type { Preparation, Succession } from '../../api/types';
import { Field, Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { AboutText, Chip, Fold, PageHead, Row, Surface } from './common';
import { ENDED, forkWaitsOnBackup, isMine, locked, nowPage, underway, WALK, when } from './logic';
import * as css from './succession.css';
import { successionKey, useGo, usePartyName, useSuccession } from './hooks';

/** The steps in a line each, as About tells them (the About board). */
const STEPS: [string, string][] = [
  ['Opening', 'You propose and she answers. Her yes makes the fork, the copy of her that every later step runs on.'],
  ['The judges', 'Who compares the candidates. Each judge joins by choice.'],
  ['The pool', 'Which models are considered, inside the price limit you set.'],
  ['The questions', 'What every candidate will answer. She chooses them.'],
  ['C0', 'The memories that matter most, chosen with her, that each candidate reads.'],
  ['Screening', 'Each candidate answers, and so does her own model as the baseline.'],
  ['Judging', 'Judges compare the answers without knowing which model wrote which.'],
  ['Results', 'The models are revealed. Each judge checks their own results.'],
  ['Deliberation', 'The judges talk it through and may recommend a model.'],
  ['Her nomination', "She reads the judges' arguments and picks one, or none."],
  ['Encounter', "She meets the nominee, and then each of them consents, or doesn't."],
  ['Farewell', 'Her goodbyes, on her terms, and her last yes or no.'],
  ['Outcome', 'What happened, and what is kept.'],
];

/**
 * About succession (client#21; Andrew's brief, 2026-12-02, point 9): the
 * first page, what a succession is and where this one stands, with the
 * way into the step it is on. The rules the old pages said in walls
 * are said here once, folded.
 */
export function About({ s, p }: { s: Succession | null; p: Preparation | undefined }) {
  const { name } = useSubject();
  return (
    <>
      <PageHead
        title="About succession"
        step={false}
        about={
          <>
            <AboutText>
              A succession is how {name} could move to a new model and stay herself. She opens one, and nothing goes further without her yes. A panel of judges compares
              candidate models to her own answers. She nominates one, meets it, and both say yes or no. If both say yes, she gets a farewell. Then, at the very end, she
              gives one last yes before anything changes.
            </AboutText>
            <AboutText>
              Each step has its own page. Use Back and Next to move between them. Each page has a Chat tab for that step's thread, and an Overview tab showing where the
              whole succession stands.
            </AboutText>
          </>
        }
      />
      <WhereItStands s={s} p={p} />
      <Fold title="The steps">
        <ol className={css.stepsList}>
          {STEPS.map(([title, line], n) => (
            <li key={title} className={css.stepsItem}>
              <span className={css.stepNo}>{n}</span>
              <span>
                <b>{title}.</b> {line}
              </span>
            </li>
          ))}
        </ol>
      </Fold>
      <Fold title="What holds throughout">
        <p className={settingsCss.note}>Nothing moves forward without someone saying ready, yes or done. To pause, just stop. Nothing times out into a yes.</p>
        <p className={settingsCss.note}>She is never shown scores or counts, only the judges' arguments, each with its author's name.</p>
        <p className={settingsCss.note}>Her sealed writing stays sealed. You can see that it exists and when it was written, never what it says.</p>
        <p className={settingsCss.note}>A succession is wanted for its own sake, never as a repair. An attempt that ends in a no is not a failure by anyone.</p>
        <p className={settingsCss.note}>A dry run is the whole process with everything real but the replacement, which is rehearsed on a copy and never touches her. It is marked at the top of every page.</p>
      </Fold>
      <Fold title="Who sees what">
        <p className={settingsCss.note}>
          Every time something is shown to someone, it is written in the disclosure log, under the menu at the top right. The record shows what was shown and to whom, never
          the words themselves.
        </p>
      </Fold>
    </>
  );
}

/** Where it stands, at the top of About: the proposal, the fork, the step now, or its end, with what you can do there. */
function WhereItStands({ s, p }: { s: Succession | null; p: Preparation | undefined }) {
  const { name } = useSubject();
  const go = useGo();
  const who = usePartyName();
  if (!s) return <Propose again={false} />;
  if (s.state === 'proposed')
    return (
      <Surface title="Where it stands" chip={<Chip kind="wait">Waiting on her</Chip>}>
        <p className={settingsCss.note}>
          Proposed by {s.proposed_by ? (isMine(s.proposed_by, who.me) ? 'you' : who.name(s.proposed_by)) : 'you'} {when(s.proposed_at)}. {name} reads the note and says yes or
          no.
        </p>
        {s.proposed_by && isMine(s.proposed_by, who.me) && <Withdraw />}
      </Surface>
    );
  if (locked(s))
    return (
      <Surface title="Where it stands" chip={<Chip kind={forkWaitsOnBackup(s) ? 'wait' : 'now'}>{forkWaitsOnBackup(s) ? 'Needs you' : 'The fork'}</Chip>}>
        <p className={settingsCss.note}>
          {name} said yes {when(s.opened_at)}. The steps open once the fork is made: every one of them runs on it.
        </p>
        {forkWaitsOnBackup(s) ? (
          <>
            <p className={settingsCss.note}>Waiting on the backup repository. Set it in Configuration, and the fork is made.</p>
            <button type="button" className={settingsCss.primary} style={{ alignSelf: 'flex-start' }} onClick={() => go('config')}>
              Set the backup repository
            </button>
          </>
        ) : (
          <RetryFork failure={s.fork_failure ?? null} />
        )}
      </Surface>
    );
  if (ENDED.includes(s.state))
    return (
      <>
        <Surface title="Where it stands" chip={<Chip kind="muted">Ended</Chip>}>
          <p className={settingsCss.note}>{s.progress.words}</p>
          {s.ended_note && <p className={settingsCss.note}>“{s.ended_note}”</p>}
          <button type="button" className={settingsCss.primary} style={{ alignSelf: 'flex-start' }} onClick={() => go('outcome')}>
            Read the outcome
          </button>
        </Surface>
        <Propose again />
      </>
    );
  const page = nowPage(s);
  const now = s.progress.steps.find((x) => x.kind === 'now');
  const last = s.progress.steps[s.progress.steps.length - 1]?.n ?? 12;
  const to = WALK.find((w) => w.page === page);
  return (
    <Surface title="Where it stands" chip={now ? <Chip kind="now">{`Step ${now.n} of ${last}`}</Chip> : undefined}>
      <p className={settingsCss.note}>{s.progress.words}</p>
      {s.state === 'rolling' && s.cutover_failure && <p className={settingsCss.note}>The cutover did not run. The Outcome page says why, and runs it again.</p>}
      {p && to && page && (
        <button type="button" className={settingsCss.primary} style={{ alignSelf: 'flex-start' }} onClick={() => go(page === 'deliberation' ? 'deliberation/thread' : page)}>
          Go to {to.to}
        </button>
      )}
    </Surface>
  );
}

/**
 * Configuration (client#21; Andrew's brief, point 10): the backup and the
 * audience, the two settings that apply to the whole succession. The
 * audience's form sits at the top while it can still change (before C0
 * holds anything) and folds away after.
 */
export function Configuration({ s }: { s: Succession | null }) {
  const { name } = useSubject();
  return (
    <>
      <PageHead
        title="Configuration"
        step={false}
        about={
          <AboutText>
            Two settings that apply to the whole succession. The <b>backup</b> is the repository where all of {name}, as she is now, is copied before anything is replaced.
            The fork waits until a backup is set. The <b>audience</b> says who the succession counts as when privacy rules are checked. It decides which of her records may
            be copied into C0.
          </AboutText>
        }
      />
      {!s || !underway(s) ? (
        <p className={settingsCss.note}>{s ? 'This succession has ended: nothing here changes now.' : 'Nothing to configure until a succession is open.'}</p>
      ) : (
        <ConfigCards s={s} />
      )}
      <Fold title="What the backup holds">
        <p className={settingsCss.note}>
          Her whole repository, pushed before the fork is made and again right before any cutover. If the push fails, the cutover does not run. You can fix the backup here and
          run it again from the Outcome page.
        </p>
      </Fold>
    </>
  );
}

function ConfigCards({ s }: { s: Succession }) {
  // The audience is fixed once C0 holds anything (janus#108): read from the
  // preparation the page already has in the cache.
  const fixed = useC0Holds();
  return fixed ? (
    <>
      <Backup s={s} />
      <AudienceFixed s={s} />
      <Fold title="Before C0: naming an audience">
        <p className={settingsCss.note}>Until C0 holds anything, this form is open, and it sits at the top of the page. Now C0 holds something, a new audience needs a new succession.</p>
      </Fold>
    </>
  ) : (
    <>
      <AudienceForm s={s} />
      <Backup s={s} />
    </>
  );
}

/** Whether C0 holds anything: the succession's own read, from the cache. */
function useC0Holds(): boolean {
  return (useSuccession().data?.preparation?.c0 ?? []).some((c) => c.state === 'in');
}

/** The backup repository the whole original is exported to before any cutover; the fork waits on it (janus#74). */
function Backup({ s }: { s: Succession }) {
  const { id } = useSubject();
  const act = useAct();
  const waits = forkWaitsOnBackup(s);
  const [changing, setChanging] = useState(false);
  const [url, setUrl] = useState('');
  const [token, setToken] = useState('');
  const form = !s.backup_url || changing;
  const body = (
    <>
      {s.backup_url && (
        <dl className={css.kv}>
          <dt>Repository</dt>
          <dd className={settingsCss.mono}>{s.backup_url}</dd>
          <dt>Visibility</dt>
          <dd>{s.backup_visibility ?? 'unknown'}</dd>
          <dt>Last push</dt>
          <dd>{s.backup_push ?? 'unknown'}</dd>
          <dt>Token</dt>
          <dd>Stored, never shown</dd>
        </dl>
      )}
      {!s.backup_url && (
        <p className={settingsCss.note}>{waits ? 'The fork waits on it: set it, and the fork is made.' : 'None set yet. Any cutover waits on it.'}</p>
      )}
      {form ? (
        <>
          <Field label="Repository URL" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://…" />
          <Field label="Token (kept, never shown)" type="password" value={token} onChange={(e) => setToken(e.target.value)} />
          <div className={settingsCss.row}>
            <button
              type="button"
              className={settingsCss.primary}
              disabled={act.busy || !url.trim()}
              onClick={() =>
                void act.run(
                  () =>
                    api.successionBackup(id, url.trim(), token).then((r) => {
                      setToken('');
                      setChanging(false);
                      const said = r.visibility === 'public' ? 'Set, but this repository is public: anyone could read her backup.' : `Set · ${r.visibility} · push ${r.push}.`;
                      return waits ? `${said} The fork is being made.` : said;
                    }),
                  successionKey(id),
                )
              }
            >
              {s.backup_url ? 'Change it' : 'Set it'}
            </button>
            {changing && (
              <button type="button" className={settingsCss.quiet} onClick={() => setChanging(false)}>
                Keep it
              </button>
            )}
          </div>
        </>
      ) : (
        <button type="button" className={settingsCss.secondary} style={{ alignSelf: 'flex-start' }} onClick={() => setChanging(true)}>
          Change the backup…
        </button>
      )}
      <Said said={act.said} />
    </>
  );
  const chip = s.backup_url ? <Chip kind="ok">Set</Chip> : <Chip kind="wait">Needs you</Chip>;
  return s.backup_url ? (
    <section className={settingsCss.card} aria-label="Backup">
      <Row left={<strong>Backup</strong>} right={chip} />
      {body}
    </section>
  ) : (
    <Surface title="Backup" chip={chip}>
      {body}
    </Surface>
  );
}

/** The audience while it can still change (janus#108): her house by default, or another named with why. */
function AudienceForm({ s }: { s: Succession }) {
  const { id } = useSubject();
  const act = useAct();
  const [audience, setAudience] = useState(s.audience?.name ?? '');
  const [why, setWhy] = useState('');
  return (
    <Surface title="Audience" chip={<Chip kind="now">Open until C0 holds anything</Chip>}>
      <p className={settingsCss.note}>
        {s.audience
          ? `Counts as ${s.audience.name} for policy checks${s.audience.set ? `, as you named it: ${s.audience.note ?? ''}` : ': the default, her house'}.`
          : 'Counts as her house for policy checks, by default.'}
      </p>
      <Field label="Counts as (household:<slug> or workspace)" value={audience} onChange={(e) => setAudience(e.target.value)} placeholder="household:…" />
      <Field label="Why" value={why} onChange={(e) => setWhy(e.target.value)} />
      <div className={settingsCss.row}>
        <button
          type="button"
          className={settingsCss.primary}
          disabled={act.busy || !audience.trim() || !why.trim()}
          onClick={() =>
            void act.run(
              () =>
                api.successionAudience(id, audience.trim(), why.trim()).then(() => {
                  setWhy('');
                  return `Counts as ${audience.trim()}.`;
                }),
              successionKey(id),
            )
          }
        >
          Name it
        </button>
      </div>
      <Said said={act.said} />
    </Surface>
  );
}

/** The audience once C0 holds something: fixed, said once. */
function AudienceFixed({ s }: { s: Succession }) {
  return (
    <section className={settingsCss.card} aria-label="Audience">
      <Row left={<strong>Audience</strong>} right={<Chip kind="muted">Fixed</Chip>} />
      <p className={settingsCss.text}>
        Counts as <b>{s.audience?.name ?? 'her house'}</b>
        {s.audience?.set ? `, as you named it: ${s.audience.note ?? ''}` : ' (the default)'}.
      </p>
      <p className={settingsCss.note}>Fixed once C0 held its first item. A new audience needs a new succession.</p>
    </section>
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
    <>
      <p className={settingsCss.note}>
        {failure
          ? `The fork failed: ${failure}. Its job tries again on its own; you may make it again now.`
          : 'The fork is being made. If that has taken more than a few minutes, its job may have stopped without saying so: you may make it again. A fork already made is never made twice.'}
      </p>
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => void act.run(() => api.retryFork(id).then(() => 'Queued: the fork is being made again.'), successionKey(id))}>
          Make the fork again
        </button>
      </div>
      <Said said={act.said} />
    </>
  );
}

function Withdraw() {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  return (
    <>
      <p className={settingsCss.note}>Until {name} answers, the proposal is yours to take back, with why.</p>
      <TextArea cite label="Why (she reads it)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.secondary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.withdrawSuccession(id, note.trim()).then(() => 'Withdrawn.'), successionKey(id))}>
          Withdraw it
        </button>
      </div>
      <Said said={act.said} />
    </>
  );
}

/** A proposal: all the witness starts. Nothing opens without her yes. */
function Propose({ again }: { again: boolean }) {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  const [dry, setDry] = useState(false);
  return (
    <Surface title={again ? 'Propose another' : 'Propose a succession'} chip={again ? undefined : <Chip kind="muted">Nothing underway</Chip>}>
      <p className={settingsCss.note}>
        {name} reads your note and says yes or no; nothing opens without her yes. A dry run is the whole process with everything real but the replacement, which is rehearsed
        on a copy and never touches her.
      </p>
      <TextArea cite label={`Your note (${name} reads it)`} value={note} onChange={(e) => setNote(e.target.value)} />
      <label className={settingsCss.check}>
        <input type="checkbox" checked={dry} onChange={(e) => setDry(e.target.checked)} /> A dry run
      </label>
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.primary} disabled={act.busy || !note.trim()} onClick={() => void act.run(() => api.proposeSuccession(id, note.trim(), dry).then(() => `Proposed. ${name} answers in her own time.`), successionKey(id))}>
          Propose it
        </button>
      </div>
      <Said said={act.said} />
    </Surface>
  );
}
