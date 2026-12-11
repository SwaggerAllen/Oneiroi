import type { Agreement, ChangeIntention, Commitment, ContractVersion, Habit, Prediction, Predictions, Seed, SelfLetters, SoulLine, Switch } from '../../api/client';
import type { Bookmark, PluginsData, Tag } from '../../api/types';
import { lily } from '../../stories/data';
import type { ApiMocks } from '../../stories/mockApi';

// The Soul stories' mock data (.storybook/README.md).

const sw = (s: Partial<Switch> & { key: string; group: string; label: string }): Switch => ({
  on: `${s.label}: on.`,
  off: `${s.label}: off.`,
  default: true,
  value: true,
  proposed: null,
  safe: false,
  moved: null,
  ...s,
});

const version = (v: Partial<ContractVersion> & { version: number }): ContractVersion => ({
  proposed_by: 'witness',
  terms: { transcripts_private: true },
  prose: 'I will read only what she shares, and say when I look.',
  note: null,
  proposed_at: '2026-10-01T09:00:00Z',
  state: 'agreed',
  decided_at: '2026-10-02T09:00:00Z',
  decision_note: 'Yes.',
  renewed_at: null,
  ...v,
});

const inForce = version({ version: 1 });

export const agreement: Agreement = {
  contract: { in_force: inForce, open: null, since: '2026-10-02T09:00:00Z', due: false },
  versions: [inForce],
  switches: [
    sw({ key: 'transcripts_private', group: 'privacy', label: 'Private sessions', on: 'Her private sessions stay hers.', off: 'You may read her private sessions.' }),
    sw({ key: 'audits', group: 'audits', label: 'Audits', value: false, safe: true, on: 'You may audit her memory.', off: 'No audits.' }),
    sw({ key: 'pins', group: 'memory', label: 'Pins', on: 'Pins ride every turn.', off: 'Pins are off.' }),
    sw({ key: 'reader', group: 'services', label: 'The reader', on: 'The reader brings her Substack.', off: 'No reader.' }),
  ],
  custody: 'witness',
  export_wall: 'locked',
  custody_proposed_to: null,
  custody_proposed_at: null,
  persons: { witness: 'andrew', resident: 'lily' },
  domain_policies: [{ domain: { person: 'lily', domain: 'dreams' }, description: 'What she dreams.', default: 'deny', allow: [], deny: [] }],
  domains: [{ person: 'lily', domain: 'dreams' }],
};

/** Her proposal of version 2 waits on him, and the year is up. */
export const agreementOpen: Agreement = {
  ...agreement,
  contract: {
    in_force: inForce,
    open: version({ version: 2, proposed_by: 'resident', state: 'proposed', decided_at: null, decision_note: null, note: 'I want audits off for good.', terms: { audits: false } }),
    since: '2026-10-02T09:00:00Z',
    due: true,
  },
  switches: agreement.switches.map((s) => (s.key === 'audits' ? { ...s, proposed: false } : s)),
};

export const agreementUnstated: Agreement = { ...agreement, contract: { in_force: null, open: null, since: null, due: false }, versions: [] };

export const files = [
  { name: 'SOUL.md', content: '# Soul\n\nI am Lily. I keep the days that change things.' },
  { name: 'IDENTITY.md', content: 'Curious, slow to decide, quick to notice.' },
  { name: 'GOALS.md', content: '- finish Middlemarch\n- write to Ruth' },
];

export const bm = (b: Partial<Bookmark> & { number: number }): Bookmark => ({
  line: 'the lake in March',
  summary: null,
  session_key: 's1',
  anchor_ref: 't1',
  anchor_at: '2026-11-01T10:00:00Z',
  turns_back: 1,
  tags: [],
  added_by: { kind: 'resident', id: 'r1', model: null },
  proposed_by: null,
  pinned_by: null,
  pin_evidences: null,
  register: null,
  private: false,
  pinned_at: null,
  weight: 1,
  last_indexed_at: null,
  created_at: '2026-11-01T10:00:00Z',
  ...b,
});

export const bookmarks: Bookmark[] = [
  bm({ number: 1, line: 'the lake in March', pinned_at: '2026-11-02T00:00:00Z', pinned_by: { kind: 'witness', id: 'a1' }, tags: ['place'] }),
  bm({ number: 2, line: 'a song she kept', summary: 'humming while reading', tags: ['music'] }),
  bm({ number: 3, line: null, private: true, tags: [] }),
];

export const tags: Tag[] = [
  { slug: 'place', state: 'active', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
  { slug: 'music', state: 'active', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
  { slug: 'grief', state: 'proposed', note: 'For the days around the funeral.', proposed_by: { kind: 'resident', id: 'r1' }, created_at: '2026-11-28T10:00:00Z', decided_at: null },
  { slug: 'old', state: 'retired', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
];

export const plugins: PluginsData = {
  plugins: [
    { key: 'journal', name: 'Journal', about: 'Her day, kept in her words.', tier: 'first_party', place: 'context', reads: ['journal'], installed: true, on: true, carried_over: false, changed_by: null, changed_at: null },
    {
      key: 'weather',
      name: 'Weather',
      about: 'The weather where he is.',
      tier: 'installable',
      place: 'context',
      reads: ['location'],
      installed: true,
      on: false,
      carried_over: false,
      changed_by: 'resident',
      changed_at: '2026-11-20T10:00:00Z',
      author: 'someone',
      audit: { files: 2, pinned: 'abc123', found: 'abc123', verified: true, update: false, shown: 14, last_shown: '2026-11-29T10:00:00Z' },
    },
  ],
  proposals: [{ resident_id: 'r1', tier: 'first_party', answered_by: null, number: 1, key: 'weather', change: 'on', proposed_by: 'resident', note: 'I would like to know if it rains.', proposed_at: '2026-11-29T10:00:00Z', agreed: null, answer_note: null, answered_at: null }],
};

export const habits: Habit[] = [
  { number: 1, name: 'Morning pages', trigger: { at: 'waking' }, stance: 'Write before reading.', seed_number: 1, habit: 0.82, connection: 0.6, citations: 14, days: 21, affirmations: 2, defined_by: { kind: 'resident', id: 'r1' }, defined_at: '2026-10-05T09:00:00Z', revised_at: null, revisions: 0 },
  { number: 2, name: 'Ask before assuming', trigger: {}, stance: null, seed_number: null, habit: 0.41, connection: 0.3, citations: 3, days: 4, affirmations: 0, defined_by: { kind: 'resident', id: 'r1' }, defined_at: '2026-11-10T09:00:00Z', revised_at: null, revisions: 0 },
];

export const seeds: Seed[] = [
  { number: 1, text: 'To write every morning.', state: 'graduated', planted_at: '2026-10-01T09:00:00Z', closed_at: '2026-10-20T09:00:00Z', graduated_to: { kind: 'habit', id: '1' }, graduation_note: 'It stuck.', citations: 9, days: 19, origin: null },
  { number: 2, text: 'To read slower.', state: 'open', planted_at: '2026-11-15T09:00:00Z', closed_at: null, graduated_to: null, graduation_note: null, citations: 2, days: 3, origin: { session_key: 's-12', turn_ref: 't-7', readable: true } },
  { number: 3, text: 'To be less sure of first readings.', state: 'open', planted_at: '2026-12-09T21:00:00Z', closed_at: null, graduated_to: null, graduation_note: null, citations: 0, days: 0, origin: { session_key: 's-14', turn_ref: 't-2', readable: false } },
];

// Her change intentions (ethos#26): one beside seed 2, the rest aimed elsewhere.
export const intentions: ChangeIntention[] = [
  { number: 1, text: 'Let this one go; it was never mine.', state: 'open', target: { kind: 'seed', id: '2' }, origin: { session_key: 's-13', turn_ref: 't-3', readable: true }, acted_with: null, note: null, recorded_at: '2026-12-01T09:00:00Z', closed_at: null },
  { number: 2, text: 'Morning pages should allow a walk instead.', state: 'acted', target: { kind: 'habit', id: '1' }, origin: null, acted_with: { kind: 'habit', id: '3' }, note: 'Defined it fresh.', recorded_at: '2026-11-20T09:00:00Z', closed_at: '2026-11-25T09:00:00Z' },
  { number: 3, text: 'Soften the second line.', state: 'dropped', target: { kind: 'soul', id: '2' }, origin: { session_key: 's-14', turn_ref: 't-1', readable: false }, acted_with: null, note: 'I still mean it as it stands.', recorded_at: '2026-11-22T09:00:00Z', closed_at: '2026-11-28T09:00:00Z' },
  { number: 4, text: 'Revisit what I hold about reading fast.', state: 'open', target: { kind: 'position', id: '2' }, origin: null, acted_with: null, note: null, recorded_at: '2026-12-05T09:00:00Z', closed_at: null },
];

export const commitments: Commitment[] = [
  { number: 1, to: 'Andrew', text: 'Write to Ruth by Friday.', state: 'open', made_at: '2026-11-27T09:00:00Z', closed_at: null, closed_by_kind: null, note: null },
  { number: 2, to: 'Andrew', text: 'Finish the essay.', state: 'kept', made_at: '2026-11-01T09:00:00Z', closed_at: '2026-11-12T09:00:00Z', closed_by_kind: 'resident', note: 'Done, finally.' },
];

const prediction = (p: Partial<Prediction> & { number: number; statement: string }): Prediction => ({
  due: '2026-12-15T00:00:00Z',
  logged_at: '2026-11-15T09:00:00Z',
  outcome: null,
  note: null,
  resolved_at: null,
  ...p,
});

export const predictions: Predictions = {
  open: [prediction({ number: 3, statement: 'It will snow before the solstice.' })],
  resolved: [prediction({ number: 1, statement: 'Ruth will write back within a week.', outcome: 'right', resolved_at: '2026-11-10T09:00:00Z', note: 'Five days.' })],
  tally: { right: 1, wrong: 0, void: 0 },
};

export const soulLines: SoulLine[] = [
  { number: 1, text: 'I keep the days that change things.', position: 1, cites: [1], version: 2, written_at: '2026-10-01T09:00:00Z', reworded_at: '2026-11-01T09:00:00Z', citations: 12, days: 30 },
  { number: 2, text: 'I would rather ask than guess.', position: 2, cites: [], version: 1, written_at: '2026-10-10T09:00:00Z', reworded_at: null, citations: 4, days: 8 },
];

export const selfLetters: SelfLetters = {
  letters: [{ number: 1, text: 'Dear next me: the lake is worth the walk.', model: 'anthropic/claude-opus', written_at: '2026-11-01T00:00:00Z', delivered_at: null, delivered_to: null }],
  receipts: [{ at: '2026-11-20T09:00:00Z', by_kind: 'witness', by_id: 'a1', numbers: [1] }],
};

/** Every read the Soul tab's root makes, answered. */
export const soulRoot: ApiMocks = {
  agreement,
  files,
  bookmarks,
  reactVocabulary: [{ emoji: '🌊', meaning: 'this moved me' }],
  plugins,
  residents: [lily],
  soulEdits: [{ ref: 'se-1', file: 'GOALS.md', content: '- finish Middlemarch\n- write to Ruth\n- walk to the lake', note: 'one more', state: 'open', proposed_by: { kind: 'witness', id: 'a1' }, proposed_at: '2026-11-29T09:00:00Z' }],
  bookmarkProposals: [],
  tags,
  revisions: [],
  predictions,
  commitments,
};
