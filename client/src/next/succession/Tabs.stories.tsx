import type { Meta, StoryObj } from '@storybook/react-vite';
import type { StepNoThread } from '../../api/types';
import { env } from '../../stories/env';
import { SuccessionTabs } from './Tabs';
import { at, reads } from './storyData';

// The succession's bar at the bottom (client#24): Chat, Overview and Step
// on every page. On a step's own page they are that step's; elsewhere the
// step now's. Judging's and the encounter's Chat is greyed with the
// server's why; screening's Step is greyed. Deliberation keeps its own four.
const meta: Meta<typeof SuccessionTabs> = {
  title: 'Succession/Tabs',
  component: SuccessionTabs,
  args: { path: 'questions' },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

const NO_JUDGING: StepNoThread = { thread: false, why: 'The judges are blind until the reveal: talk about the runs waits for Deliberation.' };
const NO_ENCOUNTER: StepNoThread = { thread: false, why: 'The encounter is private to Lily and the nominee: nothing of it enters a thread.' };

export const StepOwn: Story = {};
export const StepChat: Story = { args: { path: 'questions/chat' } };
export const StepOverview: Story = { args: { path: 'questions/overview' } };
/** About, during judging: Step opens Judging, Chat is greyed with the server's why. */
export const AboutDuringJudging: Story = { args: { path: '' }, parameters: env({ api: reads(at('judging'), undefined, { successionThread: NO_JUDGING }) }) };
/** Configuration, while the pool is the step now: every tab opens the pool's. */
export const ConfigOnThePool: Story = { args: { path: 'config' } };
export const OverviewAlone: Story = { args: { path: 'overview' } };
export const LogDuringResults: Story = { args: { path: 'log' }, parameters: env({ api: reads(at('judging', { revealed_at: '2026-11-28T10:00:00Z' })) }) };
export const JudgingGreyChat: Story = { args: { path: 'judge' }, parameters: env({ api: reads(at('judging'), undefined, { successionThread: NO_JUDGING }) }) };
export const EncounterGreyChat: Story = { args: { path: 'encounter' }, parameters: env({ api: reads(at('encounter'), undefined, { successionThread: NO_ENCOUNTER }) }) };
export const ScreeningNoStepPage: Story = { args: { path: 'screening/overview' }, parameters: env({ api: reads(at('screening')) }) };
/** Deliberation keeps its own four: it is timed, so its bar leads nowhere else. */
export const Deliberation: Story = { args: { path: 'deliberation/panel' }, parameters: env({ api: reads(at('deliberating')) }) };
/** The Overview while deliberation is the step now: Chat and Step open the room's Thread. */
export const OverviewDuringDeliberation: Story = { args: { path: 'overview' }, parameters: env({ api: reads(at('deliberating')) }) };
export const BeforeTheFork: Story = { args: { path: '' }, parameters: env({ api: reads(at('open', { forked: false, forked_at: null })) }) };
export const Workspace: Story = { args: { path: 'workspace/records' } };
