import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { AddMessage } from './AddMessage';
import { doc, library } from './storyData';

const meta = {
  title: 'Records/AddMessage',
  component: AddMessage,
  args: { residentId: 'r1', onCite: () => undefined, onBack: () => undefined },
} satisfies Meta<typeof AddMessage>;
export default meta;
type Story = StoryObj<typeof meta>;

const withFolder = { ...library, kinds: [...library.kinds, { kind: 'human-correspondence', label: 'Correspondence', position: 4 }] };

/** Conversations already kept can take another message. */
export const Typical: Story = {
  parameters: env({
    api: {
      document: (_, path) => ({ content: path.endsWith('sam.md') ? '# With Sam\n\nWith Sam.\n' : '# With Ruth\n\nWith Ruth.\n' }),
      library: {
        ...withFolder,
        documents: [
          ...library.documents,
          doc({ path: 'human-correspondence/with-sam.md', kind: 'human-correspondence', title: 'With Sam' }),
          doc({ path: 'human-correspondence/with-ruth.md', kind: 'human-correspondence', title: 'With Ruth' }),
        ],
      },
    },
  }),
};

/** None yet: the first message starts a conversation. */
export const FirstConversation: Story = { parameters: env({ api: { library: withFolder } }) };
export const MissingFolder: Story = { parameters: env({ api: { library } }) };

export const Loading: Story = { parameters: env({ api: { library: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { library: fail(500) } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { library: withFolder } }) };
