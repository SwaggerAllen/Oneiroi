import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Editor } from './Editor';
import { lease, read } from './storyData';

const meta = {
  title: 'Records/Editor',
  component: Editor,
  args: { residentId: 'r1', path: 'notes/the-lake.md', onDone: () => undefined },
} satisfies Meta<typeof Editor>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { documentRead: read(), acquireLease: lease } }) };

export const Loading: Story = { parameters: env({ api: { documentRead: PENDING, acquireLease: PENDING } }) };

/** The lease could not be held: someone else is writing. */
export const LeaseRefused: Story = { parameters: env({ api: { documentRead: read(), acquireLease: fail(409, 'Lily is writing this record now.') } }) };

export const LongTextNarrow: Story = { parameters: env({ width: 'narrow', api: { documentRead: read(`${LONG}\n\n${LONG}`), acquireLease: lease } }) };
