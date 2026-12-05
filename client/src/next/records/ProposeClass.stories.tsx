import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { agreement } from '../soul/storyData';
import { RecordClass } from './ProposeClass';

// His classification proposal on one of her records (kumbukumbu#135), as
// the journal day, the mail and her letters to her next self show it.
const meta = {
  title: 'Records/RecordClass',
  component: RecordClass,
  args: { residentId: 'r1', kind: 'letter', id: '7', name: 'Lily' },
} satisfies Meta<typeof RecordClass>;
export default meta;
type Story = StoryObj<typeof meta>;

const waiting = { kind: 'letter' as const, id: '7', domain: 'dreams', person: 'resident:r1', note: 'a dream she told', proposed_at: '2026-12-04T10:00:00Z' };

export const NothingWaiting: Story = { parameters: env({ api: { recordClassificationProposals: [], agreement } }) };

export const Waiting: Story = { parameters: env({ api: { recordClassificationProposals: [waiting], agreement } }) };

export const CommonRoomWaiting: Story = {
  args: { kind: 'journal', id: '2026-12-04/3' },
  parameters: env({ api: { recordClassificationProposals: [{ ...waiting, kind: 'journal', id: '2026-12-04/3', domain: null, person: null }], agreement } }),
};

export const Loading: Story = { parameters: env({ api: { recordClassificationProposals: PENDING } }) };

/** Open the form and propose: the server's refusal names its check. */
export const Refused: Story = {
  parameters: env({
    width: 'narrow',
    api: { recordClassificationProposals: [], agreement, proposeRecordClassification: fail(422, 'she has no record of that kind with that id (kumbukumbu#135)') },
  }),
};
