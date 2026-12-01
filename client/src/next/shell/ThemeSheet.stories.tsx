import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { theme } from './storyData';
import { ThemeSheet } from './ThemeSheet';

const meta = { title: 'Shell/ThemeSheet', component: ThemeSheet, parameters: env({ api: { theme } }) } satisfies Meta<typeof ThemeSheet>;
export default meta;
type Story = StoryObj<typeof meta>;

export const FromHerFile: Story = {};

export const HouseColours: Story = { parameters: env({ api: { theme: { ...theme, source: 'default' } } }) };

/** Seeds that fail the readability checks: Save stays off. */
export const Unreadable: Story = {
  parameters: env({ api: { theme: { ...theme, seeds: { ground: '#777777', resident: '#808080', witness: '#7a7a7a' } } } }),
};

export const Loading: Story = { parameters: env({ api: { theme: PENDING } }) };

/** Her theme could not be read: the sheet waits on it. */
export const Failed: Story = { parameters: env({ api: { theme: fail(500) } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { theme } }) };
