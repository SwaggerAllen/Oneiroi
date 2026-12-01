import type { Meta, StoryObj } from '@storybook/react-vite';
import { me } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { History } from './History';
import { diff, versions } from './storyData';

const meta = {
  title: 'Records/History',
  component: History,
  args: { residentId: 'r1', path: 'notes/the-lake.md', onBack: () => undefined },
} satisfies Meta<typeof History>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { versions, diff, me } }) };

/** A draft in his own name-folder, published at an earlier commit. */
export const YourDraft: Story = {
  args: { path: 'human/andrew/plan.md' },
  parameters: env({
    api: {
      me: { ...me, folder: 'andrew' },
      diff,
      versions: {
        ...versions,
        path: 'human/andrew/plan.md',
        published: 'c2',
        versions: versions.versions.map((v, i) => ({ ...v, act: 'committed' as const, commit: `c${3 - i}`, committed_at: v.at })),
      },
    },
  }),
};

export const OneVersion: Story = { parameters: env({ api: { versions: { ...versions, versions: versions.versions.slice(0, 1) }, me } }) };

export const Loading: Story = { parameters: env({ api: { versions: PENDING, me } }) };

export const Failed: Story = { parameters: env({ api: { versions: fail(500), me } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { versions, diff, me } }) };
