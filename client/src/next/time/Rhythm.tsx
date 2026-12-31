import { CopyCitation } from '../shell/CopyCitation';
import { WithCite } from '../shell/picker/CitePlus';
import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { CheckinPart, ScheduleCheckin, ScheduleToday } from '../../api/types';
import { ScrollArea } from '../shell/ScrollArea';
import { useSubject } from '../state/resident';
import { surfaceAdditionLabel, surfaceAdditionNames } from '../state/surfaceAdditions';
import { allZones, canAddSlot, deviceZone, isHours, isTime, isWindow, missedWords, moveSlot, slotWords, SLOTS, workInQuietWords } from './rules';
import * as css from './time.css';
import { timeKey } from './keys';
import { useAction, type Said } from '../state/useAction';

/**
 * Rhythm: the rules the calendar's events come from, edited in one place
 * (ui-structures.md D), ported from the current client's Schedule. Every
 * time is HH:MM where she lives. The witness may move her free time and
 * add to it, never take a slot away (the free-time term,
 * scheduling-notes.md); a slot is changed by moving it.
 */
export function Rhythm() {
  const { id, name } = useSubject();
  const schedule = useQuery({ queryKey: timeKey(id, 'schedule'), queryFn: () => api.schedule(id) });
  const s = schedule.data;

  return (
    <ScrollArea label="Rhythm">
      <div className={css.page}>
        {schedule.isPending && <p className={css.note}>Reading…</p>}
        {s && (
          <>
            <p className={css.note}>
              Every time here is {name}'s, in {s.timezone}.
            </p>
            <Checkins s={s} />
            <HouseCheckins catalog={s.checkin_parts ?? []} />
            <FreeTime s={s} />
            {s.rounds && <Rounds rounds={s.rounds} />}
            <Quiet quiet={s.quiet} work={s.work_in_quiet_hours} name={name} />
            <Dates dates={s.dates} />
            <Zone timezone={s.timezone} />
          </>
        )}
      </div>
    </ScrollArea>
  );
}

/**
 * A write and what came of it (client#16): `useAction` on the schedule's
 * keys, so the button is busy while it runs and the schedule is read
 * again after; `after` runs once it has gone through, and so does the
 * `done` a call site gives.
 */
function useWrite<T>(fn: (v: T) => Promise<unknown>, after?: () => void) {
  const { id } = useSubject();
  const action = useAction(timeKey(id));
  const write = (v: T, done?: () => void) =>
    void action.run(() =>
      fn(v).then(() => {
        after?.();
        done?.();
      }),
    );
  return { busy: action.busy, said: action.said, write };
}

function Failed({ said }: { said: Said }) {
  return said?.refused ? <p className={css.note}>That didn't go through: {said.text}</p> : null;
}

/**
 * The house's check-ins (gaia#41, sunna#65, #68): when the whole house
 * checks in, what this resident reports, in your words for her, and the
 * parts her note carries, as her own check-ins' do. The check-ins
 * themselves (label, time) are kept on the house's Time tab.
 */
function HouseCheckins({ catalog }: { catalog: CheckinPart[] }) {
  const { id, name } = useSubject();
  const house = useQuery({ queryKey: timeKey(id, 'house'), queryFn: () => api.houseForResident(id) });
  if (!house.data || house.data.checkins.length === 0) return null;
  return (
    <section className={css.section} aria-label="House check-ins">
      <h2 className={css.headingWitness}>HOUSE CHECK-INS</h2>
      <p className={css.note}>
        On the house's clock ({house.data.zone}). What {name} reports when the whole house checks in:
      </p>
      {house.data.checkins.map((c) => (
        <HousePrompt key={c.key} keyName={c.key} label={c.label} time={c.time} prompt={c.prompt ?? ''} parts={c.parts ?? []} catalog={catalog} />
      ))}
    </section>
  );
}

function HousePrompt({
  keyName,
  label,
  time,
  prompt,
  parts,
  catalog,
}: {
  keyName: string;
  label: string;
  time: string;
  prompt: string;
  parts: string[];
  catalog: CheckinPart[];
}) {
  const { id, name } = useSubject();
  // Your words are a draft (client#31): the form opens again on one; saved or cancelled, it goes.
  const [text, setText, clearText] = useDraft(draftKey(id, 'rhythm', 'house-prompt', keyName), prompt);
  const [editing, setEditing] = useState(text !== prompt);
  const [chosen, setChosen] = useState<string[]>(parts);
  const save = useAction(timeKey(id, 'house'));
  const carries = catalog.filter((p) => parts.includes(p.key)).map((p) => p.label);
  if (prompt) carries.unshift('your words');

  return (
    <div className={css.card}>
      <div className={css.cardHead}>
        <span>{label}</span>
        <span className={css.meta}>{time}</span>
      </div>
      <p className={css.note}>Carries for {name}: {carries.length > 0 ? carries.join(', ') : 'only the house check-in line'}.</p>
      {editing ? (
        <form
          className={css.form}
          aria-label={`${name}'s part in ${label}`}
          onSubmit={(e) => {
            e.preventDefault();
            void save.run(() =>
              api
                .setHousePrompt(
                  id,
                  keyName,
                  text,
                  catalog.map((p) => p.key).filter((k) => chosen.includes(k)),
                )
                .then(() => {
                  clearText();
                  setEditing(false);
                }),
            );
          }}
        >
          <WithCite value={text} onChange={setText}>
            <textarea
              className={css.text}
              rows={3}
              maxLength={4000}
              value={text}
              onChange={(e) => setText(e.target.value)}
              aria-label={`What ${name} reports`}
              placeholder={`What ${name} reports: her part of the work, in your words`}
            />
          </WithCite>
          <fieldset className={css.fieldset}>
            <legend className={css.meta}>PARTS, READ FOR {name.toUpperCase()} WHEN IT FIRES</legend>
            {catalog.map((p) => (
              <label key={p.key} className={css.check}>
                <input type="checkbox" checked={chosen.includes(p.key)} onChange={() => setChosen((x) => (x.includes(p.key) ? x.filter((k) => k !== p.key) : [...x, p.key]))} />
                <span>
                  {p.label}
                  <span className={css.note}> — {p.about}</span>
                </span>
              </label>
            ))}
          </fieldset>
          <div className={css.addRow}>
            <button type="submit" className={css.addButton} disabled={save.busy}>
              Save
            </button>
            <button
              type="button"
              className={css.quiet}
              onClick={() => {
                clearText();
                setEditing(false);
              }}
            >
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
        </div>
      )}
    </div>
  );
}

function Checkins({ s }: { s: ScheduleToday }) {
  const { id } = useSubject();
  const [label, setLabel] = useState('');
  const [time, setTime] = useState('');
  const add = useWrite(() => api.addCheckin(id, label.trim(), time));
  const fired = new Map(s.firings.map((f) => [f.key, f.outcome]));
  return (
    <section className={css.section} aria-label="Check-ins">
      <h2 className={css.headingWitness}>CHECK-INS</h2>
      <p className={css.note}>{s.next ? `Next: ${s.next.label} at ${s.next.time}${s.next.tomorrow ? ' tomorrow' : ''}.` : 'None set.'}</p>
      {s.checkins.map((c) => (
        <Checkin key={c.key} c={c} today={fired.get(c.key) ?? null} catalog={s.checkin_parts ?? []} />
      ))}
      <form
        className={css.addRow}
        aria-label="Add a check-in"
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
        <button type="submit" className={css.addButton} disabled={!label.trim() || !isTime(time) || add.busy}>
          Add a check-in
        </button>
      </form>
      <Failed said={add.said} />
    </section>
  );
}

function Checkin({ c, today, catalog }: { c: ScheduleCheckin; today: string | null; catalog: CheckinPart[] }) {
  const { id, name } = useSubject();
  const [prompt, setPrompt, clearPrompt] = useDraft(draftKey(id, 'rhythm', 'checkin', c.key), c.prompt ?? '');
  const [editing, setEditing] = useState(prompt !== (c.prompt ?? ''));
  const [confirming, setConfirming] = useState(false);
  const [label, setLabel] = useState(c.label);
  const [time, setTime] = useState(c.time);
  const [parts, setParts] = useState<string[]>(c.parts ?? ['dates']);
  const save = useWrite(
    () =>
      api.changeCheckin(id, c.key, label.trim(), time, {
        parts: catalog.map((p) => p.key).filter((k) => parts.includes(k)),
        prompt,
      }),
  );
  const remove = useWrite(() => api.deleteCheckin(id, c.key));
  const carries = catalog.filter((p) => (c.parts ?? ['dates']).includes(p.key)).map((p) => p.label);
  if (c.prompt) carries.unshift('your words');

  return (
    <div className={css.card}>
      <div className={css.cardHead}>
        <span>
          {c.label}
          <span className={css.meta}> · {today ? `TODAY: ${today.toUpperCase()}` : c.last_day ? `LAST ${(c.last_outcome ?? '').toUpperCase()} ${c.last_day}` : 'NOT RUN YET'}</span>
        </span>
        <span className={css.meta}>{c.time}</span>
      </div>
      <p className={css.note}>Carries: {carries.length > 0 ? carries.join(', ') : 'only the check-in line'}.</p>
      {editing ? (
        <form
          className={css.form}
          aria-label={`Change ${c.label}`}
          onSubmit={(e) => {
            e.preventDefault();
            save.write(undefined, () => {
              clearPrompt();
              setEditing(false);
            });
          }}
        >
          <div className={css.addRow}>
            <input className={css.time} value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} aria-label="Label" />
            <input type="time" className={css.time} value={time} onChange={(e) => setTime(e.target.value)} aria-label="Time" />
          </div>
          <WithCite value={prompt} onChange={setPrompt}>
            <textarea
              className={css.text}
              rows={3}
              maxLength={4000}
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              placeholder={`Anything you want ${name} to start from at this check-in`}
              aria-label="Your words"
            />
          </WithCite>
          <fieldset className={css.fieldset}>
            <legend className={css.meta}>PARTS, READ WHEN IT FIRES</legend>
            {catalog.map((p) => (
              <label key={p.key} className={css.check}>
                <input type="checkbox" checked={parts.includes(p.key)} onChange={() => setParts((x) => (x.includes(p.key) ? x.filter((k) => k !== p.key) : [...x, p.key]))} />
                <span>
                  {p.label}
                  <span className={css.note}> — {p.about}</span>
                </span>
              </label>
            ))}
          </fieldset>
          <div className={css.addRow}>
            <button type="submit" className={css.addButton} disabled={!label.trim() || !isTime(time) || save.busy}>
              Save
            </button>
            <button
              type="button"
              className={css.quiet}
              onClick={() => {
                clearPrompt();
                setEditing(false);
              }}
            >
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
          {/* A removal confirms once, in place: the button becomes its consequence (screens/schedule.md). */}
          <button type="button" className={css.quiet} disabled={remove.busy} onClick={() => (confirming ? remove.write(undefined) : setConfirming(true))} onBlur={() => setConfirming(false)}>
            {confirming ? `Delete ${c.label}` : 'Delete'}
          </button>
        </div>
      )}
      <Failed said={remove.said} />
    </div>
  );
}

function ExpandedForSlot({ names, by, resident }: { names?: string[]; by?: string | null; resident: string }) {
  const author = by === 'witness' ? 'you' : by === 'resident' ? resident : null;
  const label = surfaceAdditionLabel(names, author);
  return label ? <span className={css.note}> · {label}</span> : null;
}

function FreeTime({ s }: { s: ScheduleToday }) {
  const { id, name } = useSubject();
  const times = s.free_times.map((f) => f.time);
  const set = useWrite(({ next, additions }: { next: string[]; additions?: Record<string, string[]> }) =>
    additions ? api.setFreeTime(id, next, additions) : api.setFreeTime(id, next),
  );
  const once = useWrite(({ time, day, additions }: { time: string; day: string | null; additions?: string[] }) =>
    additions ? api.addFreeTimeOnce(id, time, day, additions) : api.addFreeTimeOnce(id, time, day),
  );
  const [adding, setAdding] = useState('');
  const [onceTime, setOnceTime] = useState('');
  const [onceDay, setOnceDay] = useState('');
  const [dailyFamilies, setDailyFamilies] = useState('');
  const [onceFamilies, setOnceFamilies] = useState('');
  return (
    <section className={css.section} aria-label="Free time">
      <h2 className={css.headingHers}>FREE TIME · HERS</h2>
      {s.free_times.map((f) => (
        <label key={f.time} className={css.rowHers}>
          <span>
            Daily
            <span className={css.meta}> · {slotWords(f.today, f.due, s.now)}</span>
            <ExpandedForSlot names={f.surface_additions} by={f.surface_additions_by} resident={name} />
          </span>
          <input
            type="time"
            className={css.time}
            defaultValue={f.time}
            aria-label={`Move the ${f.time} slot`}
            onBlur={(e) => isTime(e.target.value) && e.target.value !== f.time && !times.includes(e.target.value) && set.write({ next: moveSlot(times, f.time, e.target.value) })}
          />
        </label>
      ))}
      {times.length < SLOTS ? (
        <div className={css.addRow}>
          <input type="time" className={css.time} value={adding} onChange={(e) => setAdding(e.target.value)} aria-label="A new daily free-time slot" />
          <input
            className={css.time}
            value={dailyFamilies}
            onChange={(e) => setDailyFamilies(e.target.value)}
            aria-label="Families or selections for the new daily slot"
            placeholder="Families or selections, comma-separated"
          />
          <button
            type="button"
            className={css.addButton}
            disabled={!canAddSlot(times, adding) || set.busy}
            onClick={() => {
              const names = surfaceAdditionNames(dailyFamilies);
              set.write({ next: [...times, adding], additions: names.length ? { [adding]: names } : undefined }, () => {
                setAdding('');
                setDailyFamilies('');
              });
            }}
          >
            Add a slot
          </button>
        </div>
      ) : (
        <p className={css.note}>Four slots a day is the most there can be.</p>
      )}
      <Failed said={set.said} />
      <p className={css.note}>Slots move; they never disappear. Only {name} can take one away.</p>
      <h2 className={css.headingHers}>ONCE</h2>
      {(s.free_time_once ?? []).length === 0 && <p className={css.note}>None ahead.</p>}
      {(s.free_time_once ?? []).map((o) => (
        <div key={`${o.day}-${o.time}`} className={css.rowHers}>
          <span>
            Once
            <span className={css.meta}> · ADDED BY {o.added_by === 'witness' ? 'YOU' : name.toUpperCase()}</span>
            <ExpandedForSlot names={o.surface_additions} by={o.added_by} resident={name} />
          </span>
          <span className={css.meta}>
            {o.day} {o.time}
          </span>
        </div>
      ))}
      <div className={css.addRow}>
        <input type="time" className={css.time} value={onceTime} onChange={(e) => setOnceTime(e.target.value)} aria-label="One-off free time at" />
        <input type="date" className={css.time} value={onceDay} onChange={(e) => setOnceDay(e.target.value)} aria-label="On (empty is today)" />
        <input
          className={css.time}
          value={onceFamilies}
          onChange={(e) => setOnceFamilies(e.target.value)}
          aria-label="Families or selections for one-off free time"
          placeholder="Families or selections, comma-separated"
        />
        <button
          type="button"
          className={css.addButton}
          disabled={!isTime(onceTime) || once.busy}
          onClick={() => {
            const names = surfaceAdditionNames(onceFamilies);
            once.write({ time: onceTime, day: onceDay || null, additions: names.length ? names : undefined }, () => {
              setOnceTime('');
              setOnceDay('');
              setOnceFamilies('');
            });
          }}
        >
          Add once
        </button>
      </div>
      <Failed said={once.said} />
      <Missed />
    </section>
  );
}

/** The slots missed in her last seven days (sunna/free_time#3), hidden when there are none. */
function Missed() {
  const { id } = useSubject();
  const missed = useQuery({ queryKey: timeKey(id, 'free-time-missed'), queryFn: () => api.freeTimeMissed(id) });
  const rows = missed.data ?? [];
  if (rows.length === 0) return null;
  return (
    <>
      <h2 className={css.headingHers}>MISSED</h2>
      {rows.map((m) => (
        <div key={`${m.day}-${m.slot}`} className={css.rowHers}>
          <span className={css.meta}>{missedWords(m)}</span>
        </div>
      ))}
    </>
  );
}

function Rounds({ rounds }: { rounds: NonNullable<ScheduleToday['rounds']> }) {
  const { id, name } = useSubject();
  const [every, setEvery] = useState(String(rounds.every_hours));
  const [waking, setWaking] = useState(rounds.waking ?? '');
  const set = useWrite(({ e, w }: { e: number | null; w: string | null }) => api.setRounds(id, e, w));
  const on = rounds.every_hours > 0;
  const windowOk = rounds.waking_from_quiet || waking.trim() === '' || isWindow(waking.trim());
  return (
    <section className={css.section} aria-label="Rounds">
      <h2 className={css.heading}>ROUNDS</h2>
      <p className={css.note}>
        {on
          ? `${name} has a round every ${rounds.every_hours} hours${rounds.every_default ? ' (the default)' : ''}, at a time drawn at random ${
              rounds.waking_from_quiet ? 'outside quiet hours' : `between ${rounds.waking?.replace('-', ' and ')}`
            }: ${rounds.today} today.`
          : `Off: ${name} has no rounds.`}{' '}
        {rounds.last_at ? `The last started ${new Date(rounds.last_at).toLocaleString()}.` : 'None has started yet.'} What happens in a round stays hers.
      </p>
      <form
        className={css.addRow}
        aria-label="Set rounds"
        onSubmit={(e) => {
          e.preventDefault();
          set.write({ e: Number(every), w: rounds.waking_from_quiet ? null : waking.trim() || null });
        }}
      >
        <input className={css.time} inputMode="numeric" value={every} onChange={(e) => setEvery(e.target.value)} aria-label="Every (hours, 0 is off)" size={4} />
        {!rounds.waking_from_quiet && <input className={css.time} value={waking} onChange={(e) => setWaking(e.target.value)} placeholder="08:00-22:00" aria-label="Between (HH:MM-HH:MM)" />}
        <button type="submit" className={css.addButton} disabled={!isHours(every) || !windowOk || set.busy}>
          Set rounds
        </button>
        {!(rounds.every_default && rounds.waking_default) && (
          <button type="button" className={css.quiet} onClick={() => set.write({ e: null, w: null })}>
            Back to the default
          </button>
        )}
      </form>
      <Failed said={set.said} />
    </section>
  );
}

function Quiet({ quiet, work, name }: { quiet: ScheduleToday['quiet']; work: ScheduleToday['work_in_quiet_hours']; name: string }) {
  const { id } = useSubject();
  const [from, setFrom] = useState(quiet?.from ?? '');
  const [to, setTo] = useState(quiet?.to ?? '');
  const set = useWrite(({ f, t }: { f: string | null; t: string | null }) => api.setQuietHours(id, f, t));
  const setWork = useWrite((setting: 'on' | 'held') => api.setWorkInQuietHours(id, setting));
  return (
    <section className={css.section} aria-label="Quiet hours">
      <h2 className={css.heading}>QUIET HOURS</h2>
      <p className={css.note}>{quiet ? `${quiet.from} to ${quiet.to}: check-ins wait until they end. Free time doesn't.` : 'None: a check-in fires at its time.'}</p>
      {/* Work in quiet hours (sunna#173): the witness's alone, in the words her line's read uses; shown with no quiet hours too. */}
      <div className={css.addRow} role="group" aria-label="Work in quiet hours">
        <span className={css.note}>{workInQuietWords(name, work, quiet !== null)}</span>
        <button type="button" className={work === 'on' ? css.addButton : css.quiet} aria-pressed={work === 'on'} disabled={setWork.busy || work === 'on'} onClick={() => setWork.write('on')}>
          On
        </button>
        <button type="button" className={work === 'held' ? css.addButton : css.quiet} aria-pressed={work === 'held'} disabled={setWork.busy || work === 'held'} onClick={() => setWork.write('held')}>
          Held
        </button>
      </div>
      <Failed said={setWork.said} />
      <form
        className={css.addRow}
        aria-label="Set quiet hours"
        onSubmit={(e) => {
          e.preventDefault();
          set.write({ f: from, t: to });
        }}
      >
        <input type="time" className={css.time} value={from} onChange={(e) => setFrom(e.target.value)} aria-label="From" />
        <input type="time" className={css.time} value={to} onChange={(e) => setTo(e.target.value)} aria-label="To" />
        <button type="submit" className={css.addButton} disabled={!isTime(from) || !isTime(to) || set.busy}>
          Set quiet hours
        </button>
        {quiet && (
          <button type="button" className={css.quiet} onClick={() => set.write({ f: null, t: null })}>
            Clear
          </button>
        )}
      </form>
      <Failed said={set.said} />
    </section>
  );
}

function Zone({ timezone }: { timezone: string }) {
  const { id } = useSubject();
  const device = deviceZone();
  const [chosen, setChosen] = useState(timezone);
  const set = useWrite((tz: string) => api.setTimezone(id, tz));
  return (
    <section className={css.section} aria-label="Time zone">
      <h2 className={css.heading}>TIME ZONE</h2>
      <p className={css.note}>
        {timezone}
        {device && device !== timezone ? `. This device is in ${device}.` : '.'}
      </p>
      <div className={css.addRow}>
        <select className={css.time} value={chosen} onChange={(e) => setChosen(e.target.value)} aria-label="Zone">
          {allZones(timezone, device).map((z) => (
            <option key={z} value={z}>
              {z}
            </option>
          ))}
        </select>
        <button type="button" className={css.addButton} disabled={chosen === timezone || set.busy} onClick={() => set.write(chosen)}>
          Set the zone
        </button>
        {device && device !== timezone && (
          <button type="button" className={css.quiet} onClick={() => set.write(device)}>
            Use {device}
          </button>
        )}
      </div>
      <Failed said={set.said} />
    </section>
  );
}

const KINDS = [
  { kind: 'deadline', label: 'A deadline' },
  { kind: 'anniversary', label: 'An anniversary' },
  { kind: 'window', label: 'A window' },
  { kind: 'recurring', label: 'Every year' },
];

const countdown = (n: number) => (n === 0 ? 'today' : n === 1 ? 'tomorrow' : n > 1 ? `in ${n} days` : n === -1 ? 'yesterday' : `${-n} days ago`);
// The instant as the day it falls on, in the browser's own date input form.
const dayOf = (iso: string) => iso.slice(0, 10);

/**
 * Important dates (spec §6.7): what she counts down to with you and keeps
 * in mind on the day; a check-in's "dates" part carries them. A date is a
 * day; it is stored as noon on it, so no zone moves it across midnight.
 */
function Dates({ dates }: { dates: ScheduleToday['dates'] }) {
  const { id, name } = useSubject();
  const [title, setTitle] = useState('');
  const [on, setOn] = useState('');
  const [kind, setKind] = useState('deadline');
  const add = useWrite(
    () => api.addDate(id, { title: title.trim(), on: `${on}T12:00:00Z`, kind }),
    () => (setTitle(''), setOn('')),
  );
  const sorted = [...dates].sort((a, b) => a.days_to - b.days_to);
  return (
    <section className={css.section} aria-label="Important dates">
      <h2 className={css.headingWitness}>IMPORTANT DATES</h2>
      {sorted.length === 0 && <p className={css.note}>None yet. A deadline, an anniversary, a window: what {name} should count down to with you.</p>}
      {sorted.map((d) => (
        <DateRow key={d.number} d={d} />
      ))}
      <div className={css.addRow}>
        <input id="date-title" className={css.time} style={{ flex: '1 1 160px' }} value={title} onChange={(e) => setTitle(e.target.value)} placeholder="What it is" aria-label="What it is" />
        <input id="date-on" className={css.time} type="date" value={on} onChange={(e) => setOn(e.target.value)} aria-label="The day" />
        <select id="date-kind" className={css.time} value={kind} onChange={(e) => setKind(e.target.value)} aria-label="Kind">
          {KINDS.map((k) => (
            <option key={k.kind} value={k.kind}>
              {k.label}
            </option>
          ))}
        </select>
        <button type="button" className={css.addButton} disabled={!title.trim() || !on || add.busy} onClick={() => add.write(undefined)}>
          Add the date
        </button>
      </div>
      <Failed said={add.said} />
    </section>
  );
}

function DateRow({ d }: { d: ScheduleToday['dates'][number] }) {
  const { id } = useSubject();
  const [editing, setEditing] = useState(false);
  const [title, setTitle] = useState(d.title);
  const [on, setOn] = useState(dayOf(d.on));
  const [kind, setKind] = useState(d.kind);
  const [confirming, setConfirming] = useState(false);
  const change = useWrite(() => api.changeDate(id, d.number, { title: title.trim(), on: `${on}T12:00:00Z`, kind }), () => setEditing(false));
  const remove = useWrite(() => api.removeDate(id, d.number));
  const label = KINDS.find((k) => k.kind === d.kind)?.label ?? d.kind;
  return (
    <div className={css.row} style={{ flexWrap: 'wrap', gap: 8 }}>
      {editing ? (
        <span className={css.addRow} style={{ flexBasis: '100%' }}>
          <input className={css.time} style={{ flex: '1 1 160px' }} value={title} onChange={(e) => setTitle(e.target.value)} aria-label="What it is" />
          <input className={css.time} type="date" value={on} onChange={(e) => setOn(e.target.value)} aria-label="The day" />
          <select className={css.time} value={kind} onChange={(e) => setKind(e.target.value)} aria-label="Kind">
            {KINDS.map((k) => (
              <option key={k.kind} value={k.kind}>
                {k.label}
              </option>
            ))}
          </select>
          <button type="button" className={css.addButton} disabled={!title.trim() || !on || change.busy} onClick={() => change.write(undefined)}>
            Save
          </button>
          <button type="button" className={css.quiet} onClick={() => setEditing(false)}>
            Cancel
          </button>
        </span>
      ) : (
        <>
          <span>
            {d.title}
            <span className={css.note}> · {label}</span>
          </span>
          <span className={css.meta}>
            {new Date(d.on).toLocaleDateString([], { month: 'short', day: 'numeric', year: 'numeric' })} · {countdown(d.days_to)}
          </span>
          <span className={css.addRow} style={{ flexBasis: '100%' }}>
            <button type="button" className={css.quiet} onClick={() => setEditing(true)}>
              Change
            </button>
            <button type="button" className={css.quiet} onClick={() => (confirming ? remove.write(undefined) : setConfirming(true))} onBlur={() => setConfirming(false)}>
              {confirming ? 'Remove it' : 'Remove'}
            </button>
          </span>
        </>
      )}
      <CopyCitation kind="date" target={d.number} />
      <Failed said={change.said ?? remove.said} />
    </div>
  );
}
