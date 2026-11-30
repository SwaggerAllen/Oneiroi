import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { Charter } from './Charter';
import { contract, houseApi, shelf } from './storyData';

// The house's soul tab: the contract in force, its members and ballots.
const meta = { title: 'House/Charter', component: Charter } satisfies Meta<typeof Charter>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ subject: HOUSE, api: houseApi }) };
export const Unfounded: Story = {
  parameters: env({ subject: HOUSE, api: { ...houseApi, householdContract: { ...contract, in_force: null, versions: [], ballots: [] }, householdShelf: { ...shelf, slug: null } } }),
};
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdContract: PENDING } }) };
export const Error: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdContract: fail(500, 'The charter could not be read.') } }) };
export const LongProseNarrow: Story = {
  parameters: env({
    subject: HOUSE,
    width: 'narrow',
    api: { ...houseApi, householdContract: { ...contract, in_force: contract.in_force && { ...contract.in_force, prose: `${LONG}\n\n${LONG}`, rules: [LONG] } } },
  }),
};
