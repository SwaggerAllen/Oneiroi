import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { FolderSettings } from './FolderSettings';
import { kinds, routes } from './storyData';

const meta = {
  title: 'Records/FolderSettings',
  component: FolderSettings,
  args: { residentId: 'r1', kind: 'notes', onBack: () => undefined },
} satisfies Meta<typeof FolderSettings>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { kinds, routes } }) };

/** Her proposal on this folder waits on him. */
export const ProposalWaiting: Story = { args: { kind: 'essays' }, parameters: env({ api: { kinds, routes } }) };

export const Gated: Story = { args: { kind: 'keepsakes' }, parameters: env({ api: { kinds, routes } }) };

export const Loading: Story = { parameters: env({ api: { kinds: PENDING, routes: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { kinds: fail(500), routes: fail(500) } }) };
