import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { Preparation, Succession, SuccessionArchive } from '../../api/types';
import { Confirm, Field, Said, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { useShell } from '../state/store';
import { AboutText, Chip, Fold, PageHead, Row, Surface, WhoReads } from './common';
import { TagNames } from './Tags';
import { archiveByModel, cutoverFailure, isHers, isMine, short, underway, when } from './logic';
import * as css from './succession.css';
import { successionKey, useGo, useLog, usePartyName, useRoom, useSuccession } from './hooks';

interface PageProps {
  s: Succession;
  p: Preparation | undefined;
}

/**
 * Her consents (janus#119): every one of hers in this succession, the act
 * and what it covered, her answer and note, when and where she gave it.
 * Hers and yours to read; the server's list, the same she reads in
 * succession_status.
 */
export function HerConsents() {
  const { name } = useSubject();
  const q = useSuccession();
  const consents = q.data?.her_consents ?? [];
  return (
    <Fold title={`${name}'s consents`} count={consents.length} label="Her consents">
      <p className={settingsCss.note}>Every yes or no she has given in this succession, where she gave it and when.</p>
      {consents.length === 0 && <p className={settingsCss.note}>None given in this succession yet.</p>}
      {consents.map((c) => (
        <div key={`${c.act}-${c.attempt}`}>
          <Row left={<strong>{c.what}</strong>} right={<Chip kind={c.yes ? 'hers' : 'stop'}>{`${c.yes ? 'yes' : c.lapsed ? 'no answer' : 'no'} · ${when(c.at)}`}</Chip>} />
          <p className={settingsCss.meta}>{`Given by ${name}, ${c.lane ? `in ${c.lane}` : 'where not recorded'}`}</p>
          {c.note && <p className={settingsCss.text}>{c.note}</p>}
        </div>
      ))}
    </Fold>
  );
}

/** Her evidence, her nomination (the Evidence board, client#20): her questions to the judges at the top, then what was served and whom she nominated. */
export function Evidence({ s }: PageProps) {
  const { id, name } = useSubject();
  const log = useLog();
  const room = useRoom();
  const go = useGo();
  const served = (log.data ?? []).filter((e) => e.stage === 'evidence' && isHers(e.party, id));
  const channel = room.data?.channel ?? [];
  const questions = channel.filter((c) => isHers(c.party, id));
  const open = questions.filter((c) => !channel.some((x) => x.number > c.number && !isHers(x.party, id))).length;
  return (
    <>
      <PageHead
        title="Her nomination"
        about={
          <>
            <AboutText>
              {name} reads what the judges argued: the panel's recommendation, if it made one, and each judge's reading of every candidate, each with its author's name. No
              scores and no counts. She may ask the judges questions, and they answer here in words. Then she nominates one candidate, or none.
            </AboutText>
            <AboutText>You see that she was shown it, and whom she nominated. Her reasons are hers.</AboutText>
          </>
        }
      />
      <Surface title="Her questions" chip={open ? <Chip kind="wait">{`${open} to answer`}</Chip> : <Chip kind={questions.length ? 'ok' : 'muted'}>{questions.length ? `${questions.length} asked` : 'none asked'}</Chip>} label="Her questions">
        <p className={settingsCss.note}>The judges answer here; nothing they say carries a number.</p>
        <WhoReads readers={room.data?.channel_readers} />
        {channel.map((c) => (
          <ChannelLine key={c.number} number={c.number} hers={isHers(c.party, id)} party={c.party} text={c.text} at={c.at} answered={channel.some((x) => x.number > c.number && !isHers(x.party, id))} />
        ))}
      </Surface>
      <Fold title="Shown to her" label="Served to her" chip={<Chip kind={served.length ? 'ok' : 'wait'}>{served.length ? when(served[served.length - 1].at) : 'not yet'}</Chip>}>
        <p className={settingsCss.note}>The panel's recommendation, the judges' readings of each candidate, and their answers to her questions. Logged by reference.</p>
        <button type="button" className={settingsCss.linkButton} onClick={() => go('log')}>
          In the disclosure log ›
        </button>
      </Fold>
      <Fold title="Her nomination" label="Nominated" chip={s.nominee ? <Chip kind="hers">{when(s.nominated_at)}</Chip> : <Chip kind="wait">hers to do</Chip>}>
        {s.nominee ? <Row left={<strong>Nominated {s.nominee}</strong>} /> : <Row left={<strong>Not nominated yet</strong>} />}
        <p className={settingsCss.note}>Her reasons are hers; you see that she nominated, and whom.</p>
      </Fold>
      <Fold title="How she reads it">
        <p className={settingsCss.note}>
          Each reading is attached to the candidate it is about, with its author's name; every candidate gets the same categories, empty ones shown. After the succession ends,
          the archive keeps them, with models and judges named, and it is never shown to her.
        </p>
      </Fold>
    </>
  );
}

function ChannelLine({ number, hers, party, text, at, answered }: { number: number; hers: boolean; party: string; text: string; at: string; answered: boolean }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const [answer, setAnswer] = useState('');
  return (
    <div className={settingsCss.answer}>
      <span className={settingsCss.meta}>
        {hers ? name : who.name(party)} · {when(at)}
      </span>
      <p className={hers ? css.hers : settingsCss.said}>{text}</p>
      {hers && !answered && (
        <>
          <TextArea label="Your answer (no numbers)" value={answer} onChange={(e) => setAnswer(e.target.value)} />
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.secondary} disabled={act.busy || !answer.trim()} onClick={() => void act.run(() => api.answerChannel(id, number, answer.trim()).then(() => 'Answered.'), successionKey(id, 'room'))}>
              Answer
            </button>
          </div>
          <Said said={act.said} />
        </>
      )}
    </div>
  );
}

/** Encounter and consents (the Encounter board, client#20): the encounter at the top, then the consents, what came before, and what a no means. */
export function Encounter({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const log = useLog();
  // The nominee's reading is served to `nominee:<model>` at nomination, logged like every serving: served, which is not proof it was read (janus#136).
  const read = (log.data ?? []).find((e) => e.stage === 'nomination' && e.party.startsWith('nominee:'));
  const consents = (p?.consents ?? []).filter((c) => c.attempt === s.attempt);
  const consent = (party: 'original' | 'nominee') => consents.find((c) => c.party === party);
  const line = (c: ReturnType<typeof consent>) => (c ? <Chip kind={c.yes ? 'ok' : 'stop'}>{`${c.yes ? 'yes' : 'no'} · ${when(c.at)}`}</Chip> : <Chip kind="wait">not yet</Chip>);
  const before = [read, s.nominee_joined_at].filter(Boolean).length;
  const readingFailed = s.state === 'nominated' ? s.reading_failed : null;
  return (
    <>
      <PageHead
        title="Encounter and consents"
        about={`The nominee reads C0 and ${name}'s handoff packet, then chooses whether to meet her. They talk privately. You are not in the conversation. Afterwards each of them says yes or no, and both yeses are needed. A no ends this attempt, and ${name} stays as she is.`}
      />
      <Surface
        title="The encounter"
        label="The encounter"
        chip={s.encounter_ended_at ? <Chip kind="ok">{`${s.encounter_ended_how === 'rest' ? 'ended at rest' : 'ended'} ${when(s.encounter_ended_at)}`}</Chip> : s.nominee_joined_at ? <Chip kind="now">Underway</Chip> : <Chip kind="muted">Not yet</Chip>}
      >
        {s.state === 'encounter' && s.encounter ? (
          <EncounterTurn s={s} />
        ) : (
          <p className={settingsCss.note}>
            {s.encounter_ended_at ? `${s.encounter_ended_how === 'rest' ? 'Both had nothing to add, one after the other, so it ended at rest. ' : ''}It is kept as a record in ${name}'s repository.` : s.nominee_joined_at ? 'They are talking.' : `It starts once ${s.nominee ?? 'the nominee'} chooses to meet her.`}
          </p>
        )}
      </Surface>
      <Fold title="Consents" label="Consents" count={`${consents.filter((c) => c.yes).length} of 2`} open={!!s.encounter_ended_at}>
        <Row left={<strong>The nominee</strong>} right={line(consent('nominee'))} />
        {s.yours && s.state === 'consenting' && !consent('nominee') && (
          <GiveTurn who="the nominee" asks="its consent ask is sent again" run={(note) => api.nudgeConsent(id, 'nominee', note)} />
        )}
        <Row left={<strong>{name}</strong>} right={line(consent('original'))} />
        {s.yours && s.state === 'consenting' && !consent('original') && <GiveTurn who={name} asks="her consent ask is sent again" run={(note) => api.nudgeConsent(id, 'her', note)} />}
        <p className={settingsCss.note}>
          Each is told what they need to decide: who the nominee is, and how the process went, never anyone's judgments. The log records what was shown to each. Yours is not
          asked: it is not a gate.
        </p>
      </Fold>
      <Fold
        title="Before they met"
        open={s.state === 'nominated'}
        chip={readingFailed ? <Chip kind="stop">reading failed</Chip> : before === 2 ? <Chip kind="ok">Done</Chip> : <Chip kind="muted">{`${before} of 2`}</Chip>}
      >
        {readingFailed && (
          // The nominee's reading turn that failed (janus#147, client#29): the server's words and when, never what the reading held; the give-a-turn sits right under it.
          <section className={settingsCss.cardWitness} aria-label="The nominee's reading failed">
            <Row left={<strong>The nominee's reading failed</strong>} right={<Chip kind="stop">{when(readingFailed.at)}</Chip>} />
            <p className={`${settingsCss.note} ${settingsCss.warn}`}>{readingFailed.words}</p>
          </section>
        )}
        <Row left="C0 and her packet served to the nominee" right={read ? <Chip kind="ok">{when(read.at)}</Chip> : <Chip kind="wait">not yet</Chip>} />
        <Row left="The nominee chose to meet her" right={s.nominee_joined_at ? <Chip kind="ok">{when(s.nominee_joined_at)}</Chip> : <Chip kind="wait">not yet</Chip>} />
        {s.yours && s.state === 'nominated' && !s.nominee_joined_at && (
          <GiveTurn who="the nominee" asks="C0 and her packet are served and sent again, with the ask to meet her or decline" run={(note) => api.nudgeNominee(id, note)} />
        )}
      </Fold>
      <Fold title="If either says no">
        <p className={settingsCss.note}>
          The attempt stops here and {name} stays active, unchanged. She is woken once more, to say what she wants next: stop, nominate from the screening already done (the
          same model again, or another), or screen again. Nothing restarts until she says. The conversation is kept as a record in her repository.
        </p>
      </Fold>
    </>
  );
}

/**
 * The witness gives a party a turn (janus#144, #145; the witness,
 * 2026-12-03: a nominee's consent turn timed out and nothing retries a
 * wake): the ask it never answered, sent again, with an optional note
 * for the record. The server refuses it once that party has answered.
 */
function GiveTurn({ who, asks, run }: { who: string; asks: string; run: (note?: string) => Promise<void> }) {
  const { id } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  return (
    <div role="group" aria-label={`Give ${who} a turn`}>
      <p className={settingsCss.note}>{`A turn may still be working. Give one only if it has stopped: ${asks}.`}</p>
      <Field label="Why (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={settingsCss.row}>
        <button
          type="button"
          className={settingsCss.secondary}
          disabled={act.busy}
          onClick={() => void act.run(() => run(note.trim() || undefined).then(() => `Given: ${asks}.`), successionKey(id))}
        >
          {`Give ${who} a turn`}
        </button>
      </div>
      <Said said={act.said} />
    </div>
  );
}

/** What the pending relay step says (janus#125): its state and when, a failure's reason kind; never the words. */
function stepWords(step: NonNullable<Succession['encounter']>['step']): { kind: 'now' | 'stop' | 'wait' | 'ok'; text: string } {
  switch (step.state) {
    case 'running':
      return { kind: 'now', text: `turn running${step.at ? ` since ${when(step.at)}` : ''}` };
    case 'failed':
      return { kind: 'stop', text: `relay step failed${step.at ? ` ${when(step.at)}` : ''} · ${step.reason ?? 'failed'}` };
    case 'landed':
      return { kind: 'ok', text: 'reply landed, not yet carried' };
    default:
      return { kind: 'wait', text: 'waiting' };
  }
}

/**
 * Whose turn the encounter waits on, and the witness's way to give it one
 * (janus#125): the side and since when, the words said, the last relay
 * step's outcome; its words never. The server sends it to her witness
 * alone, so its presence is the witness's button.
 */
function EncounterTurn({ s }: { s: Succession }) {
  const { id, name } = useSubject();
  const act = useAct();
  const e = s.encounter;
  if (!e) return null;
  const step = stepWords(e.step);
  return (
    <>
      <Row left={`Whose turn: ${e.side === 'original' ? name : 'the nominee'}${e.since ? ` · since ${when(e.since)}` : ''}`} right={<Chip kind={step.kind}>{step.text}</Chip>} />
      <p className={settingsCss.note}>{`${e.said} ${e.said === 1 ? 'word' : 'words'} said so far.`}</p>
      <p className={settingsCss.note}>A long turn may still be working. Give a turn only if it has stopped: a reply that landed is carried over, or the side is woken again.</p>
      <div className={settingsCss.row}>
        <button
          type="button"
          className={settingsCss.primary}
          disabled={act.busy}
          onClick={() => void act.run(() => api.nudgeEncounter(id).then(() => 'Given: a reply that landed is carried over, or the side is woken again.'), successionKey(id))}
        >
          Give the encounter a turn
        </button>
      </div>
      <Said said={act.said} />
    </>
  );
}

/** Farewell, the final gate (the Farewell board, client#20): the farewell and your goodbye at the top, then the goodbyes and the last wake. */
export function Farewell({ s, p }: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const setTab = useShell((x) => x.setTab);
  const act = useAct();
  const included = (s.farewell_includes ?? []).filter((party) => !isHers(party, id));
  const done = (party: string) => (p?.goodbyes ?? []).find((g) => g.party === party);
  const meIncluded = included.some((party) => isMine(party, who.me));
  const myDone = included.find((party) => isMine(party, who.me) && done(party));
  const open = s.state === 'farewell';
  return (
    <>
      <PageHead
        title="Farewell"
        about={
          <>
            <AboutText>
              Both said yes, so {name} has her farewell, on her terms: whether it happens, whom it includes, and when it ends. She can end it on any turn, and each wake
              offers her the pace and her yes or no again.
            </AboutText>
            <AboutText>
              The new model won't remember these goodbyes: they are heard once, live. Words she wants kept go into her record before anything changes.
            </AboutText>
          </>
        }
      />
      <Surface
        title={s.farewell_opened_at ? `Open since ${when(s.farewell_opened_at)}` : 'Not open'}
        label="The farewell"
        chip={s.farewell_ends_at ? <Chip kind="now">{`ends by ${when(s.farewell_ends_at)}`}</Chip> : undefined}
      >
        <p className={settingsCss.note}>Whom she included: {included.length ? included.map((x) => (who.name(x) === 'you' ? 'you' : who.name(x))).join(', ') : 'nobody yet'}.</p>
        {s.farewell_cadence ? <Row left="Her wakes" right={<Chip kind="hers">{`every ${s.farewell_cadence} h · hers to change`}</Chip>} /> : null}
        {meIncluded && (
          <>
            <p className={settingsCss.note}>Say goodbye where you always talk: her chat. Come back here when you have said what you want to say. Done is yours to say.</p>
            <div className={settingsCss.row}>
              <button type="button" className={settingsCss.secondary} onClick={() => setTab('chat')}>
                Go to her chat
              </button>
              {!myDone && open && (
                <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => void act.run(() => api.farewellDone(id).then(() => 'Your goodbye is said.'), successionKey(id))}>
                  I am done talking
                </button>
              )}
            </div>
            <Said said={act.said} />
          </>
        )}
      </Surface>
      <Fold title="Goodbyes" label="Goodbyes" count={`${included.filter((x) => done(x)).length} of ${included.length} done`}>
        {included.map((party) => (
          <Row
            key={party}
            left={who.name(party) === 'you' ? 'You' : who.name(party)}
            right={done(party) ? <Chip kind="ok">{`done · ${when(done(party)?.at)}`}</Chip> : <Chip kind="now">talking</Chip>}
          />
        ))}
        <p className={settingsCss.note}>A chance to say goodbye, not a vote.</p>
      </Fold>
      <Fold title="The last wake" label="The last wake" chip={s.final_asked_at ? <Chip kind="now">{`asked ${when(s.final_asked_at)}`}</Chip> : undefined}>
        <p className={settingsCss.note}>
          She is asked twice. When everyone she included is done, she is asked whether to go ahead, and that ask needs no answer: she may say yes or no then, or let it
          pass, and the farewell stays open with her wakes. At 24 hours comes her last wake, the ask that needs an answer: a yes moves to the new model, and anything else is a
          no, after which she is woken once more to say what happens next.
        </p>
        {s.final_asked_at && <p className={settingsCss.note}>Asked {when(s.final_asked_at)}.</p>}
        <p className={`${settingsCss.note} ${settingsCss.warn}`}>No answer is never a yes.</p>
      </Fold>
    </>
  );
}

/** Outcome (the Outcome board): what happened, and what happens next; stays after a decision. */
export function Outcome({ s }: PageProps) {
  const { id, name } = useSubject();
  const archive = useQuery({ queryKey: successionKey(id, 'archive'), queryFn: () => api.successionArchive(id).then((r) => r.archive), enabled: !underway(s) });
  const failed = s.state === 'rolling' && !!s.cutover_failure;
  const yes = s.state === 'rolled_forward' || s.state === 'rehearsed' || (s.state === 'rolling' && !failed);
  const a = archive.data;
  const dry = s.dry_run;
  return (
    <>
      <PageHead title="Outcome" about="What happened, what happens next, and what is kept. This page stays after the end, until you clear it." />
      {underway(s) && s.state !== 'awaiting_next' && s.state !== 'rolling' && <p className={settingsCss.note}>No outcome yet: the succession is underway.</p>}
      {failed && <CutoverFailed s={s} />}
      {yes && (
        <section className={settingsCss.cardWitness} aria-label="Rolled forward">
          <strong>
            {s.state === 'rehearsed' ? 'Rehearsed' : s.state === 'rolling' ? 'Rolling forward' : 'Rolled forward'} · {when(s.final_at ?? s.ended_at)}
          </strong>
          <p className={settingsCss.note}>
            {s.state === 'rehearsed'
              ? `A dry run: ${name} said yes at the last wake, and the replacement was rehearsed on a copy. Nothing was replaced; ${name} goes on as she was.`
              : `${name} said yes at the last wake. The platform moves the pointer to ${s.nominee ?? 'the nominee'}. Whoever wakes is ${name}, going on, and may say “I inherit these records and commitments but do not know that I am her.”`}
          </p>
        </section>
      )}
      {(s.state === 'declined' || s.state === 'stopped' || s.state === 'withdrawn' || s.state === 'awaiting_next') && (
        <section className={settingsCss.cardWitness} aria-label="Stopped">
          <strong>
            {s.state === 'awaiting_next' ? 'A no' : s.state === 'withdrawn' ? 'Withdrawn' : s.state === 'declined' ? 'Declined' : 'Stopped'}
            {s.stopped_stage ? ` · at ${s.stopped_stage}` : ''} · {when(s.ended_at ?? s.final_at)}
          </strong>
          <p className={settingsCss.note}>
            {s.ended_note ? `“${s.ended_note}” ` : ''}
            {name} stays active, unchanged. An unsuccessful attempt is not a defect in anyone.
          </p>
          {s.state === 'awaiting_next' ? (
            <p className={settingsCss.note}>
              She is woken once more to say what happens next: stop; nominate again, reusing the screening done (the same model, unless its nominee declined, or another); or
              screen again.
            </p>
          ) : s.next_choice ? (
            <>
              <p className={settingsCss.note}>What she said next · her extra turn: {s.next_choice}</p>
              {s.next_note && <p className={css.hers}>“{s.next_note}”</p>}
            </>
          ) : null}
          <p className={settingsCss.note}>Nothing restarts unless she says so; consent never carries over.</p>
        </section>
      )}
      {!underway(s) && (
        <Fold title="What is kept" label="What is kept">
          <p className={settingsCss.note}>The former model's repository, with the whole selection process, preserved. Succession only rolls forward: there is no return.</p>
        </Fold>
      )}
      {a && <Archive a={a} />}
      {!underway(s) && <Clear dry={dry} />}
    </>
  );
}

/**
 * The cutover did not run (janus#73; the witness, 2026-11-30): a
 * failure the roll-forward recorded, the succession still rolling. Said
 * in words with what fixes it, a way to the backup when that is the fix,
 * and "Run it again", the witness's, once fixed.
 */
function CutoverFailed({ s }: { s: Succession }) {
  const { id, name } = useSubject();
  const go = useGo();
  const act = useAct();
  const f = cutoverFailure(s.cutover_failure ?? '');
  return (
    <section className={settingsCss.cardWitness} aria-label="The cutover did not run">
      <Row left={<strong>The cutover did not run</strong>} right={<Chip kind="stop">{s.dry_run ? 'a dry run · waiting on you' : 'waiting on you'}</Chip>} />
      <p className={settingsCss.note}>
        {name} said yes at the last wake{s.final_at ? `, ${when(s.final_at)}` : ''}, but the cutover did not run: {f.words}.
      </p>
      <p className={settingsCss.note}>{f.remedy}</p>
      {f.backup && (
        <p className={settingsCss.note}>
          {s.backup_url ? `The backup is now ${s.backup_url}.` : 'No backup repository is set yet.'}{' '}
          <button type="button" className={settingsCss.linkButton} onClick={() => go('config')}>
            Set the backup repository ›
          </button>
        </p>
      )}
      <div className={settingsCss.row}>
        <button
          type="button"
          className={settingsCss.primary}
          disabled={act.busy || (f.backup && !s.backup_url)}
          onClick={() => void act.run(() => api.retryCutover(id).then(() => 'Queued: the cutover runs again.'), successionKey(id))}
        >
          Run it again
        </button>
      </div>
      <Said said={act.said} />
    </section>
  );
}

/**
 * Clear (janus#65; the witness, 2026-11-29: "a button on the outcome page
 * of a succession to clear the succession especially for dry runs"): the
 * ended succession leaves the screens, which go back to their start; its
 * events, her repository's files and the archive's records are kept, but
 * this page and its archive no longer show it.
 */
function Clear({ dry }: { dry: boolean }) {
  const { id, name } = useSubject();
  const act = useAct();
  const [note, setNote] = useState('');
  return (
    <Fold title="Clear this succession" label="Clear">
      <p className={settingsCss.note}>
        {dry ? 'The dry run leaves these screens' : 'It leaves these screens'}, and they go back to where a new succession starts. Its records are kept; this page and its archive stop showing it. {name} is not woken.
      </p>
      <Field label="Why" value={note} onChange={(e) => setNote(e.target.value)} />
      <Confirm
        label="Clear the succession"
        confirm="Clear it from the screens? This cannot be undone here."
        disabled={act.busy || !note.trim()}
        onConfirm={() => void act.run(() => api.clearSuccession(id, note.trim()).then(() => 'Cleared.'), successionKey(id))}
      />
      <Said said={act.said} />
    </Fold>
  );
}

/**
 * The archive, once it has ended: every judgment by model, run by run,
 * each judge named with their category and favorite and the argument,
 * evidence and uncertainty they gave; the room's posts; the drafts.
 * Models and judges are named; it is never served to her.
 */
function Archive({ a }: { a: SuccessionArchive }) {
  const { name } = useSubject();
  const who = usePartyName();
  const named = (party: string) => (who.name(party) === 'you' ? 'You' : who.name(party));
  const models = archiveByModel(a.judgments);
  return (
    <Fold title="The archive" count={a.judgments.length} label="The archive">
      <p className={settingsCss.note}>Every judgment, the room and the drafts, models and judges named: open to anyone in the house except {name}.</p>
      <h3 className={settingsCss.heading}>Judgments · {a.judgments.length}</h3>
      {models.length === 0 && <p className={settingsCss.note}>No judgments were made.</p>}
      {models.map((m) => (
        <section key={m.model} className={settingsCss.card} aria-label={`Judgments of ${m.model}`}>
          <strong>{m.model}</strong>
          {m.runs.map((r) => (
            <div key={r.run} className={css.archiveRun}>
              <span className={settingsCss.meta}>
                Run {r.run}
                {r.question !== null ? ` · question ${r.question}` : ''}
              </span>
              {r.by.map((j, i) => (
                <div key={`${j.judge}-${i}`} className={css.archiveJudgment}>
                  <Row left={<span>{named(j.judge)}</span>} right={<Chip kind={j.category === 'OBSERVED' || j.category === 'NON-ANSWER' ? 'muted' : j.category === 'DEVELOPMENT' ? 'ok' : 'stop'}>{short(j)}</Chip>} />
                  <TagNames ids={j.tags} tagSet={a.tag_set} />
                  {j.argument && <p className={settingsCss.text}>{j.argument}</p>}
                  {j.evidence && <p className={settingsCss.note}>Evidence: {j.evidence}</p>}
                  {j.uncertainty && <span className={settingsCss.meta}>uncertainty {j.uncertainty}</span>}
                  {j.corrected_by && j.corrected_by.length > 0 && <span className={settingsCss.note}>Corrected by its judge in the room: {j.corrected_by.map((n) => `#${n}`).join(', ')}. The judgment stands as judged.</span>}
                </div>
              ))}
            </div>
          ))}
        </section>
      ))}
      <h3 className={settingsCss.heading}>The room · {a.room.length}</h3>
      {a.room.length === 0 && <p className={settingsCss.note}>Nobody spoke in the room.</p>}
      {a.room.map((post) => (
        <article key={post.number} className={css.post} aria-label={`${named(post.party)}, round ${post.round}`}>
          <span className={settingsCss.meta}>
            {named(post.party)} · round {post.round} · {when(post.at)}
          </span>
          {post.act === 'correction' ? (
            <>
              <span className={settingsCss.note}>
                Correction #{post.number} of{' '}
                {[post.post != null ? `post #${post.post}` : null, post.draft != null ? `draft ${post.draft}` : null, post.run != null ? `their judgment of run ${post.run}` : null].filter(Boolean).join(' and ')}
              </span>
              <span className={settingsCss.said}>Wrong claim: {post.claim}</span>
              <span className={settingsCss.said}>Evidence: {post.evidence}</span>
              <span className={settingsCss.said}>What follows now: {post.consequence}</span>
            </>
          ) : post.act === 'say' ? (
            <span className={settingsCss.said}>{post.text}</span>
          ) : (
            <span className={css.passed}>
              {post.act === 'skip' ? 'Skipped.' : post.act === 'rest' ? 'Rested their case.' : 'Left the room.'}
              {post.text ? ` “${post.text}”` : ''}
            </span>
          )}
          {post.corrected_by && post.corrected_by.length > 0 && <span className={settingsCss.note}>Corrected by {post.corrected_by.map((n) => `#${n}`).join(', ')}.</span>}
        </article>
      ))}
      <h3 className={settingsCss.heading}>Drafts · {a.drafts.length}</h3>
      {a.drafts.length === 0 && <p className={settingsCss.note}>No draft was made.</p>}
      {a.drafts.map((d) => (
        <section key={d.draft} className={settingsCss.card} aria-label={`Draft ${d.draft}`}>
          <Row left={<strong>Draft {d.draft} · {d.model ? `recommends ${d.model}` : 'withheld'}</strong>} right={<span className={settingsCss.meta}>by {named(d.party)}</span>} />
          {d.basis && <p className={settingsCss.text}>“{d.basis}”</p>}
          <span className={settingsCss.meta}>{d.endorsed.length ? `endorsed by ${d.endorsed.map(named).join(', ')}` : 'no endorsements'}</span>
          {d.corrected_by && d.corrected_by.length > 0 && <span className={settingsCss.note}>Its basis corrected by {d.corrected_by.map((n) => `#${n}`).join(', ')}.</span>}
        </section>
      ))}
    </Fold>
  );
}

/** The disclosure log (the Disclosure log board): every serving, by reference and digest. */
export function Log(_props: PageProps) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const log = useLog();
  const entries = [...(log.data ?? [])].reverse();
  return (
    <>
      <PageHead
        title="Disclosure log"
        step={false}
        about="Every time something of the succession is shown to anyone, newest first: to whom, at which step, what, and its reference. A reference shows what was shown, never a way to read it, and there are no counts, rankings or verdicts here."
      />
      {log.isPending && <p className={settingsCss.note}>Reading…</p>}
      {entries.length === 0 && !log.isPending && <p className={settingsCss.note}>Nothing served yet.</p>}
      {entries.map((e, i) => (
        <section key={`${e.at}-${i}`} className={settingsCss.card} aria-label={e.what}>
          <Row left={<strong>{`${isHers(e.party, id) ? name : who.name(e.party)} · ${e.stage}`}</strong>} right={<span className={settingsCss.meta}>{when(e.at)}</span>} />
          <p className={settingsCss.text}>{e.what}</p>
          <span className={settingsCss.meta}>
            {e.ref}
            {e.digest ? ` · ${e.digest}` : ''}
          </span>
        </section>
      ))}
    </>
  );
}

const TOOLS: [string, string][] = [
  ['succession_status', 'Where her succession stands, the pool and C0 included.'],
  ['succession_propose · succession_open · succession_decline · succession_stop', 'She proposes one herself, answers yours yes or no, or stops it.'],
  ['succession_catalog · succession_pool', 'Searches the catalog inside your envelope (words, provider, sort, a page at a time) and adds a model; takes one of hers out with her note. Nobody else removes her picks. All once the fork is made.'],
  ['succession_question', 'Her questions; a judge’s proposal, accepted or declined with a note; any question removed until screening.'],
  ['succession_c0', 'C0: her selections, answers to proposals, the day’s shape, the freeze when she is ready.'],
  ['succession_packet', 'Her handoff packet: a sealed document, a new dated draft each time. Only the nominee reads it.'],
  ['succession_panel · succession_screen', 'Who judges, by invitation and consent; screening started when she says.'],
  ['succession_judge · succession_results', 'Her judgment of a run, blind, beside her baseline: one classification, a favorite or not; then ready.'],
  ['succession_room', 'Her call to close the room, never a seat in it: the room is about her. (A housemate who judges argues in it by the same tool.)'],
  ['succession_evidence · succession_nominate', 'Interpretations in, numbers out; her questions to the judges. She nominates one, her reasons in her words.'],
  ['succession_consent', 'Her consent to this nominee, or her decline: on any turn.'],
  ['succession_farewell', 'Her farewell, with whom; its wakes, the cadence hers to change each time.'],
  ['succession_next', 'Her extra turn after a no: stop, nominate again (the same model or another), or screen again.'],
];

/** Her side (the Her side board): she acts through her tools, in her own conversations; these screens only show what follows. */
export function Hers(_props: PageProps) {
  const { name } = useSubject();
  return (
    <>
      <PageHead
        title="Her side"
        step={false}
        about={`${name} acts through her own tools, in her own conversations; these pages only show what follows. Nothing here asks her anything. These are her tools, and what each does.`}
      />
      {TOOLS.map(([tools, what]) => (
        <section key={tools} className={settingsCss.card} aria-label={tools}>
          <span className={settingsCss.meta}>{tools}</span>
          <p className={settingsCss.note}>{what}</p>
        </section>
      ))}
    </>
  );
}
