import { useState, type ReactNode } from 'react';
import { api } from '../../api/client';
import type { Preparation, Seat, ThreadEntry, ThreadStep } from '../../api/types';
import { Said, Select, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useSubject } from '../state/resident';
import { Chip, Row, WhoReads } from './common';
import { isMine, when } from './logic';
import * as css from './succession.css';
import { stepTab, successionKey, usePartyName, useSuccession, useThread, useThreadReaders, useWorkspace } from './hooks';
import { ThreadView } from '../house/Threads';
import { useShell } from '../state/store';

// The workspace's threads on the succession screens (janus#49, #54,
// canvas HxVULHoUubBez279kEAnqt "The questions · its thread"): a step's
// page carries its own thing and its thread as two tabs; the thread reads
// the step's events and what is said there, and says something by name,
// or gives one resident a turn.

/**
 * A step's page in two tabs, its own thing and its thread, chosen from
 * the bar at the bottom (SuccessionTabs) by the page's path.
 */
export function StepTabs({ step, children }: { step: ThreadStep; children: ReactNode }) {
  const path = useShell((x) => x.pagePath);
  return stepTab(path) === 'thread' ? <StepThread step={step} /> : <>{children}</>;
}

/**
 * A step's thread: its entries, oldest first, then the way to speak in it.
 * Its workspace open (janus#104), the thread is the house's thread view
 * of `threads/step-<step>` there, mounted by a space and pushed on its
 * channel, with the succession's own reading (what came before the move
 * beside it) a fold below; speaking stays the succession's, its rounds.
 */
export function StepThread({ step }: { step: ThreadStep }) {
  const { id } = useSubject();
  const thread = useThread(step);
  const readers = useThreadReaders(step);
  const ws = useWorkspace();
  const entries = thread.data ?? [];
  const workspaceId = ws.data?.workspace_id ?? null;
  const list = (
    <>
      {thread.isLoading && <p className={settingsCss.note}>Reading…</p>}
      {!thread.isLoading && entries.length === 0 && <p className={settingsCss.note}>Nothing here yet.</p>}
      {entries.map((e) => (
        <Entry key={e.seq} e={e} />
      ))}
    </>
  );
  return (
    <>
      <section className={settingsCss.card} aria-label="The thread">
        <h2 className={settingsCss.heading}>The thread · this step's events and talk</h2>
        <WhoReads readers={readers.data} />
        {workspaceId ? (
          <>
            <ThreadView space={{ kind: 'succession', residentId: id, workspaceId }} path={`threads/step-${step}`} />
            <details>
              <summary className={settingsCss.note}>Every entry, with any from before it moved to the workspace</summary>
              {list}
            </details>
          </>
        ) : (
          list
        )}
      </section>
      <Remark step={step} />
      <Turn step={step} />
      <p className={settingsCss.note}>In her succession's own workspace. Entries name the thing and its version, and link to it; the words stay where they were written.</p>
    </>
  );
}

function Entry({ e }: { e: ThreadEntry }) {
  const at = <span className={css.entryAt}>{when(e.at)}</span>;
  switch (e.kind) {
    case 'event':
      return (
        <div className={css.entry}>
          <span className={css.entryEvent}>{e.text}</span>
          {at}
        </div>
      );
    case 'skip':
      return (
        <div className={css.entry}>
          <span className={css.entryEvent}>{e.by} passed.</span>
          {at}
        </div>
      );
    case 'turn':
      return (
        <div className={css.entry}>
          <span className={css.entryTurn}>
            {e.by} gave {e.to} a turn: {e.text}
          </span>
          {at}
        </div>
      );
    default:
      return (
        <div className={css.entry}>
          <span className={settingsCss.note}>
            <strong>{e.by}</strong>
          </span>
          <span className={css.entryWords}>{e.text}</span>
          {at}
        </div>
      );
  }
}

/** A remark, by name: it starts a round, her and her judges woken one at a time to answer or pass. */
function Remark({ step }: { step: ThreadStep }) {
  const { id } = useSubject();
  const act = useAct();
  const [text, setText] = useState('');
  const say = () =>
    void act.run(
      () =>
        api.successionRemark(id, step, text).then(() => {
          setText('');
          return 'Said. Its round goes to her and her judges, one at a time.';
        }),
      successionKey(id),
    );
  return (
    <section className={settingsCss.card} aria-label="Say something">
      <TextArea label="Say something in this step, by name" value={text} onChange={(e) => setText(e.target.value)} />
      <p className={settingsCss.note}>A remark starts a round: she and her judges are woken one at a time to answer or pass. To wake one of them on purpose, give a turn.</p>
      <div className={settingsCss.row}>
        <button type="button" className={settingsCss.primary} disabled={act.busy || !text.trim()} onClick={say}>
          Say it
        </button>
      </div>
      <Said said={act.said} />
    </section>
  );
}

/** A turn in this step for one resident: her, or a resident judge on her panel. */
function Turn({ step }: { step: ThreadStep }) {
  const { id, name } = useSubject();
  const act = useAct();
  const [open, setOpen] = useState(false);
  const [to, setTo] = useState(name);
  const [text, setText] = useState('');
  const [alone, setAlone] = useState(false);
  const give = () =>
    void act.run(
      () =>
        api.successionTurn(id, step, to, text, alone).then(() => {
          setText('');
          setOpen(false);
          return `${to} has a turn here, woken with your words.`;
        }),
      successionKey(id),
    );
  return (
    <section className={settingsCss.card} aria-label="Give a turn">
      {!open ? (
        <button type="button" className={settingsCss.secondary} onClick={() => setOpen(true)}>
          Give a turn…
        </button>
      ) : (
        <>
          <h2 className={settingsCss.heading}>Give a turn in this step</h2>
          <Residents value={to} onChange={setTo} />
          <TextArea label="What for" value={text} onChange={(e) => setText(e.target.value)} />
          <label className={settingsCss.row}>
            <input type="checkbox" checked={alone} onChange={(e) => setAlone(e.target.checked)} />
            <span>Only she reads my words (the thread says you gave her a turn, not what for)</span>
          </label>
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.primary} disabled={act.busy || !text.trim()} onClick={give}>
              Give the turn
            </button>
            <button type="button" className={settingsCss.secondary} onClick={() => setOpen(false)}>
              Cancel
            </button>
          </div>
        </>
      )}
      <Said said={act.said} />
    </section>
  );
}

/** Her and the resident judges on her panel, by name. */
function Residents({ value, onChange }: { value: string; onChange: (v: string) => void }) {
  const { name } = useSubject();
  const who = usePartyName();
  const panel = useSuccession().data?.preparation?.panel ?? [];
  const judges = panel.filter((j) => (j.state === 'in' || j.state === 'judge') && j.party.startsWith('resident:')).map((j) => j.party);
  return (
    <Select label="Who" value={value} onChange={onChange}>
      <option value={name}>{name}</option>
      {judges.map((party) => (
        <option key={party} value={who.name(party)}>
          {who.name(party)}
        </option>
      ))}
    </Select>
  );
}

/**
 * Her set's close or her freeze, seat by seat (janus#48, #52): each
 * judge's mark on the version now, her waivers, and your own mark.
 */
export function Gate({ action, p }: { action: 'questions' | 'c0'; p: Preparation | undefined }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const seats: Seat[] = (action === 'questions' ? p?.question_seats : (p?.freeze_judges as Seat[] | undefined)) ?? [];
  const version = action === 'questions' ? p?.questions_version : p?.c0_version;
  const closed = action === 'questions' ? p?.questions_done_at : p?.c0_frozen_at;
  const mine = seats.find((s) => isMine(s.party, who.me));
  const ready = seats.filter((s) => s.ready).length;
  const mark = (yes: boolean) =>
    void act.run(() => api.successionReady(id, yes, action).then(() => (yes ? `Ready, on version ${version ?? ''}.` : 'Marked not yet.')), successionKey(id));
  if (closed) return null;
  return (
    <section className={`${settingsCss.card} ${css.now}`} aria-label={action === 'questions' ? 'Her set’s close' : 'Her freeze'}>
      <Row
        left={<strong>{action === 'questions' ? `Her set · version ${version ?? 0}` : `C0 · version ${version ?? 0}`}</strong>}
        right={<Chip kind={ready === seats.length && seats.length > 0 ? 'ok' : 'now'}>{`${ready} of ${seats.length} ready`}</Chip>}
      />
      <p className={settingsCss.note}>
        {action === 'questions'
          ? `Her set closes when every judge is ready on it as it stands, or ${name} waives one; the close is hers, once she has opened it to you.`
          : `Her freeze waits on her set closed and every judge ready on C0 as it stands, the day's shape included, or her waiver; it is hers.`}
      </p>
      {seats.map((s) => (
        <div key={s.party} className={css.seat}>
          <span>{isMine(s.party, who.me) ? 'You' : who.name(s.party)}</span>
          <Chip kind={s.ready ? 'ok' : s.state === 'invited' ? 'wait' : 'muted'}>
            {s.state === 'invited' ? 'invited, not answered' : s.waived ? 'waived' : s.mark === true ? 'ready' : s.mark === false ? 'not yet' : 'no mark'}
          </Chip>
        </div>
      ))}
      {mine && mine.state === 'in' && (
        <div className={settingsCss.row}>
          <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => mark(true)}>
            Ready on version {version ?? 0}
          </button>
          <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => mark(false)}>
            Not yet
          </button>
        </div>
      )}
      <Said said={act.said} />
    </section>
  );
}
