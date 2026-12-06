import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Triage } from './Triage';
import { platform, report, reports } from './storyData';

const meta = { title: 'Operator/Triage', component: Triage } satisfies Meta<typeof Triage>;
export default meta;
type Story = StoryObj<typeof meta>;

const opened = {
  ...report,
  failures: [{ at: '2026-11-09T00:00:01Z', level: 'error', component: 'chat', error_kind: 'timeout', error_site: 'stream', message: 'gave up' }],
};

export const Typical: Story = { parameters: env({ api: { platform, allFeedback: reports, feedbackReport: opened } }) };
export const NobodyAtTheDesk: Story = {
  parameters: env({ api: { platform: { ...platform, triage: { slug: null, from: null, note: null, set_by: null, set_at: null } }, allFeedback: [] } }),
};
export const Loading: Story = { parameters: env({ api: { platform: PENDING, allFeedback: PENDING } }) };
export const Converted: Story = { parameters: env({ api: { platform, allFeedback: reports, feedbackReport: { ...opened, ...reports[1] } } }) };
export const Narrow: Story = { parameters: env({ api: { platform, allFeedback: reports }, width: 'narrow' }) };
