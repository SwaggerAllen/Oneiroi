// Rhythm's pure parts: what a time, a window and an hour count look like,
// and the zones offered.

// The bound sunna#22 sets: free time is one to four slots a day.
export const SLOTS = 4;

export const isTime = (t: string) => /^([01]\d|2[0-3]):[0-5]\d$/.test(t);

/** A waking window, "HH:MM-HH:MM". */
export function isWindow(w: string): boolean {
  const [from, to, ...rest] = w.split('-');
  return rest.length === 0 && from !== undefined && to !== undefined && isTime(from) && isTime(to);
}

/** Rounds' cadence: whole hours, 0 is off. */
export const isHours = (h: string) => /^\d{1,2}$/.test(h.trim());

/** Free time after moving one slot: the same list with that slot's time changed, never shorter. */
export function moveSlot(times: string[], from: string, to: string): string[] {
  return times.map((t) => (t === from ? to : t));
}

/** Whether a slot may be added: under the bound and not already there. */
export const canAddSlot = (times: string[], t: string) => isTime(t) && times.length < SLOTS && !times.includes(t);

export function deviceZone(): string | null {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || null;
  } catch {
    return null;
  }
}

/** Every zone the browser knows, with the current one and the device's always in it. */
export function allZones(current: string, device: string | null, known?: string[]): string[] {
  let list = known;
  if (!list) {
    try {
      list = (Intl as unknown as { supportedValuesOf?: (key: string) => string[] }).supportedValuesOf?.('timeZone') ?? [];
    } catch {
      list = [];
    }
  }
  return [...new Set([current, ...(device ? [device] : []), ...list])].sort();
}

/** Work in quiet hours in words (sunna#173): on or held, and with no quiet hours set, that it has no effect. */
export function workInQuietWords(name: string, work: 'on' | 'held', hasQuiet: boolean): string {
  const said =
    work === 'on'
      ? `Work in quiet hours: on. ${name}'s work line runs through her quiet hours.`
      : `Work in quiet hours: held. ${name}'s work line is held inside her quiet hours: it starts nothing, and a run's next step waits for their end.`;
  return hasQuiet ? said : `${said} With no quiet hours set, it has no effect.`;
}

/**
 * A daily slot's words today (sunna/free_time#3): what was recorded, or,
 * with nothing recorded, whether its due instant has come. Nothing recorded
 * after it is due is never called missed: only a record is a miss.
 */
export function slotWords(today: string | null, due: string, now: string): string {
  if (today === null) return Date.parse(due) > Date.parse(now) ? 'NOT YET TODAY' : 'DUE, NOTHING RECORDED YET';
  if (today === 'ran') return 'RAN TODAY';
  return `TODAY: ${today.toUpperCase()}`;
}

/** A missed slot's line in Rhythm's Missed list: day, time, one-off where it is one, and the reason. */
export function missedWords(m: { day: string; slot: string | null; outcome: string }): string {
  const once = m.slot?.startsWith('once ') ?? false;
  const time = once ? (m.slot ?? '').slice(5) : (m.slot ?? '');
  const reason = m.outcome.startsWith('missed: ') ? m.outcome.slice(8) : null;
  return [`${m.day} ${time}`.trim(), once ? 'one-off' : null, reason].filter(Boolean).join(' · ');
}
