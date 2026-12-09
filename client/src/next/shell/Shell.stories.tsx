import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { me } from '../../stories/data';
import { env } from '../../stories/env';
import type { Tab } from '../state/routes';
import { Shell } from './Shell';
import { residents, unread } from './storyData';
import { queueApi } from '../house/storyData';

// The whole shell around placeholder tabs: each tab's own screens have
// their own stories (Chat/…, Records/…, Time/…, Soul/…).
const placeholder = (tab: Tab, path: string) => (
  <div style={{ padding: 24, opacity: 0.6 }}>
    The {tab} tab{path ? ` at ${path}` : ''}.
  </div>
);

const connected = { connection: 'connected' as const, presence: { state: 'idle' as const, lastReply: '2026-11-30T09:40:00Z' } };
const api = { me, residents, unread };

const meta = {
  title: 'Shell/Shell',
  component: Shell,
  args: { residentId: 'r1', residentName: 'Lily', waiting: 2, onReconnect: fn(), renderTab: placeholder },
  parameters: env({ api, shell: connected }),
} satisfies Meta<typeof Shell>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Chat: Story = {};

export const Records: Story = { parameters: env({ api, shell: connected, hash: '#/r/lily/records' }) };

export const Failing: Story = { args: { waiting: 5, failing: true } };

export const Offline: Story = { parameters: env({ api, shell: { connection: 'offline', offlineSince: Date.now() - 5000, presence: { state: 'idle' } } }) };

export const NewBuild: Story = { parameters: env({ api, shell: { ...connected, newBuild: true } }) };

/** The house's shell: the charter in the soul's place, the house's search. */
export const House: Story = { args: { residentId: 'house', residentName: 'The house', house: true } };

export const Narrow: Story = { parameters: env({ width: 'narrow', api, shell: connected }) };

export const Wide: Story = { parameters: env({ width: 'wide', api, shell: connected }) };

// Work's shell (client#33): its header and its own four tabs on every Work page, the task's, an activity's and a document's too.
const WORK = { id: 'work', slug: 'work', name: 'Work', kind: 'work' as const };
const work = (hash: string) => env({ api: { ...queueApi, residents }, shell: connected, subject: WORK, hash });
export const WorkBacklog: Story = { args: { residentId: 'work', residentName: 'Work', renderTab: undefined }, parameters: work('#/work') };
export const WorkTask: Story = { args: { residentId: 'work', residentName: 'Work', renderTab: undefined }, parameters: work('#/work/task/1') };
export const WorkActivity: Story = { args: { residentId: 'work', residentName: 'Work', renderTab: undefined }, parameters: work('#/work/task/1/act/1.2') };
export const WorkDocument: Story = { args: { residentId: 'work', residentName: 'Work', renderTab: undefined }, parameters: work('#/work/doc/house/rookery:doc/plans/week.md') };
export const WorkChat: Story = { args: { residentId: 'work', residentName: 'Work', renderTab: undefined }, parameters: work('#/work/chat?task=1') };
