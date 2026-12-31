import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Rhythm } from './Rhythm';
import { dueToday, emptyToday, missed, today } from './storyData';

const house = {
  zone: 'Europe/London',
  checkins: [{ key: 'morning', label: 'House morning', time: '07:30', last_day: null, last_thread: null, last_fired_at: null, prompt: 'What are you working on?' }],
};

const meta = { title: 'Time/Rhythm', component: Rhythm } satisfies Meta<typeof Rhythm>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { schedule: today, houseForResident: house, freeTimeMissed: [] } }) };
export const Missed: Story = { parameters: env({ api: { schedule: dueToday, houseForResident: house, freeTimeMissed: missed } }) };
export const NothingSet: Story = { parameters: env({ api: { schedule: emptyToday, houseForResident: fail(404, 'No house.') } }) };
export const Loading: Story = { parameters: env({ api: { schedule: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { schedule: fail(), houseForResident: fail() } }) };
export const Narrow: Story = { parameters: env({ api: { schedule: today, houseForResident: house }, width: 'narrow' }) };
