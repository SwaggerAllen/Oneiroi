import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { BackBar } from './BackBar';

const meta = { title: 'Records/BackBar', component: BackBar, args: { onBack: () => undefined } } satisfies Meta<typeof BackBar>;
export default meta;
type Story = StoryObj<typeof meta>;

const records = (stack: string[]) => env({ hash: `#/r/lily/records/${stack[stack.length - 1]}`, stacks: { '/r/lily|records': stack } });

/** One step up from a record opened at the tree: Back alone. */
export const FromTheTree: Story = { parameters: records(['', 'doc/notes/the-lake.md']) };

/** Deeper in: Back names the previous record, and Records goes to the root. */
export const Deeper: Story = { parameters: records(['', 'doc/notes/the-lake.md', 'history/notes/the-lake.md']) };

export const LongNameNarrow: Story = {
  parameters: {
    env: { ...records(['', 'doc/notes/a-very-long-record-name-that-will-not-fit-on-a-narrow-phone-at-all.md', 'x']).env, width: 'narrow' },
  },
};
