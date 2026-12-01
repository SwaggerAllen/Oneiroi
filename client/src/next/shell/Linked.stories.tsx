import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { Linked } from './Linked';

const meta = {
  title: 'Shell/Linked',
  component: Linked,
  args: { text: 'Your read on design/p23-r1-domains-per-message.md and the human-correspondence/ folder' },
} satisfies Meta<typeof Linked>;
export default meta;
type Story = StoryObj<typeof meta>;

export const WithPaths: Story = {};

export const PlainWords: Story = { args: { text: 'Your word on two wordings' } };

export const LongNarrow: Story = {
  args: { text: `${LONG} See notes/a-very-long-folder-name/with-a-deeply-nested-file-name-that-will-not-wrap.md` },
  parameters: env({ width: 'narrow' }),
};
