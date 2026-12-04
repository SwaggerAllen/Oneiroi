import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { Composer } from './Composer';

// The one thread composer (client#18): the house's box alone, and a
// succession's step thread with its Send to.
const meta: Meta<typeof Composer> = {
  title: 'House/Composer',
  component: Composer,
  args: {
    label: 'Reply in the thread',
    wordsLabel: 'Your reply',
    placeholder: 'Reply in “The herons”',
    sendLabel: 'Reply',
    send: () => Promise.resolve(),
    draft: 'story|thread',
  },
  parameters: env({}),
};
export default meta;
type Story = StoryObj<typeof meta>;

const recipients = [
  { id: 'r1', name: 'Lily', role: 'resident' as const },
  { id: 'r2', name: 'Scarlett', role: 'judge' as const },
];

export const House: Story = {};
export const SendToAll: Story = {
  args: { label: 'Send in the pool', wordsLabel: 'Your message', sendLabel: 'Send', recipients, placeholder: (to) => (to ? `To ${to.name}, in the pool` : 'Say something in the pool') },
};
export const SendToNarrow: Story = { ...SendToAll, parameters: env({ width: 'narrow' }) };
export const Refused: Story = { args: { send: () => Promise.reject(new Error('The thread is closed.')) } };
