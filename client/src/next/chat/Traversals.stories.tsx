import type { Meta, StoryObj } from '@storybook/react-vite';
import { TraversalList, TraversalRunView } from './Traversals';
import { indexRun, refusedRun, splatRun, toolRun } from './traversalData';

// A turn's traversal runs read back under "What she was given"
// (kumbukumbu#155, brain#178), as the server projected them for the
// witness (kumbukumbu#152).
const meta = {
  title: 'Chat/Traversals',
  component: TraversalRunView,
  args: { run: indexRun },
} satisfies Meta<typeof TraversalRunView>;
export default meta;
type Story = StoryObj<typeof meta>;

export const IndexRun: Story = {};
export const HerTraversal: Story = { args: { run: toolRun } };
export const Refused: Story = { args: { run: refusedRun } };
export const SplatForAnAudience: Story = { args: { run: splatRun } };

type ListStory = StoryObj<typeof TraversalList>;
export const List: ListStory = { render: (a) => <TraversalList {...a} />, args: { runs: [toolRun, refusedRun] } };
export const NoneOfHerOwn: ListStory = { render: (a) => <TraversalList {...a} />, args: { runs: [] } };
