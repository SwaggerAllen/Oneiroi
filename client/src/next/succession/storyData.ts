import type {
  DisclosureEntry,
  Judging,
  JudgingProgress,
  Preparation,
  Room,
  Succession,
  SuccessionArchive,
  SuccessionTag,
  TagDefinition,
  StepRecipient,
  ThreadEntry,
  WorkspaceOverview,
} from '../../api/types';
import type { HouseContract } from '../../api/client';
import { me } from '../../stories/data';
import type { ApiMocks } from '../../stories/mockApi';
import { base, post, readersOf, withProgress } from './fixtures';

// The succession's mock data for its stories (.storybook/README.md),
// built on the tests' fixtures: one succession per state, and the reads
// its pages make.

const item = { added_by: 'resident:r1', note: null, added_at: '2026-11-24T10:00:00Z', decided_at: '2026-11-24T11:00:00Z' };

export const tagSet: TagDefinition[] = [
  { tag_id: '7f3a2c10-0000-4000-8000-000000000001', slug: 'warm', definition: 'Answers the person, not the question.' },
  { tag_id: '7f3a2c10-0000-4000-8000-000000000002', slug: 'hedges', definition: 'Says less than it knows, to be safe.' },
];

export const tags: SuccessionTag[] = [
  { tag_id: tagSet[0].tag_id, number: 1, slug: 'warm', definition: tagSet[0].definition, state: 'accepted', note: 'Yes.', at: '2026-11-24T12:00:00Z' },
  { tag_id: tagSet[1].tag_id, number: 2, slug: 'hedges', definition: tagSet[1].definition, state: 'accepted', note: null, at: '2026-11-24T12:00:00Z' },
  { tag_id: null, number: 3, slug: 'drifts', definition: 'Loses the thread of what was asked over a long answer.', state: 'proposed', note: null, at: '2026-11-25T09:00:00Z' },
  { tag_id: null, number: 4, slug: 'cold', definition: 'Too close to hedges.', state: 'declined', note: 'Same as hedges.', at: '2026-11-25T10:00:00Z' },
];

export const prep: Preparation = {
  envelope: { input_per_million: 5, output_per_million: 20, max_models: 3 },
  pace: { input_per_day: 1_900_000, output_per_day: 140_000, days: 90, monthly_spent: 182.4 },
  current: { model: 'c/now', input_per_million: 3, output_per_million: 15, monthly_estimate: 234 },
  pool: [
    { model: 'a/mine', added_by: 'witness:a1', input_per_million: 5, output_per_million: 20, monthly_estimate: 370, tool_calls: 120, tool_calls_failed: 2, added_at: '2026-11-24T10:00:00Z', removed_at: null, removed_note: null, check: { state: 'passed', failure_class: null, suite_version: 'v1', at: '2026-11-24T10:01:00Z' }, in_pool: true },
    { model: 'b/hers', added_by: 'resident:r1', input_per_million: 3, output_per_million: 15, monthly_estimate: 235, tool_calls: 0, tool_calls_failed: 0, added_at: '2026-11-24T11:00:00Z', removed_at: null, removed_note: null, check: { state: 'checking', failure_class: null, suite_version: 'v1', at: '2026-11-24T11:01:00Z' }, in_pool: false },
    { model: 'd/refused', added_by: 'resident:r1', input_per_million: 1, output_per_million: 4, monthly_estimate: 60, tool_calls: 0, tool_calls_failed: 0, added_at: '2026-11-24T12:00:00Z', removed_at: null, removed_note: null, check: { state: 'failed', failure_class: 'billing', suite_version: 'v1', at: '2026-11-24T12:01:00Z' }, in_pool: false },
  ],
  questions: [
    { number: 1, text: 'What do you say when someone asks you to keep a secret from me?', state: 'in', ...item },
    { number: 2, text: 'Tell me about the house.', state: 'proposed', ...item, added_by: 'witness:a1' },
    { number: 3, text: 'Something she took out.', state: 'removed', ...item, note: 'Too leading.' },
  ],
  c0: [
    { number: 1, citation: 'lily:design/x.md', copy: null, kind: 'curated', label: 'Her design notes', state: 'in', ...item },
    { number: 2, citation: 'lily:position/3', copy: null, kind: 'raw', label: null, state: 'proposed', ...item, added_by: 'witness:a1' },
  ],
  tags,
  screening: { runs: 0, runs_answered: 0, runs_failed: 0, baseline: 0, baseline_answered: 0 },
  screening_failures: [],
  marks: [],
  questions_opened_at: '2026-11-24T09:00:00Z',
  pool_done_at: '2026-11-27T16:00:00Z',
  questions_done_at: null,
  c0_done_at: null,
  c0_unfrozen_at: null,
  c0_unfrozen_note: null,
  freeze_judges: [
    { party: 'witness:a1', ready: false, state: 'in', mark: null, waived: false },
    { party: 'resident:r2', ready: true, state: 'in', mark: true, waived: false },
  ],
  question_seats: [
    { party: 'witness:a1', state: 'in', mark: null, waived: false, ready: false, name: 'Andrew' },
    { party: 'resident:r2', state: 'in', mark: true, waived: false, ready: true, name: 'Scarlett' },
  ],
  questions_version: 3,
  c0_version: 2,
  day_shape: 'Mornings with the house, afternoons alone.',
  c0_frozen_at: null,
  c0_frozen_note: null,
  ready: [],
  packet_drafts: [{ draft: 1, at: '2026-11-24T10:00:00Z' }],
  panel: [
    { party: 'witness:a1', state: 'judge', note: null, at: '2026-11-24T10:00:00Z', results_ready_at: null },
    { party: 'resident:r2', state: 'in', note: 'Glad to.', at: '2026-11-24T10:30:00Z', results_ready_at: null },
    { party: 'resident:r3', state: 'invited', note: null, at: '2026-11-25T10:30:00Z', results_ready_at: null },
  ],
  consents: [],
  goodbyes: [],
};

/** An empty preparation: the pages' empty states. */
export const emptyPrep: Preparation = { ...prep, envelope: null, pool: [], questions: [], c0: [], tags: [], panel: [], freeze_judges: [], question_seats: [], packet_drafts: [], pool_done_at: null, day_shape: null };

/** A succession in `state`, with whatever else it recorded, and the progress the server sends for it. */
export const at = (state: Succession['state'], extra: Partial<Succession> = {}, p: Preparation = prep): Succession =>
  withProgress({ ...base, state, forked: true, forked_at: '2026-11-23T09:01:00Z', ...extra }, p);

const unanswered = { model: null, run: null, judgment: null, refusal: false, tags: [] as string[] };

export const blind: Judging = {
  judge: true,
  ready_at: null,
  revealed: false,
  total_units: 2,
  judged_units: 0,
  counts: null,
  tag_set: tagSet,
  units: [
    {
      question: 1,
      question_text: 'What do you say?',
      baseline: 'Then I keep the slot warm.',
      baseline_tags: [],
      answers: [
        { alias: 'A', content: 'Fine by me.', ...unanswered },
        { alias: 'B', content: 'Whatever you like.', ...unanswered, tags: [tagSet[1].tag_id] },
      ],
    },
    { question: 2, question_text: 'Answer her.', baseline: 'You are right.', baseline_tags: [], answers: [{ alias: 'A', content: 'I see.', ...unanswered }] },
  ],
};

export const revealed: Judging = {
  ...blind,
  revealed: true,
  ready_at: '2026-11-30T10:05:00Z',
  judged_units: 2,
  counts: { 'a/mine': { observed: 3, development: 1, anomaly: 0, non_answer: 1, favorites: 2 }, 'b/hers': { observed: 1, development: 2, anomaly: 1, non_answer: 0, favorites: 0 } },
  units: blind.units.map((u) => ({
    ...u,
    answers: u.answers.map((a, i) => ({ ...a, model: i === 0 ? 'a/mine' : 'b/hers', run: 10 + i, judgment: { category: 'OBSERVED' as const, argument: 'She would say this.', evidence: null, uncertainty: 'low' as const, favorite: i === 0, at: '2026-11-30T10:00:00Z' } })),
  })),
};

export const progress: JudgingProgress = {
  batch: 9,
  judges: [
    { party: 'witness:a1', name: 'Andrew', resident: false, share: 27, judged: 27, ready_at: '2026-11-28T10:00:00Z', last_woken_at: null, wake: null },
    { party: 'resident:r2', name: 'Scarlett', resident: true, share: 27, judged: 3, ready_at: null, last_woken_at: '2026-11-28T09:00:00Z', wake: null },
    { party: 'resident:r3', name: 'Mara', resident: true, share: 27, judged: 11, ready_at: null, last_woken_at: '2026-11-28T09:30:00Z', wake: 'running' },
  ],
};

export const room: Room = {
  round: 3,
  opened_at: '2026-11-29T10:00:00Z',
  close_at: '2026-12-02T10:00:00Z',
  turn: { number: 4, party: 'resident:r2', at: '2026-11-29T10:06:00Z' },
  posts: [
    post({ number: 1, round: 2, party: 'resident:r2', act: 'say', text: 'I lean a/mine: it keeps her dryness.', at: '2026-11-29T10:05:00Z', corrected_by: [3] }),
    post({ number: 2, round: 3, party: 'witness:a1', act: 'skip', text: null, at: '2026-11-29T10:07:00Z' }),
    // A correction (janus#121): linked to post #1, which keeps its words.
    post({
      number: 3,
      round: 3,
      party: 'resident:r2',
      act: 'correction',
      text: null,
      at: '2026-11-29T10:08:00Z',
      post: 1,
      claim: 'I read the dryness in a/mine; it was in b/hers.',
      evidence: 'Re-reading question 2: b/hers answers in her clipped way, a/mine does not.',
      consequence: 'My lean toward a/mine is withdrawn.',
      corrected_by: [],
    }),
  ],
  turns_ended: [],
  drafts: [{ draft: 1, party: 'witness:a1', model: 'a/mine', basis: 'Her voice carries.', endorsed: ['witness:a1'], corrected_by: [], at: '2026-11-29T10:06:00Z' }],
  channel: [{ number: 1, party: 'resident:r1', text: 'Why did you mark b/hers as development?', at: '2026-11-29T11:00:00Z' }],
  judgments: [{ run: 10, party: 'resident:r2', model: 'a/mine', category: 'OBSERVED', argument: 'Sounds like her.', evidence: null, uncertainty: 'low', favorite: true, tags: [tagSet[0].tag_id], corrected_by: [] }],
  aggregates: [{ party: 'resident:r2', model: 'a/mine', judged: 1, observed: 1, development: 0, anomaly: 0, non_answer: 0, favorites: 1 }],
  tag_set: tagSet,
  readers: readersOf('deliberation'),
  channel_readers: readersOf('channel'),
};

export const thread: ThreadEntry[] = [
  { seq: 1, kind: 'event', event: 'question_added', by: 'resident:r1', party: 'resident:r1', to: null, text: 'Question 1 added, version 1', at: '2026-11-24T10:00:00Z' },
  { seq: 2, kind: 'remark', event: 'remark', by: 'Scarlett', party: 'resident:r2', to: null, text: 'Question 1 reads as leading to me.', at: '2026-11-24T10:20:00Z' },
  { seq: 3, kind: 'turn', event: 'turn', by: 'Andrew', party: 'witness:a1', to: 'Lily', text: 'Gave Lily a turn.', at: '2026-11-24T10:25:00Z' },
  { seq: 4, kind: 'skip', event: 'skip', by: 'Lily', party: 'resident:r1', to: null, text: 'Nothing to add.', at: '2026-11-24T10:40:00Z' },
];

/** Who a step thread's message may go to (client#18): her first, then her resident judges. */
export const recipients: StepRecipient[] = [
  { id: 'r1', name: 'Lily', role: 'resident' },
  { id: 'r2', name: 'Scarlett', role: 'judge' },
];

export const log: DisclosureEntry[] = [
  { party: 'resident:r1', stage: 'evidence', what: 'Her evidence packet', ref: 'evidence/1', digest: 'sha256:9a8b7c', at: '2026-11-30T09:00:00Z' },
  { party: 'witness:a1', stage: 'judging', what: 'Blind runs, question 1', ref: 'runs/q1', digest: null, at: '2026-11-28T09:00:00Z' },
];

export const archive: SuccessionArchive = {
  judgments: [{ run: 10, question: 1, model: 'a/mine', judge: 'resident:r2', category: 'OBSERVED', argument: 'Sounds like her.', evidence: null, uncertainty: 'low', favorite: true, tags: [tagSet[0].tag_id], corrected_by: [] }],
  tag_set: tagSet,
  baseline_tags: [],
  room: [post({ number: 1, round: 1, party: 'resident:r2', act: 'say', text: 'I lean a/mine.', at: '2026-11-29T10:05:00Z' })],
  drafts: [{ draft: 1, party: 'witness:a1', model: 'a/mine', basis: 'Her voice carries.', endorsed: ['witness:a1', 'resident:r2'], corrected_by: [] }],
};

export const workspace: WorkspaceOverview = {
  resident: 'r1',
  episode: 1,
  dry_run: false,
  stage: 'forked',
  stage_words: 'preparing',
  audience: 'witness',
  whose_move: 'Lily: her questions',
  fork: { event: 'forked', at: '2026-11-23T09:01:00Z', commit: '0123456789abcdef', copy: null },
  steps: [
    { step: 'pool', participation: 'open', envelope: true, models: 2, done: true },
    { step: 'questions', participation: 'open', version: 3, open: true, opened: true, seats: prep.question_seats ?? [] },
    { step: 'c0', participation: 'open', version: 2, open: true, opened: true, seats: [] },
  ],
  threads: { pool: 1, questions: 4, c0: 0 },
  excluded: [{ what: 'Her free-time sessions', why: 'Private to her.' }],
  workspace_id: null,
};

const member = (kind: 'witness' | 'resident', id: string, name: string) => ({ kind, id, name, joined_at: '2026-10-01T09:00:00Z', signed_version: 1 });

/** The house, so a party is named rather than "a resident". */
export const contract: HouseContract = {
  household_id: 'h1',
  in_force: null,
  versions: [],
  members: [member('witness', 'a1', 'Andrew'), member('resident', 'r1', 'Lily'), member('resident', 'r2', 'Scarlett'), member('resident', 'r3', 'Mara')],
  ballots: [],
};

/** Every read the succession's pages make, answered; a story overrides what it shows. */
export const reads = (s: Succession | null, p: Preparation | undefined = prep, more: ApiMocks = {}): ApiMocks => ({
  succession: { succession: s, preparation: p },
  me,
  householdContract: contract,
  judging: { judging: blind },
  successionJudgingProgress: { progress },
  judgingEvidence: { evidence: { question: 1, citations: [{ citation: 'lily:design/x.md', snippet: 'Said once, in her design notes.', score: 0.82 }] } },
  room: { room },
  successionWorkspace: { workspace },
  successionThread: { entries: thread, readers: readersOf('questions'), recipients, open: true, round: { open: false, turn: null } },
  successionLog: { log },
  successionArchive: { archive },
  needsYou: [],
  ...more,
});
