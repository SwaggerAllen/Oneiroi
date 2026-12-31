import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import type { QueueSortPreview } from '../../api/types';
import { DependencySort } from './DependencySort';
import { Backlog } from './Backlog';
import { HouseWork } from './Work';
import { backlog, cards, historyApi, overview, queueApi, reviewEntries, waitingOverview } from './storyData';

// The backlog: the house's batches in order, for everyone or one person.
const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Backlog', component: Backlog, args: { overview, names, cards, whose: 'all' } } satisfies Meta<typeof Backlog>;
export default meta;
type Story = StoryObj<typeof meta>;

const proposal: QueueSortPreview = {
  batch: 1, members: [1, 2], proposed: [2, 1], reasons: [[1, 3, 2]], waits: [[1, 3], [3, 2]], cycles: [],
  leftovers: [{ task: 1, on: 130, reason: 'complete' }],
};
const api = { queueBacklog: backlog, queueSortPreview: proposal, queueApplySort: fail(409, 'Lily cleared the wait on #2 at noon. Recompute to see the new order.') };
const parameters = env({ subject: HOUSE, api });

export const Everyone: Story = { parameters: env({ subject: HOUSE, hash: '#/work', api: queueApi }), render: () => <HouseWork /> };
export const HistoryNarrow: Story = {
  parameters: env({ subject: HOUSE, hash: '#/work/history', width: 'narrow', api: historyApi }),
  render: () => <HouseWork />,
};
/** Waiting on input on each card (client#61): a resting question, a finish held by triage, a mark. */
export const WaitingOnInput: Story = { args: { overview: waitingOverview }, parameters };
/** Filtered to Waiting on input (client#61): the tasks the server says wait on someone. */
export const FilteredToWaitingOnInput: Story = { args: { overview: { ...waitingOverview, tasks: [...waitingOverview.tasks.slice(0, 1), ...overview.tasks.slice(1)], waiting_on_input: { count: 1, tasks: [1] } }, status: 'input' }, parameters };
export const Mine: Story = { args: { whose: 'witness:a1' }, parameters };
export const NarrowedToLily: Story = { args: { whose: 'resident:r1' }, parameters };
export const AsAResident: Story = { args: { overview: { ...overview, me: 'resident:r1' } }, parameters };
export const Empty: Story = { args: { cards: [] }, parameters: env({ subject: HOUSE, api: { queueBacklog: { revision: "", entries: [], finished: [] } } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { queueBacklog: PENDING } }) };
export const Error: Story = { parameters: env({ subject: HOUSE, api: { queueBacklog: fail(500, 'The backlog could not be read.') } }) };
export const Narrow: Story = { parameters: env({ subject: HOUSE, api, width: 'narrow' }) };
// The viewer's one Review button on each card (client#182): on #1 its one submittable review; on #2 the first of two submittable, the held and merge-waiting entries giving none; on #3 its pull request's, to the page its activity page's Review it opens, the one before it waiting on a question.
export const WithReviews: Story = { parameters: env({ subject: HOUSE, api: { ...api, queueReviewEntries: reviewEntries } }) };
export const WithReviewsNarrow: Story = { parameters: env({ subject: HOUSE, width: 'narrow', api: { ...api, queueReviewEntries: reviewEntries } }) };
export const WithReviewsNarrowedToLily: Story = { args: { whose: 'resident:r1' }, parameters: env({ subject: HOUSE, api: { ...api, queueReviewEntries: reviewEntries } }) };

const sortSheet = () => (
  <DependencySort batch={1} witness tasks={new Map(overview.tasks.map((t) => [t.number, t]))} names={names}
    last={{ actor: 'witness:a1', at: '2026-12-19T16:00:00Z', batch: 1, before: [2, 1], after: [1, 2] }} onClose={() => undefined} />
);

export const SortByDependencies: Story = { parameters, render: sortSheet };
export const AlreadySorted: Story = {
  parameters: env({ subject: HOUSE, api: { queueSortPreview: { ...proposal, proposed: [1, 2], reasons: [], waits: [[2, 1]] } } }),
  render: sortSheet,
};
export const DependencyCycles: Story = {
  parameters: env({ subject: HOUSE, api: { queueSortPreview: {
    ...proposal, proposed: null, reasons: [], waits: [[1, 2], [1, 3], [3, 2], [2, 1]], cycles: [[1, 2, 1], [1, 3, 2, 1]],
  } } }),
  render: sortSheet,
};
