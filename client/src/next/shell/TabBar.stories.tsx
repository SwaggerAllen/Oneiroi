import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { TabBar } from './TabBar';

const meta = {
  title: 'Shell/TabBar',
  component: TabBar,
  args: { active: 'chat', onSelect: fn() },
  argTypes: { active: { control: 'inline-radio', options: ['chat', 'time', 'records', 'soul'] } },
} satisfies Meta<typeof TabBar>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Chat: Story = {};

export const Records: Story = { args: { active: 'records' } };

/** The house's tabs: its soul is its charter. */
export const House: Story = { args: { active: 'soul', house: true } };

export const Narrow: Story = { args: { active: 'time' }, parameters: env({ width: 'narrow' }) };
