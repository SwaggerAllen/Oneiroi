import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { ActivityPage, NewActivityPage, TaskPage } from './TaskPage';
import { escalatedTaskPage, overview, queueApi, rangeDiffTaskPage, resetTaskPage, resolveTaskPage, taskPage, waivedTaskPage } from './storyData';

// A task's page, an activity's, and a new activity's.
const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Task', component: TaskPage, args: { number: 1, names, overview } } satisfies Meta<typeof TaskPage>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = queueApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: '#/work/task/1' });

export const Typical: Story = { parameters: on() };
export const Complete: Story = { parameters: on({ ...queueApi, queueTask: { ...taskPage, task: { ...taskPage.task, status: 'complete', open_layer: null, completed_at: '2026-11-30T09:00:00Z' } } }) };
export const Loading: Story = { parameters: on({ queueTask: PENDING }) };
export const Unreadable: Story = { parameters: on({ queueTask: fail(404, 'No such task.') }) };
export const LongNarrow: Story = {
  parameters: on({ ...queueApi, queueTask: { ...taskPage, task: { ...taskPage.task, title: LONG.slice(0, 140), outcome: LONG } } }, 'narrow'),
};

export const Activity: Story = { parameters: on(), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const NewActivity: Story = { parameters: on(), render: (a) => <NewActivityPage {...a} /> };

// A review waived under a standing waiver (sunna#180, #181), and a merge's review the platform holds (sunna#182).
export const Waived: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }) };
export const WaivedActivity: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const MergeHeld: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }), render: (a) => <ActivityPage {...a} actId="1.3" /> };

// Resolve conflicts, the merge pass and the reset buttons (task #56: sunna#198 to #207).
export const MergePass: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }) };
export const MergePassNarrow: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }, 'narrow') };
export const Escalated: Story = { parameters: on({ ...queueApi, queueTask: escalatedTaskPage }) };
export const ResolveConflictsStep: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const RangeDiffReview: Story = { parameters: on({ ...queueApi, queueTask: rangeDiffTaskPage }), render: (a) => <ActivityPage {...a} actId="1.4" /> };
export const AfterDocumentReset: Story = { parameters: on({ ...queueApi, queueTask: resetTaskPage }) };
export const CancelledStep: Story = { parameters: on({ ...queueApi, queueTask: resetTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const ResetRefused: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage, queueResetTemplate: fail(422, '1.1 done: the task has started, so it is not reset onto the current template.') }) };
