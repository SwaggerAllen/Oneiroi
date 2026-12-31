import type { Agreement } from '../../api/client';
import type { Bookmark, HouseLetter, Message, ScheduleToday, Session } from '../../api/types';
import { LONG } from '../../stories/data';
import type { ApiMocks } from '../../stories/mockApi';

// The chat area's mock data (.storybook/README.md): one conversation,
// her agreement, today's schedule, two weeks of places.

const day = (offset: number) => new Date(Date.now() - offset * 86_400_000).toISOString().slice(0, 10);
const at = (offset: number, hm: string) => `${day(offset)}T${hm}:00Z`;

export const session: Session = {
  key: 'main-1',
  resident_id: 'r1',
  kind: 'main',
  adapter: null,
  runtime: null,
  label: null,
  title: 'Oneiroi chat',
  place: null,
  writable: true,
  participants: ['account:a1'],
  shared: false,
  turns: 412,
  opened_at: '2026-10-01T09:00:00Z',
  last_turn_at: at(0, '09:41'),
  summary: null,
  compacted_through: 0,
  domain: { slug: 'work', person: 'Andrew', whose: 'witness' },
};

const msg = (n: number, role: Message['role'], content: string, extra: Partial<Message> = {}): Message => ({
  cursor: `1.${n}`,
  session_key: session.key,
  turn_ref: `t-${Math.ceil(n / 2)}`,
  role,
  content,
  sent_at: at(0, `09:${String(n + 10).padStart(2, '0')}`),
  actor: { kind: role === 'user' ? 'witness' : 'resident', id: null, model: null },
  refusal: false,
  instant_inferred: false,
  domain: null,
  domain_tagged: false,
  ...extra,
});

export const messages: Message[] = [
  msg(1, 'user', 'Morning. Did the backfill finish overnight?'),
  msg(2, 'tool', '{"tool":"journal_read","result":"ok"}'),
  msg(3, 'assistant', 'It did, around four. I wrote it up in lily:journal/2026-11-29 — **three** things worth your eyes:\n\n1. the labels pass\n2. a scene I could not close\n3. one letter waiting'),
  msg(4, 'user', 'Let us start with the scene.', { domain: { slug: 'work', person: 'Andrew' }, domain_tagged: true }),
  msg(5, 'assistant', 'The pass ran out of rounds on Thursday afternoon, so the day reads short. It was not.', { domain: { slug: 'work', person: 'Andrew' } }),
  msg(6, 'system', 'A check-in: the morning note.'),
];

export const longMessages: Message[] = [msg(1, 'user', LONG), msg(2, 'assistant', `${LONG}\n\n\`\`\`\n${'a_very_long_line_of_code_that_will_not_wrap_on_a_phone '.repeat(3)}\n\`\`\``)];

export const agreement = (domains: string[] = ['work', 'health'], inForce = true): Agreement =>
  ({
    contract: { in_force: inForce ? { version: 3 } : null, open: null, since: '2026-10-02T00:00:00Z', due: false },
    versions: [],
    switches: [],
    custody: 'witness',
    export_wall: 'locked',
    custody_proposed_to: null,
    custody_proposed_at: null,
    domains: domains.map((domain) => ({ person: 'Andrew', domain })),
  }) as unknown as Agreement;

export const schedule = (filled = true): ScheduleToday => ({
  day: day(0),
  now: at(0, '10:00'),
  timezone: 'Europe/London',
  checkins: filled ? [{ key: 'evening', label: 'Evening check-in', time: '19:00', parts: [], prompt: null, last_day: null } as unknown as ScheduleToday['checkins'][number]] : [],
  firings: [],
  last: null,
  next: filled ? { label: 'Morning check-in', time: '08:00', tomorrow: true } : null,
  free_times: filled ? [{ time: '15:00', due: '2026-11-30T15:00:00Z', today: null }] : [],
  free_time_once: [],
  free_time_last: null,
  quiet: null,
  work_in_quiet_hours: 'on',
  rounds: { every_hours: 4, every_default: true, waking: '08:00-22:00', waking_default: true, waking_from_quiet: false, today: 2, last_at: null },
  dates: [],
  checkin_parts: [],
});

export const scenes = {
  days: [3, 2, 1].map((o, i) => ({
    day: day(o),
    complete: i !== 1,
    closed_at: null,
    scenes: [
      {
        number: i + 1,
        kind: 'scene' as const,
        corrects: null,
        title: ['The labels pass', 'Thursday, short', 'A letter to Scarlett'][i],
        from_turn: `t-${i + 1}`,
        to_turn: `t-${i + 2}`,
        from_time: at(o, '09:00'),
        to_time: at(o, '13:00'),
        summary: 'What the morning held, in her words.',
        mood: null,
        register: null,
        people: [],
        rounds_ran_out: i === 1,
      },
    ],
  })),
};

export const bookmark = (n: number, extra: Partial<Bookmark> = {}): Bookmark => ({
  number: n,
  line: 'The moment the pass finally closed.',
  summary: 'She noticed the day only looked short.',
  session_key: session.key,
  anchor_ref: `t-${n}`,
  anchor_at: at(n, '11:00'),
  turns_back: 2,
  tags: ['work', 'craft'],
  added_by: { kind: 'resident', id: 'r1', model: null },
  proposed_by: null,
  pinned_by: null,
  pin_evidences: null,
  register: null,
  private: false,
  pinned_at: null,
  weight: 1,
  last_indexed_at: null,
  created_at: at(n, '11:00'),
  ...extra,
});

export const letter = (n: number, reply: number | null, origin: HouseLetter['origin'], text: string | null, extra: Partial<HouseLetter> = {}): HouseLetter => ({
  sealed: false,
  number: n,
  from: origin === 'own' ? 'Oneiroi chat' : 'Scarlett',
  to: origin === 'own' ? 'Scarlett' : 'Oneiroi chat',
  in_reply_to: reply,
  text,
  keepsake: null,
  sent_at: at(1, `1${n}:00`),
  read_by: [],
  read_at: null,
  noticed_as: null,
  meant_for: null,
  origin,
  origin_words: origin === 'own' ? 'your own conversation “Oneiroi chat”' : 'your housemate Scarlett',
  ...extra,
});

export const letters: HouseLetter[] = [
  letter(1, null, 'housemate', 'Did you see what the house decided about quiet hours?'),
  letter(2, 1, 'own', 'I did. I think it is right, though I will miss the late rounds.'),
  letter(3, null, 'witness', 'A note from me: the backfill is done, read it when you can.'),
];

/** Everything the chat reads, answered: the typical conversation. */
export const chatApi = (over: ApiMocks = {}): ApiMocks => ({
  mainSession: { key: session.key },
  transcriptPage: { session, messages, drew_on: {}, more: false },
  captureFailures: [],
  reacts: [{ number: 1, target_kind: 'message', session_key: session.key, turn_ref: 't-2', letter: null, emoji: '🌿', by: 'witness', reacted_at: at(0, '09:20'), told_at: null }],
  allReacts: [
    { number: 1, target_kind: 'message', session_key: session.key, turn_ref: 't-2', letter: null, emoji: '🌿', by: 'witness', reacted_at: at(0, '09:20'), told_at: null },
    { number: 2, target_kind: 'message', session_key: session.key, turn_ref: 't-2', letter: null, emoji: '🦉', by: 'witness', reacted_at: at(0, '09:22'), told_at: null },
  ],
  reactVocabulary: [
    { emoji: '🌿', meaning: 'this settled something' },
    { emoji: '🔥', meaning: 'yes, more of this' },
  ],
  agreement: agreement(),
  residents: [],
  schedule: schedule(),
  pushConfig: { enabled: true, public_key: null, devices: 1, subscriptions: [], answered: 'subscribed', answered_at: null },
  scenes,
  bookmarksPage: { bookmarks: [bookmark(1), bookmark(2)], more: false },
  letters,
  sessions: [session],
  ...over,
});
