import type { Meta, StoryObj } from '@storybook/react-vite';
import type { CutoverRecord, TurnLearning } from '../../api/types';
import { turnLearning } from '../chat/evidenceData';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { CutoverPage, TurnPage } from './Learning';

// Soul › Memory's learning pages (client#54, client#56): a turn's whole
// learning record, and the cutover record.

const meta = { title: 'Soul/Learning', component: TurnPage, args: { turnRef: 't-2', onBack: () => undefined } } satisfies Meta<typeof TurnPage>;
export default meta;
type Story = StoryObj<typeof meta>;

const at = '2026-12-11T20:24:00Z';
const whole: TurnLearning = {
  ...turnLearning,
  session_key: 'main-1',
  at,
  duplicates: 2,
  refused: [{ name: 'bookmark/99', reason: 'no such bookmark' }],
  returned: { 'bookmark/1': 'reached', 'bookmark/4': 'citation', 'bookmark/6': 'dowsed' },
  paths: { 'bookmark/1': [[{ from: 'bookmark/2', to: 'bookmark/1', label: 'learned' }]] },
  missing: [{ kind: 'path_missing', target: 'bookmark/4' }, { kind: 'turn_identity_unresolved', targets: ['bookmark/1', 'bookmark/6'] }],
  used: [{ target: 'house/strut:doc/shared/lily/design/garden.md@7c078d5#2', source: 'list' }],
};

/** A list turn's whole record: the reading in words, refusals, duplicates, the time, links. */
export const Record: Story = { parameters: env({ api: { turnLearning: whole } }) };
/** Her feedback could not be settled: said, with no "No feedback call". */
export const SettlementFailure: Story = {
  parameters: env({
    api: {
      turnLearning: {
        turn_ref: 't-2',
        session_key: 'main-1',
        facts: [],
        settlement_failure: { reason: 'memory feedback could not be settled: the store refused', failed_at: at, resolved_at: null, how: null },
      },
    },
  }),
};
/** Facts and no reading: nothing is said about feedback. */
export const FactsOnly: Story = { parameters: env({ api: { turnLearning: { turn_ref: 't-2', facts: turnLearning.facts.slice(0, 3) } } }) };
/** Not found, and a reduced answer with its run: the same sentence, the run unshown. */
export const NotFound: Story = { parameters: env({ api: { turnLearning: fail(404) } }) };
export const ReducedWithRun: Story = { parameters: env({ api: { turnLearning: { turn_ref: 't-2', facts: [], retrieval_run: { query_count: 1 } } } }) };
/** A server error or a lost connection: told apart from no record. */
export const Unreadable: Story = { parameters: env({ api: { turnLearning: fail(500) } }) };
export const Loading: Story = { parameters: env({ api: { turnLearning: PENDING } }) };

const cutover: CutoverRecord = {
  turns: 40,
  replayed: 30,
  live: 20,
  historical: 6,
  outputs_only: 4,
  not_given: 10,
  duplicates_skipped: 2,
  unresolved_identity: 3,
  path_missing: 5,
  use_citations: 70,
  turn_connections: 80,
  set_aside: 200,
  not_reconstructed: Array.from({ length: 120 }, (_, i) => ({ from: 12 + i, to: 40, w: 0.31 })),
};

type CutoverStory = StoryObj<typeof CutoverPage>;
const cutoverPage = { render: () => <CutoverPage onBack={() => undefined} /> };
/** The counts in words, 50 weights not reconstructed at a time. */
export const Cutover: CutoverStory = { ...cutoverPage, parameters: env({ api: { cutoverRecord: cutover } }) };
/** No turns folded: the set-aside count, and no list of weights. */
export const CutoverNoneFolded: CutoverStory = {
  ...cutoverPage,
  parameters: env({ api: { cutoverRecord: { ...cutover, turns: 0, replayed: 0, live: 0, historical: 0, outputs_only: 0, not_given: 0, set_aside: 340 } } }),
};
export const CutoverLoading: CutoverStory = { ...cutoverPage, parameters: env({ api: { cutoverRecord: PENDING } }) };
export const CutoverUnreadable: CutoverStory = { ...cutoverPage, parameters: env({ api: { cutoverRecord: fail(500) } }) };
export const CutoverNarrow: CutoverStory = { ...cutoverPage, parameters: env({ width: 'narrow', api: { cutoverRecord: cutover } }) };
