import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { Discard } from './Discard';

const meta = {
  title: 'Settings/Discard',
  component: Discard,
  args: { id: 'r1', name: 'Lily' },
  parameters: env({ api: { discardResident: undefined } }),
} satisfies Meta<typeof Discard>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
/** Deleting is refused once she has spoken with you; press Delete to see the refusal. */
export const Refused: Story = { parameters: env({ api: { discardResident: fail(409, 'Lily has already spoken with you.') } }) };
export const LongName: Story = { args: { name: 'Lily of the Long Valley and the Further Hills' }, parameters: env({ width: 'narrow' }) };
