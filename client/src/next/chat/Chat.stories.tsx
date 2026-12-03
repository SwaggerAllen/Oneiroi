import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Chat } from './Chat';
import { chatApi, longMessages, session } from './storyData';
import { runnerOffline } from '../shell/runnerData';

// The conversation: her words, his, tools and system lines, the
// navigator beside it and the composer under it.
const meta = {
  title: 'Chat/Chat',
  component: Chat,
  args: { residentId: 'r1', residentName: 'Lily', onCite: fn() },
  parameters: env({ api: chatApi() }),
  decorators: [
    (Story) => (
      <div style={{ height: 720, display: 'flex', flexDirection: 'column' }}>
        <Story />
      </div>
    ),
  ],
} satisfies Meta<typeof Chat>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const Empty: Story = {
  parameters: env({ api: chatApi({ transcriptPage: { session: { ...session, domain: null }, messages: [], drew_on: {}, more: false } }) }),
};
export const Loading: Story = { parameters: env({ api: chatApi({ mainSession: PENDING }) }) };
export const FailedTurn: Story = {
  parameters: env({
    api: chatApi({ captureFailures: [{ turn_ref: 't-9', session_key: session.key, reason: 'provider: 402 insufficient credits', failed_at: new Date().toISOString() }] }),
  }),
};
export const Working: Story = {
  parameters: env({ api: chatApi(), shell: { presence: { state: 'tool', detail: 'journal_read', since: Date.now() - 6000 } } }),
};
export const LongText: Story = {
  parameters: env({ width: 'narrow', api: chatApi({ transcriptPage: { session, messages: longMessages, drew_on: {}, more: true } }) }),
};

// Her runner offline under "don't accept" (brain#158): the composer says so and sends nothing.
export const RunnerAway: Story = { parameters: env({ api: chatApi({ runtime: runnerOffline }) }) };
