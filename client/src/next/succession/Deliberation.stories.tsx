import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Deliberation } from './Deliberation';
import { at, prep, reads, room } from './storyData';

// Deliberation (the Deliberation board): its Thread (the bar's Chat) and its three under Step (client#24).
const s = at('deliberating', { round: 3, deliberation_opened_at: '2026-11-29T10:00:00Z' });

const meta: Meta<typeof Deliberation> = {
  title: 'Succession/Deliberation',
  component: Deliberation,
  args: { s, p: prep, path: 'deliberation/thread' },
  parameters: env({ api: reads(s) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Thread: Story = {};
export const ThreadEmpty: Story = { parameters: env({ api: reads(s, prep, { room: { room: { ...room, round: 1, turn: null, posts: [], drafts: [], channel: [] } } }) }) };
export const RoomLoading: Story = { parameters: env({ api: reads(s, prep, { room: PENDING }) }) };
export const Recommendation: Story = { args: { path: 'deliberation/recommendation' } };
export const Withheld: Story = {
  args: { path: 'deliberation/recommendation' },
  parameters: env({ api: reads(s, prep, { room: { room: { ...room, drafts: [{ ...room.drafts[0], model: null, basis: 'None of them is her.' }] } } }) }),
};
export const Panel: Story = { args: { path: 'deliberation/panel' } };
export const Narrow: Story = { parameters: env({ api: reads(s), width: 'narrow' }) };

export const Yours: Story = { args: { path: 'deliberation/yours' } };
