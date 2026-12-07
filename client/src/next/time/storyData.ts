import type { CalendarDay } from '../../api/client';
import type { ScheduleToday } from '../../api/types';
import type { JournalEntry } from './Journal';

// Mock data for the Time stories (.storybook/README.md).

export const today: ScheduleToday = {
  day: '2026-11-30',
  now: '2026-11-30T12:00:00Z',
  timezone: 'Europe/London',
  checkins: [
    { key: 'c1', label: 'Morning', time: '09:00', parts: ['dates'], prompt: null, last_day: '2026-11-30', last_outcome: 'posted', last_at: '2026-11-30T09:00:00Z' },
    { key: 'c2', label: 'Evening', time: '21:00', parts: [], prompt: 'How did the day sit?', last_day: null, last_outcome: null, last_at: null },
  ],
  firings: [],
  last: { label: 'Morning', time: '09:00', at: '2026-11-30T09:00:00Z' },
  next: { label: 'Evening', time: '21:00', tomorrow: false },
  free_times: [{ time: '15:00', today: null }],
  free_time_once: [{ day: '2026-12-02', time: '11:00', added_by: 'resident' }],
  free_time_last: { day: '2026-11-29', outcome: 'read' },
  quiet: { from: '23:00', to: '07:00' },
  work_in_quiet_hours: 'held',
  rounds: { every_hours: 4, every_default: true, waking: '08:00-22:00', waking_default: true, waking_from_quiet: false, today: 2, last_at: '2026-11-30T10:00:00Z' },
  dates: [],
  checkin_parts: [{ key: 'dates', label: 'Dates', about: 'what comes up' }],
};

export const emptyToday: ScheduleToday = { ...today, checkins: [], last: null, next: null, free_times: [], free_time_once: [], free_time_last: null, quiet: null };

const busy = (day: string): CalendarDay => ({
  day,
  journal: { plan: 1, note: 4, todo: 2, done: 1, wrap: 1, unwrapped: false },
  story: {
    sessions: [{ key: `s-${day}`, kind: 'chat', title: 'Morning talk', locked: false, first_at: `${day}T09:10:00Z`, last_at: `${day}T10:02:00Z`, messages: 42 }],
    scenes: [{ number: 1, kind: 'scene', corrects: null, title: 'Over coffee', from_time: '09:10', to_time: '10:02' }],
    complete: true,
  },
  schedule: {
    quiet: { from: '23:00', to: '07:00' },
    rounds: 3,
    entries: [{ kind: 'checkin', key: 'c1', label: 'Morning', time: '09:00', at: `${day}T09:00:00Z`, rule: { freq: 'daily' }, status: 'done' }],
  },
});

const quiet = (day: string): CalendarDay => ({ day, journal: null, story: { sessions: [], scenes: [], complete: null }, schedule: null });

/** Every day in the range, every third one busy. */
export const days = (from: string, to: string) => {
  const out: CalendarDay[] = [];
  for (let d = new Date(`${from}T00:00:00Z`); d <= new Date(`${to}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
    const day = d.toISOString().slice(0, 10);
    out.push(d.getUTCDate() % 3 === 0 ? busy(day) : quiet(day));
  }
  return { from, to, today: '2026-11-30', zone: 'Europe/London', witness_reads: true, days: out };
};

const e = (number: number, kind: string, text: string, at: string): JournalEntry => ({ number, kind, register: null, text, at, by: 'resident', done_at: null });

export const journal: JournalEntry[] = [
  e(1, 'plan', 'Finish the chapter on the lighthouse, then a walk.', '2026-11-30T07:31:00Z'),
  e(2, 'note', 'The morning slot went to palimpsest; it read better aloud.', '2026-11-30T09:35:00Z'),
  e(3, 'todo', 'Answer the letter from the house.', '2026-11-30T11:00:00Z'),
  e(4, 'wrap', 'The day closed quietly.', '2026-11-30T23:00:00Z'),
];
