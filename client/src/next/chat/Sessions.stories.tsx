import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Sessions } from './Sessions';
import { chatApi, schedule, session } from './storyData';

// What runs now, what is planned, and today's conversations.
const now = new Date().toISOString();
const freeTime = { ...session, key: 'ft-1', kind: 'free_time', title: 'Free time', turns: 14, last_turn_at: now };
const code = { ...session, key: 'cc-1', kind: 'adapter', title: 'Claude Code', place: 'oneiroi/client', turns: 88, last_turn_at: new Date(Date.now() - 3600_000).toISOString() };

const meta = {
  title: 'Chat/Sessions',
  component: Sessions,
  args: { residentId: 'r1', onConversation: fn() },
  parameters: env({ api: chatApi({ sessions: [session, freeTime, code] }) }),
} satisfies Meta<typeof Sessions>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const MainRunning: Story = {
  parameters: env({ api: chatApi({ sessions: [session, code] }), shell: { presence: { state: 'writing', since: Date.now() - 8000 } } }),
};
// A work session (client#43) opens into its task's entry in Work's Chat.
const work = { ...session, key: 'work-1-r1', kind: 'work', title: 'Work · #1', turns: 6, last_turn_at: new Date(Date.now() - 2 * 60_000).toISOString() };
export const AWorkSession: Story = { parameters: env({ api: chatApi({ sessions: [session, work] }) }) };
export const Empty: Story = { parameters: env({ api: chatApi({ sessions: [], schedule: schedule(false) }) }) };
export const Loading: Story = { parameters: env({ api: { sessions: PENDING, schedule: PENDING } }) };
export const LongTitles: Story = {
  parameters: env({
    width: 'narrow',
    api: chatApi({ sessions: [{ ...code, title: 'A conversation with a title long enough to wrap twice on a narrow phone', place: 'a/deeply/nested/place/in/a/repository' }] }),
  }),
};
