import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { overview, queueApi } from './storyData';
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
export const Paused: Story = { parameters: at('', { ...queueApi, queue: { ...overview, paused: true, paused_at: '2026-11-30T09:00:00Z' } }) };
export const Loading: Story = { parameters: at('', { queue: PENDING }) };
export const Unreadable: Story = { parameters: at('', { queue: fail(500, 'The house queue could not be read.') }) };
export const TaskListNarrow: Story = { parameters: at('', queueApi, 'narrow') };
