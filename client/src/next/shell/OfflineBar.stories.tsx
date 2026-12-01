import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { OfflineBar } from './OfflineBar';

// The bar shows once an outage outlasts its two-second grace; these
// outages began five seconds before the story, so it shows at once.
const meta = {
  title: 'Shell/OfflineBar',
  component: OfflineBar,
  args: { onReconnect: fn() },
  parameters: env({ shell: { connection: 'offline', offlineSince: Date.now() - 5000 } }),
} satisfies Meta<typeof OfflineBar>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Offline: Story = {};

export const Reconnecting: Story = { parameters: env({ shell: { connection: 'connecting', offlineSince: Date.now() - 5000 } }) };

/** Connected: the bar draws nothing. */
export const Connected: Story = { parameters: env({ shell: { connection: 'connected', offlineSince: null } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', shell: { connection: 'offline', offlineSince: Date.now() - 5000 } }) };
