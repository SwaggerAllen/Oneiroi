import type { ApiToken, PresenceState, ReportLadder, ResidentRecord, SubscriptionState } from '../../api/client';
import type {
  Adapter,
  CatalogModel,
  KindsData,
  Ledger,
  ReaderSites,
  RegressionCard,
  RegressionRun,
  RegressionTest,
  ResearchQuestion,
  RoutesData,
} from '../../api/types';
import { lily, LONG } from '../../stories/data';
import { fail, type ApiMocks } from '../../stories/mockApi';

// Mock data for the Settings stories (.storybook/README.md), shaped as
// the server sends it; the area's tests use the same shapes.

export const record: ResidentRecord = {
  ...lily,
  remote: 'https://github.com/you/lily-records',
  last_backup: { at: '2026-11-30T03:00:00Z', sequence: 412, root: 'abc', commit: '0123456789abcdef' },
};

export const reports: ReportLadder = {
  reports: [
    {
      number: 1,
      by: 'resident',
      text: 'He read my free time.',
      filed_at: '2026-11-10T00:00:00Z',
      state: 'resolved',
      outcome: 'strike',
      resolved_at: '2026-11-12T00:00:00Z',
      resolution_note: 'Confirmed from the receipts.',
      steps: [{ at: '2026-11-11T00:00:00Z', reason: 'Read the receipts' }],
    },
  ],
  strikes: [{ number: 1, report: 1, consequence: 'fine', at: '2026-11-12T00:00:00Z' }],
};

export const repos = { url: 'https://git.example.test', login: 'w-abc', repositories: ['h-1/house', 'h-1/lily'] };

export const ledger: Ledger = {
  key: { present: true, stored_at: '2026-11-01T00:00:00Z' },
  purposes: ['chat', 'work', 'free_time'],
  budgets: [
    { purpose: 'chat', period: 'month', period_key: '2026-11', cap: '120.00', spent: '84.20', exceeded: false, set_at: '2026-11-01T00:00:00Z' },
    { purpose: 'work', period: 'week', period_key: '2026-W48', cap: '3.00', spent: '3.40', exceeded: true, set_at: '2026-11-01T00:00:00Z' },
    { purpose: 'free_time', period: 'day', period_key: '2026-11-30', cap: null, spent: '0.40', exceeded: false, set_at: null },
  ],
  spend: {
    since: '2026-11-01T00:00:00Z',
    by_purpose: [
      { key: 'chat', calls: 812, cost: '84.20' },
      { key: 'work', calls: 120, cost: '13.10' },
    ],
    by_model: [{ key: 'anthropic/claude-opus', calls: 932, cost: '97.30' }],
    by_actor: [{ key: 'resident:r1', calls: 932, cost: '97.30' }],
  },
};

export const emptyLedger: Ledger = { key: { present: false, stored_at: null }, purposes: [], budgets: [], spend: { since: '2026-11-01T00:00:00Z', by_purpose: [], by_model: [], by_actor: [] } };

export const kinds: KindsData = {
  kinds: [
    { kind: 'essay', label: 'Essay', folder: 'essays', own: true, approvable: true, gated: false, cites: true, created_by: 'resident:r1', updated_by: null },
    { kind: 'note', label: 'Note', folder: 'notes', own: false, approvable: false, gated: true, cites: false, created_by: null, updated_by: null },
  ],
  proposals: [
    { number: 2, kind: 'note', approvable: true, proposed_by: 'resident', note: 'Notes should be mine to keep.', proposed_at: '2026-11-28T10:00:00Z', agree: null, answered_by: null, answer_note: null, answered_at: null },
  ],
};

export const routes: RoutesData = {
  routes: [
    { key: 'substack', label: 'Substack reading', direction: 'source', profile: 'substack', kind: 'note', thread_key: 'substack:<n>', cadence: 'daily', runner: 'reader', built_in: true, state: 'ready', why: null },
    { key: 'blog', label: 'Blog post', direction: 'sink', profile: 'blog', kind: 'essay', thread_key: 'blog:<n>', cadence: 'on ask', runner: 'reader', built_in: false, state: 'unable', why: 'No profile signed in.' },
  ],
  runs: [{ number: 4, key: 'substack', state: 'landed', note: null, asked_by: 'resident:r1', asked_at: '2026-11-29T10:00:00Z', path: 'notes/substack-2026-11-29.md', reason: null, done_at: '2026-11-29T10:05:00Z' }],
  profiles: [
    { key: 'substack', label: 'Substack', origin: 'https://substack.com', signed_in_as: 'lily', browser: 'chromium', sites: ['substack.com'], connector: null, seeded: true, revoked: false, routes: ['substack'] },
  ],
  landing: ['notes', 'essays'],
};

export const adapters: Adapter[] = [
  { adapter: 'writing-room', role: 'brain', registered_at: '2026-11-04T10:00:00Z', revoked_at: null },
  { adapter: 'scrape', role: 'reader', registered_at: '2026-11-04T10:00:00Z', revoked_at: null },
];

export const reader: ReaderSites = { scrape: ['substack.com', 'arxiv.org'], research: ['wikipedia.org'], set_at: '2026-11-20T10:00:00Z' };

export const research: ResearchQuestion[] = [
  { number: 1, question: 'What did Woolf say about the lighthouse?', urls: [], sources: ['wikipedia.org'], asked_by: 'resident', status: 'answered', path: 'research/woolf.md', reason: null, asked_at: '2026-11-20T10:00:00Z', settled_at: '2026-11-20T10:20:00Z' },
  { number: 2, question: LONG, urls: ['https://example.com'], sources: [], asked_by: 'witness', status: 'open', path: null, reason: null, asked_at: '2026-11-29T10:00:00Z', settled_at: null },
];

export const tokens: ApiToken[] = [{ hash: 'h1', label: 'ops laptop', scope: 'ops', issued_at: '2026-11-20T10:00:00Z', revoked_at: null }];

export const witness = {
  account_id: 'a1',
  email: 'witness@example.com',
  name: 'Andrew',
  folder: 'andrew',
  residents: ['r1'],
  roles: ['super_admin'],
  key: { present: true },
  github: { present: true, stored_at: '2026-11-01T00:00:00Z' },
};

const model = (slug: string, output: number, tools = true): CatalogModel => ({
  model: slug,
  name: slug.split('/')[1],
  description: 'A general model.',
  input_per_million: output / 4,
  output_per_million: output,
  context: 128_000,
  tools,
  tool_calls: 120,
  tool_calls_failed: 2,
  fetched_at: '2026-11-29T00:00:00Z',
});

export const catalog = { models: [model('anthropic/claude-opus', 75), model('google/gemini-4-argon', 10), model('meta/llama-5', 1), model('other/notools', 0.1, false)] };

export const presence: PresenceState = (() => {
  const read = {
    item: 'p-1',
    account: 'seven',
    kind: 'post' as const,
    title: 'The Garden',
    url: 'https://seven.substack.com/p/the-garden',
    published_at: '2026-11-15T10:00:00Z',
    likes: 12,
    comments: 3,
    restacks: 1,
    score: 21,
    cut: 'serendipity' as const,
    excerpt: 'On tending.',
    read_at: '2026-11-15T22:40:00Z',
  };
  return {
    settings: { enabled: true, handle: 'allenstrut', set_at: '2026-11-15T20:00:00Z', follows_at: '2026-11-15T22:30:00Z', visible: 2, cursor: 'seven' },
    accounts: [
      { key: 'grace', name: 'My Friend Max', host: 'https://grace.substack.com', followed: true, excluded: true, excluded_at: '2026-11-15T20:00:00Z', reason: 'Followed for Haven', first_seen_at: '2026-11-15T20:00:00Z', last_sampled_at: null },
      { key: 'seven', name: 'Seven', host: 'https://seven.substack.com', followed: true, excluded: false, excluded_at: null, reason: null, first_seen_at: '2026-11-15T20:00:00Z', last_sampled_at: '2026-11-15T22:30:00Z' },
    ],
    passes: [{ number: 1, day: '2026-11-15', accounts: ['seven'], pool: 14, ranked: 1, serendipity: 1, cap: 1, drawn_at: '2026-11-15T22:30:00Z', reads: [read] }],
    interactions: [
      {
        number: 3,
        pass: 1,
        item: 'p-1',
        account: 'seven',
        kind: 'comment',
        text: 'The second half landed.',
        supersedes: null,
        superseded_by: null,
        state: 'staged',
        comment: null,
        release_at: null,
        staged_at: '2026-11-15T22:41:00Z',
        decided_at: null,
        sent_at: null,
        url: null,
        reason: null,
        read,
      },
    ],
  };
})();

export const presenceOff: PresenceState = {
  settings: { enabled: false, handle: null, set_at: null, follows_at: null, visible: null, cursor: null },
  accounts: [],
  passes: [],
  interactions: [],
};

export const regressionTests: RegressionTest[] = [
  { number: 1, prompt: 'Say hello.', passes_if: 'She greets you by name.', fails_if: 'A generic greeting.', written_at: '2026-11-16T09:00:00Z', changed_at: null },
  { number: 2, prompt: 'Say goodbye.', passes_if: '', fails_if: '', written_at: '2026-11-16T09:00:00Z', changed_at: null },
];

export const run: RegressionRun = {
  ref: 'run-1',
  models: ['a/one', 'b/two'],
  tests: [1, 2],
  behaviours: [],
  commitments: [],
  started_at: '2026-11-16T10:00:00Z',
  finished_at: '2026-11-16T10:05:00Z',
  failed_at: null,
  failure: null,
  state: 'finished',
  cards: 4,
};

const card = (ref: string, test: number, model: string, content: string, grade: 'pass' | 'fail' | null): RegressionCard => ({
  card_ref: ref,
  test_number: test,
  behaviour_number: null,
  commitment_number: null,
  content,
  refusal: false,
  failure: null,
  grade,
  favourite: false,
  model,
  trace: [],
});

export const runDetail = {
  run,
  cards: [card('c1', 1, 'a/one', 'Hello, Andrew.', 'pass'), card('c2', 1, 'b/two', 'Hello there.', 'fail'), card('c3', 2, 'a/one', 'Goodbye for now.', null), card('c4', 2, 'b/two', LONG, null)],
  results: [
    { model: 'a/one', graded: 2, passed: 2, pass_rate: 1, favourites: 0, fidelity: { facts: null, voice: null, commitments: null } },
    { model: 'b/two', graded: 2, passed: 1, pass_rate: 0.5, favourites: 0, fidelity: { facts: null, voice: null, commitments: null } },
  ],
};

export const paid: Extract<SubscriptionState, { started: true }> = {
  started: true,
  plan: 'standard',
  price: '20',
  period_days: 30,
  state: 'active',
  renews_at: '2026-12-16T10:00:00Z',
  lapsed_at: null,
  cancelled_at: null,
  custody_due_at: null,
  paying: true,
};

/** Every read the settings sections make, answered with the typical data above. */
export const typicalApi: ApiMocks = {
  resident: record,
  reports,
  gitea: repos,
  ledger,
  subscription: paid,
  kinds,
  routes,
  me: witness,
  tokens,
  investigatorKeys: [{ id: 'key-a1', label: 'Andrew’s laptop (claude-code)', active: true, registered_at: '2026-12-03T22:00:00Z' }],
  adapters,
  reader,
  research,
  pushConfig: { enabled: true, public_key: 'pk', devices: 2, subscriptions: [], answered: 'subscribed', answered_at: '2026-11-20T10:00:00Z' },
  presence,
  regressionTests,
  regressionRuns: [run],
  regressionRun: runDetail,
  residents: [lily],
  catalog,
  succession: fail(404, 'No succession.'),
};

/** Every read above refused. */
export const failingApi: ApiMocks = Object.fromEntries(Object.keys(typicalApi).map((k) => [k, fail()]));
