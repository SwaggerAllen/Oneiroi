import type { Meta, StoryObj } from '@storybook/react-vite';
import { userEvent, within } from 'storybook/test';
import { env, HOUSE } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { HouseSearchSheet } from './HouseSearchSheet';
import { houseHits } from './storyData';

// The house's search, open; each story's play function types the words.
const meta = {
  title: 'Shell/HouseSearchSheet',
  component: HouseSearchSheet,
  parameters: env({ subject: HOUSE, shell: { searchOpen: true }, api: { householdSearch: { q: 'heat', scope: 'everything', results: houseHits } } }),
} satisfies Meta<typeof HouseSearchSheet>;
export default meta;
type Story = StoryObj<typeof meta>;

const type = (words: string) => async () => {
  await userEvent.type(await within(document.body).findByRole('searchbox'), words);
};

export const Empty: Story = {};

export const Results: Story = { play: type('heat') };

export const NothingFound: Story = { play: type('zebra'), parameters: env({ subject: HOUSE, shell: { searchOpen: true }, api: { householdSearch: { q: 'zebra', scope: 'everything', results: [] } } }) };

export const Searching: Story = { play: type('heat'), parameters: env({ subject: HOUSE, shell: { searchOpen: true }, api: { householdSearch: PENDING } }) };

export const Failed: Story = { play: type('heat'), parameters: env({ subject: HOUSE, shell: { searchOpen: true }, api: { householdSearch: fail(500, 'Search is resting.') } }) };
