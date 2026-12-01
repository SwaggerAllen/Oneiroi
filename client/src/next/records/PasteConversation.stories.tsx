import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { PasteConversation } from './PasteConversation';
import { doc, library } from './storyData';

const meta = {
  title: 'Records/PasteConversation',
  component: PasteConversation,
  args: { residentId: 'r1', onAdded: () => undefined, onBack: () => undefined },
} satisfies Meta<typeof PasteConversation>;
export default meta;
type Story = StoryObj<typeof meta>;

/** Conversations already kept: a paste can add to one. */
export const Typical: Story = {
  parameters: env({
    api: {
      library: {
        ...library,
        kinds: [...library.kinds, { kind: 'human-correspondence', label: 'Correspondence', position: 4 }],
        documents: [
          ...library.documents,
          doc({ path: 'human-correspondence/with-sam.md', kind: 'human-correspondence', title: 'With Sam' }),
          doc({ path: 'human-correspondence/with-ruth.md', kind: 'human-correspondence', title: 'With Ruth' }),
        ],
      },
    },
  }),
};

/** None yet: a paste starts a new one. */
export const FirstConversation: Story = { parameters: env({ api: { library } }) };

export const Loading: Story = { parameters: env({ api: { library: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { library: fail(500) } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { library } }) };
