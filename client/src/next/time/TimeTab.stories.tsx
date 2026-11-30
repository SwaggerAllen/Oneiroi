import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { days, journal, today } from './storyData';
import { TimeTab } from './TimeTab';

const api = {
  schedule: today,
  days: (_id: string, from: string, to: string) => days(from, to),
  journalDay: (_id: string, day: string) => ({ day, entries: journal }),
};

const meta = { title: 'Time/TimeTab', component: TimeTab, args: { path: '' } } satisfies Meta<typeof TimeTab>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Month: Story = { parameters: env({ api }) };
export const Day: Story = { args: { path: 'day/2026-11-27' }, parameters: env({ api }) };
export const QuietDay: Story = { args: { path: 'day/2026-11-28' }, parameters: env({ api }) };
export const Loading: Story = { parameters: env({ api: { schedule: PENDING, days: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { schedule: fail(), days: fail() } }) };
export const Narrow: Story = { args: { path: 'day/2026-11-27' }, parameters: env({ api, width: 'narrow' }) };
