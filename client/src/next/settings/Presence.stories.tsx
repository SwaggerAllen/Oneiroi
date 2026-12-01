import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Presence } from './Presence';
import { presence, presenceOff } from './storyData';

const meta = { title: 'Settings/Presence', component: Presence } satisfies Meta<typeof Presence>;
export default meta;
type Story = StoryObj<typeof meta>;

const long = { ...presence, interactions: presence.interactions.map((i) => ({ ...i, text: LONG })) };

export const Typical: Story = { parameters: env({ api: { presence } }) };
export const Off: Story = { parameters: env({ api: { presence: presenceOff } }) };
export const Loading: Story = { parameters: env({ api: { presence: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { presence: fail() } }) };
export const LongComment: Story = { parameters: env({ api: { presence: long }, width: 'narrow' }) };
