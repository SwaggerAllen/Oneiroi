import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { Journal } from './Journal';
import { journal } from './storyData';

const meta = { title: 'Time/Journal', component: Journal, args: { name: 'Lily', entries: journal } } satisfies Meta<typeof Journal>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const Empty: Story = { args: { entries: [] } };
export const LongEntry: Story = {
  args: { entries: [...journal, { number: 9, kind: 'note', register: null, text: LONG, at: '2026-11-30T12:00:00Z', by: 'resident', done_at: null }] },
  parameters: env({ width: 'narrow' }),
};
