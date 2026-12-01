import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { Invites } from './Invites';
import { defaults, invites } from './storyData';

const meta = { title: 'Operator/Invites', component: Invites } satisfies Meta<typeof Invites>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { invites: { invites, defaults } } }) };
export const Empty: Story = { parameters: env({ api: { invites: { invites: [], defaults } } }) };
export const Loading: Story = { parameters: env({ api: { invites: PENDING } }) };
export const Refused: Story = { parameters: env({ api: { invites: fail(403, 'Platform roles only.') } }) };
export const Narrow: Story = { parameters: env({ api: { invites: { invites, defaults } }, width: 'narrow' }) };
