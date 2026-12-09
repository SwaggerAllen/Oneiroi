import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Overview } from './Steps';
import { at, prep, reads } from './storyData';

// The Overview tab (client#20; the Overview board): what was the
// succession's home, the same from every step.
const meta: Meta<typeof Overview> = {
  title: 'Succession/Overview',
  component: Overview,
  args: { s: at('forked'), p: prep, step: 'The pool' },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Preparing: Story = {};
export const WaitingOnYou: Story = {
  parameters: env({
    api: reads(at('forked'), prep, { needsYou: [{ kind: 'succession_envelope', about: { page: 'pool', words: 'Set your price limit' }, long: false, counted: true, ref: 1, screen: 'succession', since: '2026-12-01T09:00:00Z' }] }),
  }),
};
export const Screening: Story = { args: { s: at('screening', { screening_started_at: '2026-11-28T23:17:00Z' }) } };
export const Judging: Story = { args: { s: at('judging') } };
export const Rehearsed: Story = { args: { s: at('rehearsed', { dry_run: true, ended_at: '2026-12-04T08:00:00Z', farewell_opened_at: 'x' }) } };
export const WorkspaceLoading: Story = { parameters: env({ api: reads(at('forked'), prep, { successionWorkspace: PENDING, successionJudgingProgress: PENDING }) }) };
export const Narrow: Story = { parameters: env({ api: reads(at('forked')), width: 'narrow' }) };
