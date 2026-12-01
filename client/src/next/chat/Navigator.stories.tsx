import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Navigator } from './Navigator';
import { chatApi } from './storyData';

// The last two weeks as a rail: scenes as bands, bookmarks as points,
// the reader's place as a ring. Shown beside a tall box, as in the chat.
const meta = {
  title: 'Chat/Navigator',
  component: Navigator,
  args: { residentId: 'r1', placeAt: new Date(Date.now() - 2 * 86_400_000).toISOString(), onJump: fn() },
  parameters: env({ api: chatApi() }),
  decorators: [
    (Story) => (
      <div style={{ height: 560, display: 'flex', justifyContent: 'flex-end' }}>
        <Story />
      </div>
    ),
  ],
} satisfies Meta<typeof Navigator>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const NoPlace: Story = { args: { placeAt: null } };
export const Empty: Story = { parameters: env({ api: chatApi({ scenes: { days: [] }, bookmarksPage: { bookmarks: [], more: false } }) }) };
export const Loading: Story = { parameters: env({ api: { scenes: PENDING, bookmarksPage: PENDING } }) };
