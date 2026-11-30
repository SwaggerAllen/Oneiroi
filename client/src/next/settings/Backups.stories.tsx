import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Backups } from './Backups';
import { failingApi, record, typicalApi } from './storyData';

const meta = { title: 'Settings/Backups', component: Backups } satisfies Meta<typeof Backups>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: typicalApi }) };
export const NothingSetUp: Story = {
  parameters: env({ api: { ...typicalApi, resident: { ...record, remote: null, last_backup: { at: null, sequence: null, root: null, commit: null } }, gitea: null, reports: { reports: [], strikes: [] } } }),
};
export const Loading: Story = { parameters: env({ api: { resident: PENDING, reports: PENDING, gitea: PENDING } }) };
export const Failed: Story = { parameters: env({ api: failingApi }) };
export const Narrow: Story = { parameters: env({ api: typicalApi, width: 'narrow' }) };
