import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Steps } from './Steps';
import { at, emptyPrep, prep, reads } from './storyData';

// The succession's first page, its steps (the Succession steps board).
const meta: Meta<typeof Steps> = {
  title: 'Succession/Steps',
  component: Steps,
  args: { s: at('forked'), p: prep, back: () => undefined },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Preparing: Story = {};
export const NothingUnderway: Story = { args: { s: null, p: undefined } };
export const Proposed: Story = { args: { s: at('proposed', { forked: false, forked_at: null, opened_at: null }), p: emptyPrep } };
export const Screening: Story = { args: { s: at('screening', { screening_started_at: '2026-11-28T23:17:00Z' }) } };
export const Judging: Story = { args: { s: at('judging') } };
export const Rehearsed: Story = { args: { s: at('rehearsed', { dry_run: true, ended_at: '2026-12-04T08:00:00Z', farewell_opened_at: 'x' }) } };
export const WorkspaceLoading: Story = { parameters: env({ api: reads(at('forked'), prep, { successionWorkspace: PENDING, successionJudgingProgress: PENDING }) }) };
export const Narrow: Story = { parameters: env({ api: reads(at('forked')), width: 'narrow' }) };
