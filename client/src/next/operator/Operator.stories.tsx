import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { Operator } from './Operator';
import { closed, item, platform } from './storyData';

// The operator shell at #/operator; it opens on the queue tab. Each
// tab's own states are in its own story file.
const meta = { title: 'Operator/Operator', component: Operator } satisfies Meta<typeof Operator>;
export default meta;
type Story = StoryObj<typeof meta>;

const api = {
  platform,
  operatorQueue: { open: [item], closed: [closed] },
  opsFailures: { failures: [], discarded_jobs: [] },
  heartbeats: [],
};

export const Typical: Story = { parameters: env({ api, width: 'wide' }) };
export const Phone: Story = { parameters: env({ api }) };
export const Refused: Story = { parameters: env({ api: { operatorQueue: fail(403, 'Platform roles only.') }, width: 'wide' }) };
