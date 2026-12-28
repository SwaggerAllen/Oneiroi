import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG, me } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { AddToTask, DocumentScreen, ThreadSheet } from './DocumentScreen';
import { docContext, heldReviewContext, noListContext, overview, queueApi, thread, weekDoc } from './storyData';

// The one document screen: a document at its pin, its tasks, its thread
// bar and the review open for you.
const citation = 'house/rookery:doc/plans/week.md';
const meta = { title: 'House/Document', component: DocumentScreen, args: { citation, onBack: () => undefined } } satisfies Meta<typeof DocumentScreen>;
export default meta;
type Story = StoryObj<typeof meta>;

const api = { ...queueApi, me, householdRead: weekDoc, documentContext: docContext };

export const UnderReview: Story = { parameters: env({ subject: HOUSE, api }) };
// A merge's review the platform has not merged yet, with its reason (sunna#182).
export const MergeHeld: Story = {
  parameters: env({ subject: HOUSE, api: { ...api, documentContext: { ...docContext, review: docContext.review && { ...docContext.review, action: 'merge', artifact: 'github:pr/201', merge_gate: 'Waiting on a resident review by someone other than Lily.' } } } }),
};
// Its review controls are the read's list (client#53): held by an open question, and a read with no list.
export const ReviewHeld: Story = { parameters: env({ subject: HOUSE, api: { ...api, documentContext: heldReviewContext } }) };
export const ReviewNoList: Story = { parameters: env({ subject: HOUSE, api: { ...api, documentContext: noListContext } }) };
export const InNoTask: Story = { parameters: env({ subject: HOUSE, api: { ...api, documentContext: { ...docContext, tasks: [], review: null, house: null } } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { ...api, documentContext: PENDING, householdRead: PENDING } }) };
export const Unreadable: Story = { parameters: env({ subject: HOUSE, api: { ...api, householdRead: fail(404, 'No such record.') } }) };
export const NotACitation: Story = { args: { citation: 'just some words' }, parameters: env({ subject: HOUSE, api }) };
export const LongNarrow: Story = {
  parameters: env({ subject: HOUSE, width: 'narrow', api: { ...api, householdRead: { ...weekDoc, title: LONG.slice(0, 90), content: `${LONG}\n\n${LONG}` } } }),
};

export const AddingToATask: Story = {
  parameters: env({ subject: HOUSE, api: { ...api, queue: overview } }),
  render: () => <AddToTask citation={citation} onDone={() => undefined} />,
};
export const ItsThread: Story = {
  parameters: env({ subject: HOUSE, api: { ...api, householdRead: thread } }),
  render: () => <ThreadSheet citation={citation} onClose={() => undefined} />,
};
