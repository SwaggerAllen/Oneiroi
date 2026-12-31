import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import type { NeedsYouEntry, Reply } from '../../api/types';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING, type ApiMocks } from '../../stories/mockApi';
import { Answer } from './Answers';

// The bell answers in place: an ask, a reply to approve or send, a
// piece for review or publishing, a plugin proposal.
const entry = (kind: NeedsYouEntry['kind'], ref: number | string): NeedsYouEntry => ({ kind, ref, since: '2026-11-29T10:00:00Z', screen: 'inbox', long: false, counted: true, about: {} });

const reply = (state: Reply['state']): Reply => ({
  number: 7,
  in_reply_to: 1,
  platform: 'email',
  account: 'lily@oneiroi.house',
  thread: 'th-1',
  to: 'reader@example.com',
  text: 'Thank you for reading it twice; the second read is where it lives.',
  state,
  note: null,
  drafted_at: '2026-11-29T09:00:00Z',
  decided_at: null,
  sent_at: null,
  sent_by: null,
  url: null,
  superseded_by: null,
});

const answers = (over: ApiMocks = {}): ApiMocks => ({
  asks: [
    { number: 3, kind: 'act', subject: 'Write to the house about quiet hours', why: 'I would like the late rounds back on Fridays.', asked_at: '2026-11-29T09:00:00Z', decision: null, note: null, answered_at: null },
    { number: 4, kind: 'tool', subject: 'A calendar reader', why: 'To see your travel days.', asked_at: '2026-11-29T09:00:00Z', decision: null, note: null, answered_at: null },
  ],
  replies: [reply('drafted'), { ...reply('approved'), number: 8 }],
  pieces: {
    for_review: [{ path: 'writing/quiet-hours.md', kind: 'writing', ask: 'Review the piece', title: 'Quiet hours', written_at: '2026-11-28T00:00:00Z', last: { state: 'declined', note: 'The ending is rushed.', decided_at: '2026-11-27T00:00:00Z' } }],
    approved: [],
    not_drafted: [{ path: 'writing/flight.md', title: 'Flight', state: 'not_drafted', note: null, draft_url: null, decided_at: '2026-11-28T00:00:00Z', failed_at: '2026-11-28T00:15:00Z', failed_reason: 'The editor never loaded.' }],
    drafted: [{ path: 'writing/labels.md', title: 'Labels', state: 'drafted', note: null, draft_url: 'https://example.substack.com/p/draft', decided_at: '2026-11-28T00:00:00Z' }],
  },
  plugins: {
    plugins: [],
    proposals: [{ resident_id: 'r1', tier: 'first_party', answered_by: null, number: 2, key: 'reader', change: 'install', proposed_by: 'resident', note: 'For the library.', proposed_at: '2026-11-29T00:00:00Z', agreed: null, answer_note: null, answered_at: null }],
  },
  ...over,
});

const meta = {
  title: 'Inbox/Answer',
  component: Answer,
  args: { entry: entry('ask', 3), onAnswered: fn() },
  parameters: env({ api: answers() }),
} satisfies Meta<typeof Answer>;
export default meta;
type Story = StoryObj<typeof meta>;

export const AskForLeave: Story = {};
export const AskForTool: Story = { args: { entry: entry('ask', 4) } };
export const ReplyToApprove: Story = { args: { entry: entry('reply_to_approve', 7) } };
export const ReplyToSend: Story = { args: { entry: entry('reply_to_send', 8) } };
export const PieceToReview: Story = { args: { entry: entry('piece_to_review', 'writing/quiet-hours.md') } };
export const PieceNotDrafted: Story = { args: { entry: entry('piece_not_drafted', 'writing/flight.md') } };
export const PieceToPublish: Story = { args: { entry: entry('piece_to_publish', 'writing/labels.md') } };
export const PluginProposal: Story = { args: { entry: entry('plugin_proposal', 2) } };
export const Loading: Story = { parameters: env({ api: { asks: PENDING } }) };
export const LongAsk: Story = {
  parameters: env({
    width: 'narrow',
    api: answers({ asks: [{ number: 3, kind: 'act', subject: LONG, why: LONG, asked_at: '2026-11-29T09:00:00Z', decision: null, note: null, answered_at: null }] }),
  }),
};
