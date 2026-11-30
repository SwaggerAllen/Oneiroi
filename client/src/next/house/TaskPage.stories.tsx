import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { ActivityPage, NewActivityPage, TaskPage } from './TaskPage';
import { overview, queueApi, taskPage } from './storyData';

// A task's page, an activity's, and a new activity's.
const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Task', component: TaskPage, args: { number: 1, names, overview } } satisfies Meta<typeof TaskPage>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = queueApi, width?: 'narrow') => env({ subject: HOUSE, api, width, shell: { page: 'queue', pagePath: 'task/1' } });

export const Typical: Story = { parameters: on() };
export const Complete: Story = { parameters: on({ ...queueApi, queueTask: { ...taskPage, task: { ...taskPage.task, status: 'complete', open_layer: null, completed_at: '2026-11-30T09:00:00Z' } } }) };
export const Loading: Story = { parameters: on({ queueTask: PENDING }) };
export const Unreadable: Story = { parameters: on({ queueTask: fail(404, 'No such task.') }) };
export const LongNarrow: Story = {
  parameters: on({ ...queueApi, queueTask: { ...taskPage, task: { ...taskPage.task, title: LONG.slice(0, 140), outcome: LONG } } }, 'narrow'),
};

export const Activity: Story = { parameters: on(), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const NewActivity: Story = { parameters: on(), render: (a) => <NewActivityPage {...a} /> };
