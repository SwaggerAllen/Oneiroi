import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { SettingsPage } from './SettingsPage';
import { typicalApi } from './storyData';

// The page frame around each section; the sections' own states are in
// their own story files. Work and Succession are storied under House
// and Succession, where their data lives.
const meta = {
  title: 'Settings/SettingsPage',
  component: SettingsPage,
  args: { section: 'ledger', onBack: () => undefined },
  argTypes: { section: { control: 'select', options: ['ledger', 'kinds', 'connections', 'notifications', 'regression', 'backups', 'presence', 'delete'] } },
  parameters: env({ api: typicalApi }),
} satisfies Meta<typeof SettingsPage>;
export default meta;
type Story = StoryObj<typeof meta>;

export const LedgerSection: Story = {};
export const KindsSection: Story = { args: { section: 'kinds' } };
export const ConnectionsSection: Story = { args: { section: 'connections' } };
export const NotificationsSection: Story = { args: { section: 'notifications' } };
export const RegressionSection: Story = { args: { section: 'regression' } };
export const BackupsSection: Story = { args: { section: 'backups' } };
export const PresenceSection: Story = { args: { section: 'presence' } };
export const DeleteSection: Story = { args: { section: 'delete' } };
export const Narrow: Story = { args: { section: 'connections' }, parameters: env({ api: typicalApi, width: 'narrow' }) };
