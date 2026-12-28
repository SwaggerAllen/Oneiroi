import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { ScheduleSheet, TemplateSchedules } from './Schedules';
import { pluggedOverview, pluginApi, schedules } from './pluginStoryData';

// Schedules that name a template (sunna/checkins#3, #6; screen:next-time).
const meta = { title: 'House/Schedules', component: TemplateSchedules } satisfies Meta<typeof TemplateSchedules>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = pluginApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: '#/time' });

export const Listed: Story = { parameters: on() };
export const None: Story = { parameters: on({ ...pluginApi, templateSchedules: { zone: 'America/Los_Angeles', schedules: [] } }) };
export const Narrow: Story = { parameters: on(pluginApi, 'narrow') };
export const NewSchedule: Story = { parameters: on(), render: () => <ScheduleSheet overview={pluggedOverview} onDone={() => undefined} /> };
export const ChangeInfluencer: Story = { parameters: on(), render: () => <ScheduleSheet overview={pluggedOverview} s={schedules.schedules[0]} onDone={() => undefined} /> };
// The house's check-in: each resident's own words for her reply (sunna/queue#36).
export const ChangeHouseSettings: Story = { parameters: on(), render: () => <ScheduleSheet overview={pluggedOverview} s={schedules.schedules[1]} onDone={() => undefined} /> };
export const SettingRefused: Story = {
  parameters: on({ ...pluginApi, setTemplateSchedule: fail(422, "house-checkin: step 2.1 has no setting tone: its plugin's are name, label, words, parts") }),
  render: () => <ScheduleSheet overview={pluggedOverview} s={schedules.schedules[1]} onDone={() => undefined} />,
};
export const HolderRefused: Story = {
  parameters: on({ ...pluginApi, setTemplateSchedule: fail(422, "doc-to-pr's step 2.1 (decision-transfer) resolves to nobody: name its builder on the schedule.") }),
  render: () => <ScheduleSheet overview={pluggedOverview} onDone={() => undefined} />,
};
