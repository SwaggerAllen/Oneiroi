import type { Meta, StoryObj } from '@storybook/react-vite';
import { me } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { AddDocument } from './AddDocument';

const meta = {
  title: 'Records/AddDocument',
  component: AddDocument,
  args: { residentId: 'r1', onAdded: () => undefined, onBack: () => undefined },
} satisfies Meta<typeof AddDocument>;
export default meta;
type Story = StoryObj<typeof meta>;

/** He has a name-folder: the form to write a record. */
export const Typical: Story = { parameters: env({ api: { me: { ...me, folder: 'andrew' } } }) };

/** No name yet: he is asked for one first. */
export const NoName: Story = { parameters: env({ api: { me: { ...me, folder: null } } }) };

/** Into the house's repository rather than hers. */
export const House: Story = { args: { house: true }, parameters: env({ api: { me: { ...me, folder: 'andrew' } } }) };

export const Loading: Story = { parameters: env({ api: { me: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { me: fail(500) } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { me: { ...me, folder: 'andrew' } } }) };
