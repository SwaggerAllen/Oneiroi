import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { TaskGates, TemplateGates } from './Gates';
import { gatedTaskPage, influencerTaskPage, pluggedOverview, pluginApi, residentGateSheet, residentOverview, settingsHidden } from './pluginStoryData';
import { ActivityPage, TaskPage } from './TaskPage';

// Task #150's gates (sunna/queue#29, #30): Change gates… on a task and a
// template, the drop sheet with a plugin's consequence (xenia#29), and an
// activity's plugin, suggestion and settings (sunna/queue#27, #36).
const names = { 'witness:a1': 'Andrew', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Gates', component: TaskGates, args: { number: 1, page: gatedTaskPage, names, overview: pluggedOverview, startOpen: true } } satisfies Meta<typeof TaskGates>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = pluginApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: '#/work/task/1' });

export const OnATask: Story = { parameters: on() };
export const Closed: Story = { args: { startOpen: false }, parameters: on() };
export const InfluencerDrop: Story = { args: { number: 7, page: influencerTaskPage }, parameters: on({ ...pluginApi, queueTask: influencerTaskPage }) };
export const DropRefused: Story = { args: { number: 7, page: influencerTaskPage }, parameters: on({ ...pluginApi, queueGate: fail(422, "7.2 already approved; reopen it to change it") }) };
export const AsAResident: Story = { args: { page: { ...gatedTaskPage, gates: residentGateSheet }, overview: residentOverview }, parameters: on() };
export const Narrow: Story = { parameters: on(pluginApi, 'narrow') };
// Every row the sheet draws: decided, active, waived, skipped, ran, and a drop with Add a gate here.
export const OnATemplate: Story = { parameters: on(), render: (a) => <TemplateGates name="influencer-day" names={a.names} overview={a.overview} /> };

// The task page and a step: the plugin, its suggested review as advice, its settings, a scheduled task's schedule.
export const TaskPageWithGates: Story = { parameters: on(), render: (a) => <TaskPage number={1} names={a.names} overview={a.overview} /> };
export const ScheduledTaskPage: Story = { parameters: on({ ...pluginApi, queueTask: influencerTaskPage }), render: (a) => <TaskPage number={7} names={a.names} overview={a.overview} /> };
export const StepWithPlugin: Story = { parameters: on(), render: (a) => <ActivityPage number={1} actId="1.1" names={a.names} overview={a.overview} /> };
export const SettingsHidden: Story = { parameters: on({ ...pluginApi, queueTask: settingsHidden }), render: (a) => <ActivityPage number={1} actId="1.1" names={a.names} overview={residentOverview} /> };
