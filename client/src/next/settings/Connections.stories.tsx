import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Connections } from './Connections';
import { emptyLedger, failingApi, typicalApi, witness } from './storyData';

const meta = { title: 'Settings/Connections', component: Connections } satisfies Meta<typeof Connections>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Operator: Story = { parameters: env({ api: typicalApi }) };
export const Witness: Story = { parameters: env({ api: { ...typicalApi, me: { ...witness, roles: [] } } }) };
export const NothingConnected: Story = {
  parameters: env({
    api: {
      ...typicalApi,
      me: { ...witness, roles: [], key: { present: false }, github: { present: false, stored_at: null } },
      ledger: emptyLedger,
      adapters: [],
      research: [],
      reader: { scrape: [], research: [], set_at: null },
      routes: { routes: [], runs: [], profiles: [], landing: [] },
    },
  }),
};
export const Loading: Story = { parameters: env({ api: { me: PENDING } }) };
export const Failed: Story = { parameters: env({ api: failingApi }) };
export const Narrow: Story = { parameters: env({ api: typicalApi, width: 'narrow' }) };
