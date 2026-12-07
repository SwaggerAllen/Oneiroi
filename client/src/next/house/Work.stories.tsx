import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { householdRunsSet, oldServer, overview, pausedHere, queueApi, taskPageRunning, twoRuns } from './storyData';
import { HouseWork } from './Work';

// Work, the house queue (#/work/…, client#30): each page is a path under
// it, set here as the store's pagePath, so every route has its story.
const meta = { title: 'House/Work', component: HouseWork } satisfies Meta<typeof HouseWork>;
export default meta;
type Story = StoryObj<typeof meta>;

const at = (pagePath: string, api = queueApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: `#/work/${pagePath}` });

export const TaskList: Story = { parameters: at('') };
export const ATask: Story = { parameters: at('task/1') };
export const AnActivity: Story = { parameters: at('task/1/act/1.2') };
export const NewActivity: Story = { parameters: at('task/1/new') };
export const NewTask: Story = { parameters: at('new') };
// Who holds what (sunna#150): a template held by roles, each choice Automatic until changed.
const byRoles = {
  name: 'doc-to-pr',
  title: 'A document to a pull request',
  defined_at: '2026-12-01T10:00:00Z',
  layers: [
    [{ name: 'Draft the behavior proposal', type: 'draft', role: 'author', artifact: 'design' }],
    [{ name: 'Resident behavior review', type: 'review', role: 'peer', artifact: 'design' }],
    [{ name: 'Final behavior review', type: 'review', role: 'witness', artifact: 'design' }],
    [{ name: 'Implement with maintained docs', type: 'implement', role: 'builder', artifact: 'pr' }],
  ],
};
export const NewTaskWhoHoldsWhat: Story = { parameters: at('new', { ...queueApi, queue: { ...overview, me: 'resident:r1', templates: [byRoles, ...overview.templates] } }) };
export const ATemplate: Story = { parameters: at('template/essay') };
export const ATemplateActivity: Story = { parameters: at('template/essay/act/2.1') };
export const TheDocumentScreen: Story = { parameters: at('doc/house/rookery:doc/plans/week.md') };
export const AsAResident: Story = { parameters: at('', { ...queueApi, queue: { ...overview, me: 'resident:r1' } }) };
export const NothingQueued: Story = {
  parameters: at('', { ...queueApi, queue: { ...overview, tasks: [], templates: [] }, queueActivities: [], queueBacklog: { entries: [], finished: [] } }),
};
// The household's M (sunna#179), set by its witness on the Work screen; a resident reads it.
export const HouseholdRunsSet: Story = { parameters: at('', { ...queueApi, queue: householdRunsSet }) };
export const HouseholdRunsAsResident: Story = { parameters: at('', { ...queueApi, queue: { ...householdRunsSet, me: 'resident:r1' } }) };
export const HouseholdRunsRefused: Story = { parameters: at('', { ...queueApi, setHouseholdRuns: fail(422, 'A household\'s M below its resident count: 2.') }) };
export const Paused: Story = { parameters: at('', { ...queueApi, queue: { ...overview, paused: true, paused_at: '2026-11-30T09:00:00Z' } }) };
export const Loading: Story = { parameters: at('', { queue: PENDING }) };
export const Unreadable: Story = { parameters: at('', { queue: fail(500, 'The house queue could not be read.') }) };
export const TaskListNarrow: Story = { parameters: at('', queueApi, 'narrow') };
// Her line holding two runs (sunna#169): the task page names the run that holds its step by its title.
export const ATaskTwoRunsLive: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: twoRuns }) };
export const ATaskItsRunPausedStale: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: pausedHere }) };
// A server from before task 27: its one run from `running_*`.
export const ATaskOldServer: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: oldServer }) };
