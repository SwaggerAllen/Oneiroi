import type { Preparation, Readers, Room, RoomPost, Succession, SuccessionArchive, SuccessionProgress, SuccessionStep } from '../../api/types';

/** A succession just opened, before the server's progress is added. */
const opened: Omit<Succession, 'progress'> = {
  episode: 1,
  state: 'open',
  dry_run: false,
  proposed_by: 'witness:a1',
  proposed_note: 'When you want it',
  proposed_at: '2026-11-22T09:00:00Z',
  opened_note: 'Yes',
  opened_at: '2026-11-23T09:00:00Z',
  forked: false,
  fork_sequence: null,
  forked_at: '2026-11-23T09:01:00Z',
  fork_failure: null,
  cutover_failure: null,
  backup_url: null,
  backup_visibility: null,
  backup_push: null,
  audience: { name: 'household:strut', set: false, note: null, at: null },
  ended_note: null,
  ended_at: null,
  baseline_model: null,
  screening_started_at: null,
  framework_version: null,
  screening_finished_at: null,
  runs_answered: null,
  runs_failed: null,
  revealed_at: null,
  judging_closed_at: null,
  round: null,
  deliberation_opened_at: null,
  close_at: null,
  deliberation_closed_at: null,
  deliberation_reason: null,
  recommendation_model: null,
  recommendation_basis: null,
  recommendation_withheld: null,
  attempt: null,
  nominee: null,
  nominated_at: null,
  nominee_joined_at: null,
  encounter_ended_at: null,
  encounter_ended_how: null,
  farewell_opened_at: null,
  farewell_ends_at: null,
  farewell_cadence: null,
  farewell_includes: null,
  final_asked_at: null,
  final: null,
  final_at: null,
  stopped_stage: null,
  next_choice: null,
  next_note: null,
  reading_failed: null,
};

// The overview's thirteen rows as the server sends them (slice 6). The
// server owns the step table; these fixtures only stand in for its
// answer, so the screens' tests read what it would send for each state.
const ROWS: Omit<SuccessionStep, 'n' | 'kind'>[] = [
  { key: 'fork', name: 'Opened · the fork', page: null },
  { key: 'panel', name: 'The judges', page: 'judges' },
  { key: 'pool', name: 'The pool', page: 'pool' },
  { key: 'questions', name: 'The questions', page: 'questions' },
  { key: 'c0', name: 'C0', page: 'c0' },
  { key: 'screening', name: 'Screening', page: null },
  { key: 'judging', name: 'Judging', page: 'judge' },
  { key: 'results', name: 'Results · ready', page: 'results' },
  { key: 'room', name: 'Deliberation', page: 'deliberation' },
  { key: 'deciding', name: 'Her evidence · her nomination', page: 'evidence' },
  { key: 'encounter', name: 'Encounter and consents', page: 'encounter' },
  { key: 'farewell', name: 'Farewell · the final gate', page: 'farewell' },
  { key: 'outcome', name: 'Outcome', page: 'outcome' },
];

const ENDS = ['rolled_forward', 'rehearsed', 'stopped', 'declined', 'withdrawn'];

/** The steps in hand, as [first, last]: what the server reads off the state. */
function inHand(s: Omit<Succession, 'progress'>): [number, number] {
  switch (s.state) {
    case 'proposed':
      return [0, 0];
    case 'open':
      return s.forked ? [1, 4] : [0, 4];
    case 'forked':
      return [1, 4];
    case 'screening':
      return [5, 5];
    case 'judging':
      return s.revealed_at ? [7, 7] : [6, 6];
    case 'deliberating':
      return [8, 8];
    case 'deciding':
      return [9, 9];
    case 'nominated':
    case 'encounter':
    case 'consenting':
      return [10, 10];
    case 'farewell':
      return [11, 11];
    default:
      return [12, 12];
  }
}

/** The last step an ended succession reached, from what it recorded. */
function reached(s: Omit<Succession, 'progress'>): number {
  if (s.state === 'rolled_forward' || s.state === 'rehearsed') return 11;
  if (s.farewell_opened_at) return 11;
  if (s.nominee_joined_at) return 10;
  if (s.nominated_at) return 9;
  if (s.deliberation_opened_at) return 8;
  if (s.revealed_at) return 7;
  if (s.screening_finished_at) return 6;
  if (s.screening_started_at) return 5;
  if (s.forked_at) return 4;
  return -1;
}

function words(s: Omit<Succession, 'progress'>, name: string, p?: Preparation): string {
  const c = p?.screening;
  switch (s.state) {
    case 'proposed':
      return `proposed · waiting on ${name}'s answer`;
    case 'open':
      return s.forked ? 'open · preparing' : !s.forked_at && !s.backup_url ? 'open · the fork waits on the backup repository' : 'open · the fork is being made';
    case 'forked':
      return 'preparing · the pool, the questions, C0, the judges';
    case 'screening':
      return c
        ? `screening · ${c.runs_answered + c.runs_failed} of ${c.runs} runs answered${c.runs_failed ? `, ${c.runs_failed} failed` : ''} · her baseline ${c.baseline_answered} of ${c.baseline}`
        : 'screening';
    case 'judging':
      return s.revealed_at ? 'judging · results revealed' : 'judging · blind';
    case 'deliberating':
      return `deliberating · round ${s.round ?? 1}`;
    case 'deciding':
      return `${name} is reading the evidence`;
    case 'nominated':
      return `${name} nominated ${s.nominee ?? 'a candidate'}`;
    case 'encounter':
      return 'the encounter';
    case 'consenting':
      return 'consents';
    case 'farewell':
      return 'her farewell is open';
    case 'awaiting_next':
      return `a no · waiting on ${name} to say what next`;
    case 'rolling':
      return s.cutover_failure ? 'the cutover did not run' : 'rolling forward';
    case 'rehearsed':
      return 'rehearsed · a dry run, nothing replaced';
    default:
      return s.state.replace('_', ' ');
  }
}

/** What the server sends as `progress` for a succession of Lily's (or `name`'s). */
export function progressFor(s: Omit<Succession, 'progress'>, p?: Preparation, name = 'Lily'): SuccessionProgress {
  const ended = ENDS.includes(s.state);
  const last = ended ? reached(s) : 0;
  const [first, upTo] = inHand(s);
  const steps = ROWS.map((row, n): SuccessionStep => ({
    n,
    ...row,
    kind: ended ? (n === 12 || n <= last ? 'done' : 'stopped') : n < first ? 'done' : n <= upTo ? 'now' : 'waits',
  }));
  return { steps, words: words(s, name, p) };
}

/** A succession just opened, for the tests: every field present, most still null. */
export const base: Succession = { ...opened, progress: progressFor(opened) };

/**
 * A fixture made by spreading `base` carries base's progress; this gives
 * it the progress the server would send for its own state. One given its
 * own `progress` keeps it.
 */
export function withProgress<T extends Succession | null | undefined>(s: T, p?: Preparation): T {
  if (!s || s.progress !== base.progress) return s;
  return { ...s, progress: progressFor(s, p) };
}

/** A room post as the server sends it (janus#121): every correction field present, null unless it is a correction. */
export const post = (p: Pick<RoomPost, 'number' | 'round' | 'party' | 'act' | 'text' | 'at'> & Partial<RoomPost>): RoomPost => ({
  post: null,
  draft: null,
  question: null,
  letter: null,
  run: null,
  claim: null,
  evidence: null,
  consequence: null,
  corrected_by: [],
  ...p,
});

/** Who reads a place (janus#120), as the server always sends it with the room and a thread. */
export const readersOf = (place: string): Readers => ({ place, where: place, readers: [], words: 'read by: you', who: 'you' });

/** A room with nothing in it yet: a fixture spreads it and says what it has. */
export const emptyRoom: Room = {
  round: 1,
  opened_at: null,
  close_at: null,
  turn: null,
  posts: [],
  turns_ended: [],
  drafts: [],
  channel: [],
  judgments: [],
  aggregates: [],
  tag_set: [],
  readers: readersOf('deliberation'),
  channel_readers: readersOf('channel'),
};

/** An archive with nothing in it: a fixture spreads it and says what it has. */
export const emptyArchive: SuccessionArchive = { judgments: [], tag_set: [], baseline_tags: [], room: [], drafts: [] };
