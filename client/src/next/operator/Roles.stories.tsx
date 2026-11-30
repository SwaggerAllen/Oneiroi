import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Roles } from './Roles';
import { platform } from './storyData';

const meta = { title: 'Operator/Roles', component: Roles } satisfies Meta<typeof Roles>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { platform } }) };
export const Empty: Story = { parameters: env({ api: { platform: { ...platform, roles: [] } } }) };
export const Loading: Story = { parameters: env({ api: { platform: PENDING } }) };
export const Narrow: Story = { parameters: env({ api: { platform }, width: 'narrow' }) };
