import type { Meta, StoryObj } from '@storybook/react-vite';
import { userEvent, within } from 'storybook/test';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { SearchSheet } from './SearchSheet';
import { hits } from './storyData';

// The search sheet, open. The words are typed by each story's play
// function, since the query lives inside the sheet.
const meta = {
  title: 'Shell/SearchSheet',
  component: SearchSheet,
  args: { residentId: 'r1', residentName: 'Lily' },
  parameters: env({ shell: { searchOpen: true }, api: { search: { q: 'garden', scope: 'everything', results: hits } } }),
} satisfies Meta<typeof SearchSheet>;
export default meta;
type Story = StoryObj<typeof meta>;

const type = (words: string) => async () => {
  await userEvent.type(await within(document.body).findByRole('searchbox'), words);
};

export const Empty: Story = {};

export const Results: Story = { play: type('garden') };

export const NothingFound: Story = { play: type('zebra'), parameters: env({ shell: { searchOpen: true }, api: { search: { q: 'zebra', scope: 'everything', results: [] } } }) };

export const Searching: Story = { play: type('garden'), parameters: env({ shell: { searchOpen: true }, api: { search: PENDING } }) };

export const Failed: Story = { play: type('garden'), parameters: env({ shell: { searchOpen: true }, api: { search: fail(500, 'Search is resting.') } }) };

export const Narrow: Story = { play: type('garden'), parameters: env({ width: 'narrow', shell: { searchOpen: true }, api: { search: { q: 'garden', scope: 'everything', results: hits } } }) };
