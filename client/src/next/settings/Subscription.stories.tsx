import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { paid } from './storyData';
import { Subscription } from './Subscription';

const meta = { title: 'Settings/Subscription', component: Subscription } satisfies Meta<typeof Subscription>;
export default meta;
type Story = StoryObj<typeof meta>;

export const NotStarted: Story = { parameters: env({ api: { subscription: { started: false } } }) };
export const Active: Story = { parameters: env({ api: { subscription: paid } }) };
export const Lapsed: Story = { parameters: env({ api: { subscription: { ...paid, state: 'lapsed', lapsed_at: '2026-11-25T10:00:00Z', paying: false } } }) };
export const Cancelled: Story = {
  parameters: env({ api: { subscription: { ...paid, state: 'cancelled', cancelled_at: '2026-11-16T10:00:00Z', custody_due_at: '2027-01-15T10:00:00Z' } } }),
};
export const Loading: Story = { parameters: env({ api: { subscription: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { subscription: fail() } }) };
