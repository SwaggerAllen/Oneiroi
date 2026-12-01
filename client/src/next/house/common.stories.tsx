import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { HousePage } from './common';

// A house tab's page: title, lede, and whatever cards it holds.
const meta = {
  title: 'House/Page',
  component: HousePage,
  args: { label: 'Charter', title: 'Charter', lede: "The house's rules and settings.", children: <p>A card would sit here.</p> },
} satisfies Meta<typeof HousePage>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const LongLede: Story = { args: { title: LONG.slice(0, 60), lede: LONG }, parameters: { env: { width: 'narrow' } } };
