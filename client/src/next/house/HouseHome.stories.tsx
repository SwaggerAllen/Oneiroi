import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { HouseHome } from './HouseHome';
import { houseApi } from './storyData';

// The house as a subject: the shell with its four tabs. No socket in a
// story (LiveContext is null), so nothing joins the house's channel.
const meta = { title: 'House/Home', component: HouseHome } satisfies Meta<typeof HouseHome>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Threads: Story = { parameters: env({ subject: HOUSE, api: houseApi, shell: { connection: 'connected' } }) };
export const Charter: Story = { parameters: env({ subject: HOUSE, api: houseApi, shell: { connection: 'connected' }, hash: '#/house/charter' }) };
export const Time: Story = { parameters: env({ subject: HOUSE, api: houseApi, shell: { connection: 'connected' }, hash: '#/house/time' }) };
export const Offline: Story = { parameters: env({ subject: HOUSE, api: houseApi, shell: { connection: 'offline', offlineSince: Date.now() - 30_000 } }) };
