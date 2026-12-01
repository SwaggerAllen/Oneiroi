import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { ImportBook } from './ImportBook';
import { books } from './storyData';

const meta = {
  title: 'Records/ImportBook',
  component: ImportBook,
  args: { residentId: 'r1', onImported: () => undefined, onBack: () => undefined },
} satisfies Meta<typeof ImportBook>;
export default meta;
type Story = StoryObj<typeof meta>;

/** Her shelf under the form: how far she has read each. */
export const Typical: Story = { parameters: env({ api: { books } }) };

export const NoBooksYet: Story = { parameters: env({ api: { books: { ...books, books: [] } } }) };

export const Loading: Story = { parameters: env({ api: { books: PENDING } }) };

/** The shelf could not be read: the form still offers the known rights. */
export const Failed: Story = { parameters: env({ api: { books: fail(500) } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { books } }) };
