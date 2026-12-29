import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG, me } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { AddToTask, DocumentScreen, ThreadSheet } from './DocumentScreen';
import { boundDocContext, docContext, overview, queueApi, reviewBinding, reviewHold, thread, weekAt, weekDoc, heldReviewContext, noListContext } from './storyData';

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

// Opened for one review activity (client#41, #42): read at its revision, the head moved past it, each control's hold from the context.
const boundApi = { ...api, householdRead: weekAt, documentContext: boundDocContext };
const bound = { citation: `${citation}@0123456789abcdef0123456789abcdef01234567`, review: '1.2' };
export const BoundToItsActivity: Story = { args: bound, parameters: env({ subject: HOUSE, api: boundApi }) };
export const BoundNarrow: Story = { args: bound, parameters: env({ subject: HOUSE, width: 'narrow', api: boundApi }) };
const question = reviewHold('question_open', 'held by 1.2/q1, open to you: which Monday?', { questions: ['1.2/q1'] });
export const BoundHeldByAQuestion: Story = {
  args: bound,
  parameters: env({ subject: HOUSE, api: { ...boundApi, documentContext: { ...boundDocContext, binding: { ...reviewBinding, controls: { ...reviewBinding.controls!, approve: question, changes: question, declined: question, waive: question } } } } }),
};
const noReturn = reviewHold('no_return', 'nothing comes before 1.2 in the task, so it cannot be sent back');
export const BoundNoReturnNoWaiver: Story = {
  args: bound,
  parameters: env({
    subject: HOUSE,
    api: { ...boundApi, documentContext: { ...boundDocContext, binding: { ...reviewBinding, controls: { approve: null, changes: noReturn, declined: noReturn, waive: reviewHold('gated', '1.2 gates 1.3 merge, so it is not waived'), unwaive: reviewBinding.controls!.unwaive } } } },
  }),
};
// A pending review under her standing waiver (client#41): waived ahead, so Unwaive, not Waive.
const later = reviewHold('layer_to_open', 'waits for layer 2 to open', { layer: 2 });
export const BoundWaivedAhead: Story = {
  args: bound,
  parameters: env({
    subject: HOUSE,
    api: { ...boundApi, documentContext: { ...boundDocContext, binding: { ...reviewBinding, state: later, controls: { approve: later, changes: later, declined: later, waive: reviewHold('waived_ahead', '1.2 is waived ahead under your standing waiver'), unwaive: null } } } },
  }),
};
export const BoundNotYours: Story = {
  args: bound,
  parameters: env({ subject: HOUSE, api: { ...boundApi, documentContext: { ...boundDocContext, review: null, revision: null, binding: { ...reviewBinding, hold: reviewHold('not_yours', "1.2 is Lily's review, not yours"), revision: null, controls: null, authorizes: null } } } }),
};
export const BoundRevisionUnreadable: Story = { args: bound, parameters: env({ subject: HOUSE, api: { ...boundApi, householdRead: fail(404, 'No commit 0123456 in the house.') } }) };
export const BoundRefusedSend: Story = { args: bound, parameters: env({ subject: HOUSE, api: { ...boundApi, queueMove: fail(409, 'The words at 0123456 are no longer what 1.2 reviews.') } }) };
export const BoundSending: Story = { args: bound, parameters: env({ subject: HOUSE, api: { ...boundApi, queueMove: PENDING } }) };

export const AddingToATask: Story = {
  parameters: env({ subject: HOUSE, api: { ...api, queue: overview } }),
  render: () => <AddToTask citation={citation} onDone={() => undefined} />,
};
export const ItsThread: Story = {
  parameters: env({ subject: HOUSE, api: { ...api, householdRead: thread } }),
  render: () => <ThreadSheet citation={citation} onClose={() => undefined} />,
};
