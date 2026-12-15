import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { Reacts } from './Reacts';
import { chatApi } from './storyData';

// The reacts on a message, and the menu to add his on hers.
const meta = {
  title: 'Chat/Reacts',
  component: Reacts,
  args: { residentId: 'r1', sessionKey: 'main-1', turnRef: 't-2', residentName: 'Lily', canReact: true, reacts: [{ turn_ref: 't-2', emoji: '🌿', by: 'witness' }] },
  parameters: env({ api: chatApi() }),
} satisfies Meta<typeof Reacts>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OnHers: Story = {};
export const None: Story = { args: { reacts: [] } };
export const OnYours: Story = { args: { canReact: false, reacts: [{ turn_ref: 't-1', emoji: '🔥', by: 'resident' }] } };
export const Many: Story = {
  args: { reacts: ['🌿', '🔥', '🌿', '🫖'].map((emoji, i) => ({ turn_ref: 't-2', emoji, by: i % 2 ? 'resident' : 'witness' })) },
  parameters: env({ api: chatApi(), width: 'narrow' }),
};
// A glyph the vocabulary lacks shows bare, beside a glossed one.
export const BareAndGlossed: Story = {
  args: { canReact: false, reacts: [{ turn_ref: 't-2', emoji: '🌿', by: 'witness' }, { turn_ref: 't-2', emoji: '🦉', by: 'witness' }] },
};
