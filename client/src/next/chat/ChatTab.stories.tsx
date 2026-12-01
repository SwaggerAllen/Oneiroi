import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { ChatTab } from './ChatTab';
import { chatApi } from './storyData';

// The Chat tab: Conversation | Sessions | Mail, over the peek.
const api = chatApi({ correspondence: [], replies: [], blocks: [], letterAddresses: ['Free time', 'house'] });

const meta = {
  title: 'Chat/ChatTab',
  component: ChatTab,
  args: { residentId: 'r1', residentName: 'Lily', path: '' },
  parameters: env({ api }),
  decorators: [
    (Story) => (
      <div style={{ height: 760, display: 'flex', flexDirection: 'column' }}>
        <Story />
      </div>
    ),
  ],
} satisfies Meta<typeof ChatTab>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Conversation: Story = {};
export const Mail: Story = { args: { path: 'mail' } };
export const Narrow: Story = { parameters: env({ api, width: 'narrow' }) };
