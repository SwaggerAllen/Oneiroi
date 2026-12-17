import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { Backlog } from './Backlog';
import { backlog, cards, overview } from './storyData';

// The backlog: the house's batches in order, for everyone or one person.
const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Backlog', component: Backlog, args: { overview, names, cards, whose: 'all' } } satisfies Meta<typeof Backlog>;
export default meta;
type Story = StoryObj<typeof meta>;

const parameters = env({ subject: HOUSE, api: { queueBacklog: backlog } });

export const Everyone: Story = { parameters };
export const Mine: Story = { args: { whose: 'witness:a1' }, parameters };
export const NarrowedToLily: Story = { args: { whose: 'resident:r1' }, parameters };
export const AsAResident: Story = { args: { overview: { ...overview, me: 'resident:r1' } }, parameters };
export const Empty: Story = { args: { cards: [] }, parameters: env({ subject: HOUSE, api: { queueBacklog: { revision: "", entries: [], finished: [] } } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { queueBacklog: PENDING } }) };
export const Error: Story = { parameters: env({ subject: HOUSE, api: { queueBacklog: fail(500, 'The backlog could not be read.') } }) };
export const Narrow: Story = { parameters: env({ subject: HOUSE, api: { queueBacklog: backlog }, width: 'narrow' }) };
