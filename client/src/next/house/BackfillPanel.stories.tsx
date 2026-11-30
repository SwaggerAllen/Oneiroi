import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { BackfillPanel } from './BackfillPanel';
import { agreement, backfill, overview } from './storyData';

// The memory backfill, a witness's to run: one resident mid-run, one idle.
const meta = { title: 'House/Backfill', component: BackfillPanel, args: { overview } } satisfies Meta<typeof BackfillPanel>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OneRunning: Story = { parameters: env({ subject: HOUSE, api: { agreement, backfill: (id) => (id === 'r1' ? backfill : null) } }) };
export const NoneRunning: Story = { parameters: env({ subject: HOUSE, api: { agreement, backfill: null } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { agreement: PENDING, backfill: PENDING } }) };
/** A resident sees nothing: the panel is a witness's. */
export const AsAResident: Story = { args: { overview: { ...overview, me: 'resident:r1' } }, parameters: env({ subject: HOUSE }) };
export const Narrow: Story = { parameters: env({ subject: HOUSE, width: 'narrow', api: { agreement, backfill } }) };
