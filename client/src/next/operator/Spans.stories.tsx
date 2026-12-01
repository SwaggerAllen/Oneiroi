import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Spans } from './Spans';
import { platform, span } from './storyData';

const meta = { title: 'Operator/Spans', component: Spans } satisfies Meta<typeof Spans>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Sampling: Story = {
  parameters: env({
    api: { platform, opsSpans: [span, { ...span, name: 'POST /v1/residents/r1/messages', kind: 'request', duration_ms: 900, failed: true, events: {} }] },
  }),
};
export const KeepEvery: Story = {
  parameters: env({ api: { platform: { ...platform, span_policy: { mode: 'all', slow_ms: 250, sample_percent: 1 }, span_policies: [] }, opsSpans: [] } }),
};
export const Loading: Story = { parameters: env({ api: { platform: PENDING, opsSpans: PENDING } }) };
export const Narrow: Story = { parameters: env({ api: { platform, opsSpans: [span] }, width: 'narrow' }) };
