import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { DomainChip } from './DomainChip';

// The composer's domain chip (kumbukumbu#72, #90): the conversation's
// domain, one picked for the next message, or none declared yet.
const meta = {
  title: 'Chat/DomainChip',
  component: DomainChip,
  args: { now: { slug: 'work', person: 'Andrew' }, known: ['work', 'health', 'writing'], picked: undefined, onPick: fn() },
} satisfies Meta<typeof DomainChip>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Current: Story = {};
export const CommonRoom: Story = { args: { now: null } };
export const PickedForNext: Story = { args: { picked: 'health' } };
export const NoneDeclared: Story = { args: { now: null, known: [] } };
