import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { crowdedLibrary, emptyLibrary, kinds, library } from './storyData';
import { Tree } from './Tree';

const meta = {
  title: 'Records/Tree',
  component: Tree,
  args: { residentId: 'r1', current: '', onOpen: () => undefined, onSettings: () => undefined, onAdd: () => undefined, onPaste: () => undefined, onBook: () => undefined },
} satisfies Meta<typeof Tree>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { library, kinds } }) };

/** A record open: its row marked. */
export const RecordOpen: Story = { args: { current: 'doc/notes/the-lake.md' }, parameters: env({ api: { library, kinds } }) };

export const Empty: Story = { parameters: env({ api: { library: emptyLibrary, kinds: { kinds: [], proposals: [] } } }) };

export const Loading: Story = { parameters: env({ api: { library: PENDING, kinds: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { library: fail(500), kinds: fail(500) } }) };

/** Many long titles on a narrow phone. */
export const CrowdedNarrow: Story = { parameters: env({ api: { library: crowdedLibrary, kinds }, width: 'narrow' }) };

/** Another repository's tree (the house's): no folder settings, no add. */
export const OtherSource: Story = {
  args: { source: { key: ['story', 'house-tree'], load: () => Promise.resolve(library) }, onSettings: undefined, onAdd: undefined, onPaste: undefined, onBook: undefined },
};
