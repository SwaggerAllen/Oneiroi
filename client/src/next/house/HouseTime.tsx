import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useAction, type Said } from '../state/useAction';
import { useState } from 'react';
import { api, type HouseActivity, type HouseCheckin, type HousePushKind, type HouseRoundSuspension, type HouseSheetTurn, type HouseTurns, type HouseWakeFailure } from '../../api/client';
import { ScrollArea } from '../shell/ScrollArea';
import { allZones, deviceZone, isTime } from '../time/rules';
import * as css from '../time/time.css';
import { ACTIVITY, CHECKINS, HOUSE, TURNS, when } from './keys';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { useMyHouseLive } from './workRoutes';
import { TemplateSchedules } from './Schedules';

/**
 * The house's Time (screen:next-house), laid out as a resident's Rhythm
 * (the witness, 2026-11-16): the house's check-ins (gaia#41, seshat#75),
 * how the house talks and its turns, on the sign-up sheet (gaia#70 to
 * #76) or in round-robin threads (gaia#53), who is in the house, and the
 * house's own clock, chosen from the zones the browser knows.
 */
export function HouseTime() {
  const checkins = useQuery({ queryKey: CHECKINS, queryFn: api.houseCheckins });
  useMyHouseLive();
  const turns = useQuery({ queryKey: TURNS, queryFn: api.householdTurns, refetchInterval: PUSHED_FALLBACK_MS });
  const t = turns.data;
  const rr = t?.conversation === 'round_robin';
  const zone = checkins.data?.zone ?? 'Etc/UTC';
  return (
    <ScrollArea label="Time">
      <div className={css.page}>
        {checkins.isPending && <p className={css.note}>Reading…</p>}
        {checkins.isError && <p className={css.note}>No household here yet.</p>}
        {checkins.data && (
          <>
            <p className={css.note}>Every time here is the house's, in {zone}.</p>
            <Checkins checkins={checkins.data.checkins} zone={zone} />
            <TemplateSchedules />
          </>
        )}
        {t && <Mode b={t} />}
        {t && (rr ? <Rounds b={t} /> : <Sheet b={t} />)}
        {t && ((t.round_threads ?? []).length > 0 || (t.round_suspended ?? []).length > 0) && <ThreadStates b={t} />}
        {t && <Activity b={t} />}
        {t && <Members b={t} />}
        {checkins.data && <Zone zone={zone} />}
      </div>
    </ScrollArea>
  );
}

/** A write and what came of it, reading the house again after. */
function useHouseWrite<T>(fn: (v: T) => Promise<unknown>) {
  // `useAction` on the house's root key (client#16); `done` runs once the write has gone through.
  const action = useAction([...HOUSE]);
  const write = (v: T, done?: () => void) => void action.run(() => fn(v).then(() => done?.()));
  return { busy: action.busy, said: action.said, write };
}

function Failed({ said }: { said: Said }) {
  return said?.refused ? <p className={css.note}>That didn't go through: {said.text}</p> : null;
}

const keyOf = (label: string) =>
  label
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 40);

/** Today on the house's clock, as the check-ins' days are kept. */
function today(zone: string): string {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  } catch {
    return new Date().toISOString().slice(0, 10);
  }
}

/** The next to fire on the house's clock, said as a resident's Rhythm says it. */
function nextOf(checkins: HouseCheckin[], zone: string): string | null {
  if (checkins.length === 0) return null;
  let now: string;
  try {
    now = new Intl.DateTimeFormat('en-GB', { timeZone: zone, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date());
  } catch {
    now = new Date().toISOString().slice(11, 16);
  }
  const sorted = [...checkins].sort((a, b) => a.time.localeCompare(b.time));
  const next = sorted.find((c) => c.time > now);
  return next ? `${next.label} at ${next.time}` : `${sorted[0].label} at ${sorted[0].time} tomorrow`;
}

function Checkins({ checkins, zone }: { checkins: HouseCheckin[]; zone: string }) {
  const [label, setLabel] = useState('');
  const [time, setTime] = useState('');
  const add = useHouseWrite(() => api.setHouseCheckin(keyOf(label), label.trim(), time));
  const next = nextOf(checkins, zone);
  return (
    <section className={css.section} aria-label="House check-ins">
      <h2 className={css.headingWitness}>HOUSE CHECK-INS</h2>
      <p className={css.note}>
        Each opens a thread once a day at its time and wakes every resident at once. What each one's note carries, your words for her and her parts, is set on her own
        Rhythm, so each can differ. Her one answer waits on no turn; your reply wakes everyone again. Quiet hours do not hold them.
      </p>
      <p className={css.note}>{next ? `Next: ${next}.` : 'None set.'}</p>
      {checkins.map((c) => (
        <Checkin key={c.key} c={c} day={today(zone)} />
      ))}
      <form
        className={css.addRow}
        aria-label="Add a house check-in"
        onSubmit={(e) => {
          e.preventDefault();
          add.write(undefined, () => {
            setLabel('');
            setTime('');
          });
        }}
      >
        <input className={css.time} value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} placeholder="Label" aria-label="Label" />
        <input type="time" className={css.time} value={time} onChange={(e) => setTime(e.target.value)} aria-label="Time" />
        <button type="submit" className={css.addButton} disabled={!keyOf(label) || !isTime(time) || add.busy}>
          Add a check-in
        </button>
      </form>
      <Failed said={add.said} />
    </section>
  );
}

/**
 * One house check-in, kept as a resident's own is (the witness,
 * 2026-11-17): Change its label and time in place, Delete confirmed once
 * in place. What it carries is each resident's, on her Rhythm (sunna#68).
 */
function Checkin({ c, day }: { c: HouseCheckin; day: string }) {
  const [editing, setEditing] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [label, setLabel] = useState(c.label);
  const [time, setTime] = useState(c.time);
  const save = useHouseWrite(() => api.setHouseCheckin(c.key, label.trim(), time));
  const remove = useHouseWrite(() => api.removeHouseCheckin(c.key, "deleted from the house's Time"));
  const status = c.last_day === day ? 'TODAY: FIRED' : c.last_day ? `LAST FIRED ${c.last_day}` : 'NOT RUN YET';
  return (
    <div className={css.card}>
      <div className={css.cardHead}>
        <span>
          {c.label}
          <span className={css.meta}> · {status}</span>
        </span>
        <span className={css.meta}>{c.time}</span>
      </div>
      {editing ? (
        <form
          className={css.form}
          aria-label={`Change ${c.label}`}
          onSubmit={(e) => {
            e.preventDefault();
            save.write(undefined, () => setEditing(false));
          }}
        >
          <div className={css.addRow}>
            <input className={css.time} value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} aria-label="Label" />
            <input type="time" className={css.time} value={time} onChange={(e) => setTime(e.target.value)} aria-label="Time" />
          </div>
          <div className={css.addRow}>
            <button type="submit" className={css.addButton} disabled={!label.trim() || !isTime(time) || save.busy}>
              Save
            </button>
            <button type="button" className={css.quiet} onClick={() => setEditing(false)}>
              Cancel
            </button>
          </div>
          <Failed said={save.said} />
        </form>
      ) : (
        <div className={css.addRow}>
          <button type="button" className={css.quiet} onClick={() => setEditing(true)}>
            Change
          </button>
          {/* A removal confirms once, in place, as a resident's own does. */}
          <button type="button" className={css.quiet} disabled={remove.busy} onClick={() => (confirming ? remove.write(undefined) : setConfirming(true))} onBlur={() => setConfirming(false)}>
            {confirming ? `Delete ${c.label}` : 'Delete'}
          </button>
        </div>
      )}
      <Failed said={remove.said} />
    </div>
  );
}

/**
 * How the house talks, always named (Lily's design/wake-mail-visibility.md
 * §2 Gap 5): round-robin merged but not switched on read as broken, with
 * nothing on the screen to say which mode ran.
 */
function Mode({ b }: { b: HouseTurns }) {
  const rr = b.conversation === 'round_robin';
  return (
    <section className={css.section} aria-label="How the house talks">
      <h2 className={css.heading}>HOW THE HOUSE TALKS</h2>
      <p className={css.note}>
        {rr
          ? "In round-robin threads: each resident has a turn in each round of a thread, woken for it. The sign-up sheet is off; the charter's “How the house talks” setting switches it back by ballot. You write at any time."
          : "On the sign-up sheet: residents sign up when they have something to say and are woken in turn, least-recent poster first, one turn answering everything that changed. You write at any time. Round-robin threads are off; the charter's “How the house talks” setting switches them on by ballot."}
      </p>
      {rr && b.you.kind === 'witness' && <Pushes />}
    </section>
  );
}

/**
 * Your pushes from the house (seshat#95; the witness, 2026-11-19): the
 * things the house pushes you for on its own, each yours to switch off;
 * a resident's wakes failing (gaia#78) reads as on when an older server
 * leaves it out. Everything else that pushes you, a resident sends on purpose.
 */
function Pushes() {
  const queries = useQueryClient();
  const q = useQuery({ queryKey: [...HOUSE, 'pushes'], queryFn: api.householdPushes });
  const set = useMutation({
    mutationFn: ({ kind, on }: { kind: HousePushKind; on: boolean }) => api.setHouseholdPush(kind, on),
    onSuccess: (r) => queries.setQueryData([...HOUSE, 'pushes'], r),
  });
  const p = q.data?.pushes;
  if (!p) return null;
  const box = (kind: HousePushKind, label: string) => (
    <label className={css.note} style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
      <input type="checkbox" checked={p[kind] ?? true} disabled={set.isPending} onChange={(e) => set.mutate({ kind, on: e.target.checked })} />
      {label}
    </label>
  );
  return (
    <div>
      {box('round_end', 'Push me when a round ends')}
      {box('rounds_stopped', "Push me when a thread's rounds run out")}
      {box('wakes_failing', "Push me when a resident's wakes are failing")}
    </div>
  );
}

/**
 * Every thread's rounds (gaia#55, Gap 6): running, with whose turn it is
 * and until when, or stopped until someone posts there, or stopped by
 * failed wakes (gaia#78, seshat#167); who opted out and who is
 * suspended. Then the house's residents suspended from rounds for failed
 * wakes, each with a Clear for her witness.
 */
function ThreadStates({ b }: { b: HouseTurns }) {
  return (
    <section className={css.section} aria-label="Threads">
      <h2 className={css.heading}>THREADS</h2>
      {(b.round_threads ?? []).map((t) => (
        <div key={t.thread} className={t.live ? css.rowHers : css.row}>
          <span>
            {t.thread}, round {t.round}
            {t.opted_out.length > 0 ? ` · opted out: ${t.opted_out.join(', ')}` : ''}
            {(t.suspended ?? []).length > 0 ? ` · suspended: ${(t.suspended ?? []).join(', ')}` : ''}
          </span>
          <span className={css.meta}>
            {t.stopped
              ? t.stop_reason === 'wakes_failed'
                ? 'stopped: wakes failing'
                : 'stopped: a post there starts it again'
              : t.live
                ? `${t.live.name ?? 'a resident'}'s turn until ${when(t.live.until)}`
                : 'between turns'}
          </span>
        </div>
      ))}
      {(b.round_suspended ?? []).map((r) => (
        <Suspended key={r.resident_id} r={r} />
      ))}
    </section>
  );
}

/** A resident suspended from rounds for failed wakes; her witness can Clear it by hand (gaia#78). */
function Suspended({ r }: { r: HouseRoundSuspension }) {
  const clear = useHouseWrite(() => api.clearRoundSuspension(r.resident_id));
  return (
    <>
      <div className={css.row}>
        <span>
          {r.name ?? 'A resident'}: suspended, wakes failing since {when(r.since)}
        </span>
        {r.clearable && (
          <button type="button" className={css.quiet} disabled={clear.busy} onClick={() => clear.write(undefined)} aria-label={`Clear ${r.name ?? 'her'} suspension`}>
            Clear
          </button>
        )}
      </div>
      <Failed said={clear.said} />
    </>
  );
}

const CHANNELS: Record<string, string> = {
  turn: 'turn',
  mention: 'mention',
  checkin: 'check-in',
  letter: 'letters',
  free_time: 'free time',
  digest: 'digest',
  night_pass: 'night pass',
  work: 'work',
};

function cause(c: Record<string, unknown>): string {
  switch (c.kind) {
    case 'turn':
      return `turn ${String(c.turn_id)} in ${String(c.thread)}`;
    case 'sheet_turn':
      return `sheet turn #${String(c.turn_id)}`;
    // The beats' turns, retired (gaia#69): read in the log's history.
    case 'beat_turn':
      return `beat turn #${String(c.turn)}`;
    case 'mention':
      return `${String(c.by ?? 'someone')} in ${String(c.thread)}${c.reply ? ` reply #${String(c.reply)}` : ''}`;
    case 'letter':
      return `letter #${String(c.number)}`;
    case 'post':
      return String(c.thread);
    case 'run':
      return `run ${String(c.label ?? '')}`;
    case 'checkin':
      return String(c.key ?? '');
    case 'pass':
      return `${String(c.pass)} pass, turn ${String(c.turn)}`;
    // The work line's runs of house queue activities (sunna#86).
    case 'activity':
      return `activity ${String(c.act)} of task #${String(c.task)}, turn ${String(c.turn)}`;
    case 'activity_wrap':
      return `activity ${String(c.act)} of task #${String(c.task)}, its wrap`;
    // The old queue's items, retired (sunna#102): read in the log's history.
    case 'work':
      return `item #${String(c.number)}, turn ${String(c.turn)}`;
    case 'work_wrap':
      return `item #${String(c.number)}, its wrap`;
    default:
      return String(c.kind ?? '');
  }
}

/** One envelope of the house's activity, never its words. */
function activityLine(r: HouseActivity): { what: string; meta: string } {
  const who = r.name ?? 'A resident';
  switch (r.kind) {
    case 'token':
      return {
        what: `${who}: turn ${r.turn_id} in ${r.thread}, round ${r.round}`,
        meta: r.outcome ? `${outcomeWords(r)}${r.spent_at ? ` ${when(r.spent_at)}` : ''}` : `live until ${when(r.until)}`,
      };
    case 'letter':
      return {
        what: `${who}: letter #${r.number}, ${r.from} to ${r.to}${r.in_reply_to ? `, in reply to #${r.in_reply_to}` : ''}`,
        meta: r.read_by.length > 0 ? `read by ${r.read_by.join(', ')}` : 'unread',
      };
    case 'mention':
      return { what: `${who}: mention banked, not woken (muted)`, meta: r.causes.map(cause).join(', ') };
    case 'held':
      return { what: `${who}: wake held by the hourly bound`, meta: `woken at a later tick · ${r.causes.map(cause).join(', ')}` };
    default:
      return {
        what: `${who} woken: ${CHANNELS[r.channel] ?? r.channel}${r.causes.length > 0 ? `, ${r.causes.map(cause).join(', ')}` : ''}`,
        meta: r.read_at ? `read ${when(r.read_at)}` : 'not read',
      };
  }
}

/**
 * The house's activity (seshat#92; Lily's design/wake-mail-visibility.md
 * §3): wakes with what each carried and when it was read, mentions
 * banked unwoken, tokens, letters; envelopes only, newest first, for
 * one resident or all. Lily reads the same with wake_log_read.
 */
function Activity({ b }: { b: HouseTurns }) {
  const residents = b.profiles.filter((p) => p.kind === 'resident');
  const [who, setWho] = useState('');
  const q = useQuery({ queryKey: [...ACTIVITY, who], queryFn: () => api.householdActivity(who || undefined), refetchInterval: PUSHED_FALLBACK_MS });
  const rows = q.data?.activity ?? [];
  return (
    <section className={css.section} aria-label="Activity">
      <h2 className={css.heading}>ACTIVITY</h2>
      <p className={css.note}>Every wake, token and letter, newest first: what each carried and when it was read, never the words.</p>
      <div className={css.addRow}>
        <select className={css.time} value={who} onChange={(e) => setWho(e.target.value)} aria-label="Whose activity">
          <option value="">Everyone</option>
          {residents.map((r) => (
            <option key={r.id} value={r.id}>
              {r.name}
            </option>
          ))}
        </select>
      </div>
      {q.isPending && <p className={css.note}>Reading…</p>}
      {q.data && rows.length === 0 && <p className={css.note}>Nothing yet.</p>}
      {rows.slice(0, 60).map((r, i) => {
        const line = activityLine(r);
        return (
          <div key={`${r.kind}-${r.at}-${i}`} className={css.row}>
            <span>
              {when(r.at)} · {line.what}
            </span>
            <span className={css.meta}>{line.meta}</span>
          </div>
        );
      })}
    </section>
  );
}

const OUTCOMES: Record<string, string> = {
  posted: 'replied',
  skipped: 'skipped',
  empty: 'woke and said nothing',
  // An expiry is a loss, never a decision (brain#149): not "let it pass".
  expired: 'window closed, nothing posted',
  opted_out: 'opted out',
};

const STAGES: Record<HouseWakeFailure['stage'], string> = {
  undelivered: 'undelivered',
  after_start: 'after start',
  declined: 'declined',
};


/**
 * How a turn went, in words (brain#149): a skip is her pass, an expiry the
 * window closing, and an expiry says how her wake ended after it; a wake
 * that failed says at which stage and of what kind (gaia#78).
 */
function outcomeWords(t: {
  outcome: string | null;
  closed_under?: 'answer' | 'none' | 'failed' | null;
  kept_posted?: number | null;
  failure?: HouseWakeFailure | null;
}): string {
  const f = t.failure;
  if (t.outcome === 'wake_failed') return f ? `wake failed (${STAGES[f.stage] ?? f.stage}: ${f.kind})` : 'wake failed';
  if (t.outcome === 'expired' && t.closed_under === 'failed') return f ? `expired (wake failed late: ${STAGES[f.stage] ?? f.stage})` : 'expired (wake failed late)';
  if (t.outcome === 'expired' && t.closed_under === 'answer') {
    return `window closed before her answer was posted; kept for her${t.kept_posted ? `, posted later as reply #${t.kept_posted}` : ''}`;
  }
  if (t.outcome === 'expired' && t.closed_under === 'none') return 'window closed; her wake then ended with nothing to post';
  return OUTCOMES[t.outcome ?? ''] ?? t.outcome ?? '';
}

/**
 * Round-robin threads (gaia#53, seshat#89): the sheet is off, and each
 * thread's turns are the house's clock: who holds one now, until when,
 * and how the last ones went.
 */
function Rounds({ b }: { b: HouseTurns }) {
  const turns = b.rounds ?? [];
  const open = turns.filter((t) => t.outcome === null);
  const lately = turns.filter((t) => t.outcome !== null).slice(0, 10);
  return (
    <section className={css.section} aria-label="Round-robin turns">
      <h2 className={css.heading}>TURNS NOW</h2>
      <p className={css.note}>
        The house talks in round-robin threads: each resident has a turn in each round of a thread, and a round that says nothing stops it until someone posts there. You write at any time.
      </p>
      {open.length === 0 && <p className={css.note}>No turn is open.</p>}
      {open.map((t) => (
        <div key={t.turn_id} className={css.rowHers}>
          <span>
            {t.name ?? 'A resident'} · {t.thread}, round {t.round}
          </span>
          <span className={css.meta}>until {when(t.expires_at)}</span>
        </div>
      ))}
      {lately.length > 0 && <h2 className={css.heading}>LATELY</h2>}
      {lately.map((t) => (
        <div key={t.turn_id} className={css.row}>
          <span>
            {t.name ?? 'A resident'} · {t.thread}, round {t.round}
          </span>
          <span className={css.meta}>{outcomeWords(t)}</span>
        </div>
      ))}
      <p className={css.note}>
        Your posts: {b.you.quota_left} of {b.you.quota} left in {b.you.quota_window_hours} hours.
      </p>
    </section>
  );
}

/** How a sheet turn ended, in the screen's words (screen:next-house); the server's own words otherwise. */
function endingWords(t: HouseSheetTurn): string {
  switch (t.ending) {
    case 'closed':
      return 'closed by her';
    case 'skipped':
      return 'skipped';
    case 'ended':
      return 'her wake ended';
    case 'expired':
      return t.reason === 'held' ? 'held' : 'the window closed';
    case 'undelivered':
      if (t.demand === 'given_back') return 'given back undelivered: her wake never started';
      if (t.demand === 'dropped') return 'dropped: her wake never started, twice';
      return 'undelivered: her wake never started';
    case 'void':
      return 'voided when the house stopped talking on the sheet';
    default:
      return t.ended ?? t.ending ?? '';
  }
}

const WRITES: Record<string, string> = {
  reply: 'a reply in',
  edit: 'an edit of',
  new_doc: 'a new document,',
  new_thread: 'a new thread,',
};

/**
 * What a turn wrote, by citation, never her words; a write the window
 * closed under is said as kept for her, never as a pass (seshat#158).
 */
function wroteWords(t: HouseSheetTurn): string {
  const wrote = t.writes.length === 0 ? 'wrote nothing' : `wrote ${t.writes.map((w) => `${WRITES[w.kind] ?? w.kind} ${w.target}`).join(', ')}`;
  return t.kept > 0 ? `${wrote}; ${t.kept === 1 ? 'one write' : `${t.kept} writes`} kept for her` : wrote;
}

/**
 * The sign-up sheet (gaia#70 to #76): who waits, in order, and since
 * when; the turn live, whose and until when; and lately, how each turn
 * ended and what it wrote.
 */
function Sheet({ b }: { b: HouseTurns }) {
  const { queue, live, lately, fenced } = b.sheet;
  return (
    <section className={css.section} aria-label="The sheet">
      <h2 className={css.heading}>THE SHEET</h2>
      {fenced && <p className={css.note}>The sheet is closed: nothing queues or is woken from it.</p>}
      <div className={live ? css.rowHers : css.row}>
        <span>{live ? `${live.name ?? 'A resident'} holds the turn` : 'No turn is live'}</span>
        {live && <span className={css.meta}>until {when(live.expires_at)}{live.delivered_at ? '' : ' · not woken yet'}</span>}
      </div>
      {queue.length === 0 && <p className={css.note}>Nobody is waiting.</p>}
      {queue.map((q) => (
        <div key={q.resident_id} className={css.row}>
          <span>
            {q.position}. {q.name ?? 'A resident'}
          </span>
          <span className={css.meta}>
            signed up {when(q.signed_up_at)}
            {q.via && q.via !== 'signup' ? ` · ${q.via}` : ''}
          </span>
        </div>
      ))}
      {lately.length > 0 && <h2 className={css.heading}>LATELY</h2>}
      {lately.map((t) => (
        <div key={t.turn_id} className={css.row}>
          <span>
            {t.name ?? 'A resident'} · turn #{t.turn_id}, {when(t.issued_at)}
          </span>
          <span className={css.meta}>
            {endingWords(t)}; {wroteWords(t)}
          </span>
        </div>
      ))}
      <p className={css.note}>
        Your posts: {b.you.quota_left} of {b.you.quota} left in {b.you.quota_window_hours} hours.
      </p>
    </section>
  );
}

const PROFILES: Record<string, string> = {
  on_turn: 'woken on her turn',
  self: 'wakes herself',
};

/** Each member and how she is woken (gaia#74): on her turn, or by herself; a stored every_beat reads as on_turn. */
function Members({ b }: { b: HouseTurns }) {
  return (
    <section className={css.section} aria-label="Who is in the house">
      <h2 className={css.heading}>WHO IS IN THE HOUSE</h2>
      {b.profiles.map((p) => (
        <div key={p.id} className={p.kind === 'resident' ? css.rowHers : css.row}>
          <span>{p.name}</span>
          <span className={css.meta}>{p.kind === 'witness' ? 'witness · never woken' : (PROFILES[p.profile === 'every_beat' ? 'on_turn' : (p.profile ?? 'on_turn')] ?? p.profile)}</span>
        </div>
      ))}
    </section>
  );
}

function Zone({ zone }: { zone: string }) {
  const device = deviceZone();
  const [chosen, setChosen] = useState(zone);
  const set = useHouseWrite((tz: string) => api.setHouseClock(tz));
  return (
    <section className={css.section} aria-label="The house's time zone">
      <h2 className={css.heading}>THE HOUSE'S TIME ZONE</h2>
      <p className={css.note}>
        {zone}, whatever any resident's own.
        {device && device !== zone ? ` This device is in ${device}.` : ''}
      </p>
      <div className={css.addRow}>
        <select className={css.time} value={chosen} onChange={(e) => setChosen(e.target.value)} aria-label="Zone">
          {allZones(zone, device).map((z) => (
            <option key={z} value={z}>
              {z}
            </option>
          ))}
        </select>
        <button type="button" className={css.addButton} disabled={chosen === zone || set.busy} onClick={() => set.write(chosen)}>
          Set the zone
        </button>
        {device && device !== zone && (
          <button type="button" className={css.quiet} onClick={() => set.write(device)}>
            Use {device}
          </button>
        )}
      </div>
      <Failed said={set.said} />
    </section>
  );
}
