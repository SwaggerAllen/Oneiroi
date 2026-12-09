import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { OnYourComputer } from './OnYourComputer';
import { adapters } from './storyData';

const meta = { title: 'Settings/OnYourComputer', component: OnYourComputer } satisfies Meta<typeof OnYourComputer>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Registered: Story = { parameters: env({ api: { adapters } }) };
export const NoneYet: Story = { parameters: env({ api: { adapters: [] } }) };
export const Revoked: Story = { parameters: env({ api: { adapters: adapters.map((a) => ({ ...a, revoked_at: '2026-11-28T10:00:00Z' })) } }) };
export const Loading: Story = { parameters: env({ api: { adapters: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { adapters: fail() } }) };
export const Narrow: Story = { parameters: env({ api: { adapters }, width: 'narrow' }) };
