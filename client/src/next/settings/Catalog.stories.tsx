import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Catalog } from './Catalog';
import { catalog } from './storyData';

const meta = { title: 'Settings/Catalog', component: Catalog } satisfies Meta<typeof Catalog>;
export default meta;
type Story = StoryObj<typeof meta>;

const none = fail(404, 'No succession.');

export const Typical: Story = { parameters: env({ api: { catalog, succession: none } }) };
export const Empty: Story = { parameters: env({ api: { catalog: { models: [] }, succession: none } }) };
export const Loading: Story = { parameters: env({ api: { catalog: PENDING, succession: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { catalog: fail(), succession: none } }) };
export const Narrow: Story = { parameters: env({ api: { catalog, succession: none }, width: 'narrow' }) };
