import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Ledger } from './Ledger';
import { emptyLedger, ledger, paid } from './storyData';

const meta = { title: 'Settings/Ledger', component: Ledger } satisfies Meta<typeof Ledger>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { ledger, subscription: paid } }) };
export const NoKeyNoSpend: Story = { parameters: env({ api: { ledger: emptyLedger, subscription: { started: false } } }) };
export const Loading: Story = { parameters: env({ api: { ledger: PENDING, subscription: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { ledger: fail(), subscription: fail() } }) };
export const Narrow: Story = { parameters: env({ api: { ledger, subscription: paid }, width: 'narrow' }) };
