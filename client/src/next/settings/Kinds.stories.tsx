import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Kinds } from './Kinds';
import { kinds, routes } from './storyData';

const meta = { title: 'Settings/Kinds', component: Kinds } satisfies Meta<typeof Kinds>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { kinds, routes } }) };
export const Empty: Story = { parameters: env({ api: { kinds: { kinds: [], proposals: [] }, routes: { routes: [], runs: [], profiles: [], landing: [] } } }) };
export const Loading: Story = { parameters: env({ api: { kinds: PENDING, routes: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { kinds: fail(), routes: fail() } }) };
export const Narrow: Story = { parameters: env({ api: { kinds, routes }, width: 'narrow' }) };
