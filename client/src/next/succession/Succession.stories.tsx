import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env, type StoryEnv } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { SuccessionPage } from './Succession';
import { archive, at, emptyPrep, prep, reads, revealed } from './storyData';
import { base } from './fixtures';

// Her succession as a page (screen:next-succession), one story per state
// and per page: the page reads its path from the address, so each story
// opens at its path with the reads that page makes answered.
const meta: Meta<typeof SuccessionPage> = {
  title: 'Succession/Page',
  component: SuccessionPage,
};
export default meta;
type Story = StoryObj<typeof meta>;

const page = (path: string, api: StoryEnv['api'], more: Omit<StoryEnv, 'api' | 'hash'> = {}) =>
  env({ api, hash: `#/r/lily/succession${path ? `/${path}` : ''}`, ...more });

const forked = at('forked');

export const NothingUnderway: Story = { parameters: page('', reads(null)) };
export const Proposed: Story = { parameters: page('', reads(at('proposed', { forked: false, forked_at: null, opened_at: null }))) };
export const OpenWaitingOnBackup: Story = { parameters: page('', reads(at('open', { forked: false, forked_at: null }))) };
export const ForkFailed: Story = { parameters: page('', reads(at('open', { forked: false, forked_at: null, backup_url: 'https://example.com/lily.git', fork_failure: 'push refused' }))) };
export const About: Story = { parameters: page('', reads(forked)) };
export const DryRun: Story = { parameters: page('', reads(at('forked', { dry_run: true }))) };
export const Pool: Story = { parameters: page('pool', reads(forked)) };
export const PoolEmpty: Story = { parameters: page('pool', reads(at('forked', {}, emptyPrep), emptyPrep)) };
export const PoolChat: Story = { parameters: page('pool/chat', reads(forked)) };
export const PoolOverview: Story = { parameters: page('pool/overview', reads(forked)) };
export const Configuration: Story = { parameters: page('config', reads(forked)) };
export const OverviewAlone: Story = { parameters: page('overview', reads(at('open', { forked: false, forked_at: null }))) };
export const EncounterChat: Story = { parameters: page('encounter/chat', reads(at('encounter', { nominee: 'a/mine', nominee_joined_at: 'x', attempt: 1 }))) };
export const Questions: Story = { parameters: page('questions', reads(forked)) };
export const C0: Story = { parameters: page('c0', reads(forked)) };
export const C0Frozen: Story = { parameters: page('c0', reads(forked, { ...prep, c0_frozen_at: '2026-11-28T10:00:00Z', c0_frozen_note: 'Ready.' })) };
export const Judges: Story = { parameters: page('judges', reads(forked)) };
export const Screening: Story = {
  parameters: page(
    '',
    reads(at('screening', { screening_started_at: '2026-11-28T23:17:00Z', framework_version: 'janus-eval 1.2' }, { ...prep, screening: { runs: 27, runs_answered: 17, runs_failed: 1, baseline: 9, baseline_answered: 4 } }), {
      ...prep,
      screening: { runs: 27, runs_answered: 17, runs_failed: 1, baseline: 9, baseline_answered: 4 },
    }),
  ),
};
export const JudgingBlind: Story = { parameters: page('judge', reads(at('judging'))) };
export const JudgingRevealed: Story = { parameters: page('judge/1', reads(at('judging', { revealed_at: '2026-11-30T09:00:00Z' }), prep, { judging: { judging: revealed } })) };
export const JudgingNotAJudge: Story = { parameters: page('judge', reads(at('judging'), prep, { judging: { judging: null } })) };
export const Results: Story = { parameters: page('results', reads(at('judging', { revealed_at: '2026-11-30T09:00:00Z' }), prep, { judging: { judging: revealed } })) };
export const ModelRuns: Story = { parameters: page('results/a/mine', reads(at('judging', { revealed_at: '2026-11-30T09:00:00Z' }), prep, { judging: { judging: revealed } })) };
export const Ready: Story = { parameters: page('ready', reads(at('judging', { revealed_at: '2026-11-30T09:00:00Z' }), prep, { judging: { judging: revealed } })) };
export const DeliberationThread: Story = { parameters: page('deliberation/thread', reads(at('deliberating', { round: 3, deliberation_opened_at: '2026-11-29T10:00:00Z' }))) };
export const DeliberationRecommendation: Story = { parameters: page('deliberation/recommendation', reads(at('deliberating', { round: 3 }))) };
export const DeliberationYours: Story = { parameters: page('deliberation/yours', reads(at('deliberating', { round: 3 }), prep, { judging: { judging: revealed } })) };
export const DeliberationPanel: Story = { parameters: page('deliberation/panel', reads(at('deliberating', { round: 3 }))) };
export const Evidence: Story = { parameters: page('evidence', reads(at('deciding', { recommendation_model: 'a/mine', recommendation_basis: 'Her voice carries.' }))) };
export const Encounter: Story = { parameters: page('encounter', reads(at('encounter', { nominee: 'a/mine', nominated_at: '2026-11-30T08:00:00Z', nominee_joined_at: '2026-11-30T08:30:00Z', attempt: 1 }))) };
export const Farewell: Story = {
  parameters: page('farewell', reads(at('farewell', { nominee: 'a/mine', farewell_opened_at: '2026-11-30T08:00:00Z', farewell_ends_at: '2026-12-03T08:00:00Z', farewell_cadence: 2, farewell_includes: ['witness:a1'] }))),
};
export const RolledForward: Story = {
  parameters: page('outcome', reads(at('rolled_forward', { nominee: 'a/mine', farewell_opened_at: 'x', ended_at: '2026-12-04T08:00:00Z', ended_note: 'She is a/mine now.' }), prep, { successionArchive: { archive } })),
};
export const CutoverFailed: Story = { parameters: page('outcome', reads(at('rolling', { nominee: 'a/mine', cutover_failure: 'provider refused the key' }))) };
export const Stopped: Story = { parameters: page('', reads(at('stopped', { stopped_stage: 'judging', ended_note: 'She said not now.', ended_at: '2026-11-30T08:00:00Z' }))) };
export const DisclosureLog: Story = { parameters: page('log', reads(forked)) };
export const HerSide: Story = { parameters: page('hers', reads(forked)) };
export const Loading: Story = { parameters: page('', { succession: PENDING }) };
export const Failed: Story = { parameters: page('', { succession: fail(500) }) };
export const LongWordsNarrow: Story = {
  parameters: page('', reads({ ...at('forked', { ended_note: LONG }), progress: { ...base.progress, words: LONG } }), { width: 'narrow' }),
};
