import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Queue } from './Queue';
import { closed, item } from './storyData';

const meta = { title: 'Operator/Queue', component: Queue } satisfies Meta<typeof Queue>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {
  parameters: env({
    api: { operatorQueue: { open: [item, { ...item, number: 13, what: 'Review the backfill cost', why: null, links: [], raised_by: 'platform' }], closed: [closed] } },
  }),
};
export const Empty: Story = { parameters: env({ api: { operatorQueue: { open: [], closed: [] } } }) };
export const Loading: Story = { parameters: env({ api: { operatorQueue: PENDING } }) };
export const LongTextNarrow: Story = {
  parameters: env({ api: { operatorQueue: { open: [{ ...item, what: LONG, why: LONG }], closed: [] } }, width: 'narrow' }),
};
