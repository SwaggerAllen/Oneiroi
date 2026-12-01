import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { Landing } from './Landing';

const meta = {
  title: 'Onboarding/Landing',
  component: Landing,
  args: { onInvite: fn(), onSignIn: fn() },
  parameters: env({ width: 'full' }),
} satisfies Meta<typeof Landing>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Wide: Story = {};

export const Phone: Story = { parameters: env({ width: 'phone' }) };

export const Narrow: Story = { parameters: env({ width: 'narrow' }) };
