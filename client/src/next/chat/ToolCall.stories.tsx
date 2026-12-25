import type { Meta, StoryObj } from '@storybook/react-vite';
import { userEvent, within } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { ToolCallList, ToolCallView } from './ToolCall';
import { foldedRead, longWrite, privateCall, refusedRead, sealedCall, sealedList, turnCalls } from './toolCallData';

// A tool call opened whole (kumbukumbu#258, brain#227): the view itself
// from the contract's shapes, and a turn's list, each call opening below.
const meta = {
  title: 'Chat/ToolCall',
  component: ToolCallView,
  args: { data: refusedRead },
} satisfies Meta<typeof ToolCallView>;
export default meta;
type Story = StoryObj<typeof meta>;

// Example 1: a refused read, identical copies, two keys nowhere in the schema.
export const RefusedRead: Story = {};
// Example 5: a 60,000-character write, whole.
export const LongWrite: Story = { args: { data: longWrite } };
// A folded family: the keys read as found nowhere, and the panel says why that is no fault.
export const FoldedFamily: Story = { args: { data: foldedRead } };
export const Different: Story = {
  args: {
    data: {
      ...refusedRead,
      received: { ...refusedRead.received!, text: '{"action":"read","path":"journal/2026-12-20.md"}' },
      comparison: { verdict: 'different', words: 'Different: the keys differ.', removed_turn: false, added: ['path'], missing: ['file', 'depth'], changed: [] },
      shown_back: '{}',
      matched: false,
    },
  },
};
export const NotRecorded: Story = {
  args: { data: { ...refusedRead, emitted: { ...refusedRead.emitted!, recorded: false, text: null, pieces: null, why: 'not recorded before this was built' } } },
};
// Example 12 and 13: a closed turn says only why.
export const Sealed: Story = { args: { data: sealedCall } };
export const Private: Story = { args: { data: privateCall } };

type ListStory = StoryObj<typeof ToolCallList>;
const list = { residentId: 'r1', turnRef: 't-2' };
export const TurnList: ListStory = { render: (a) => <ToolCallList {...a} />, args: list, parameters: env({ api: { toolCalls: turnCalls, toolCall: refusedRead } }) };
export const TurnListOpened: ListStory = {
  ...TurnList,
  play: async ({ canvasElement }) => {
    await userEvent.click(await within(canvasElement).findByRole('button', { name: '1 · records_read · read · refused' }));
  },
};
export const TurnListMissing: ListStory = { ...TurnList, parameters: env({ api: { toolCalls: { ...turnCalls, record: 'missing', calls: [] } } }) };
export const TurnListSealed: ListStory = { ...TurnList, parameters: env({ api: { toolCalls: sealedList } }) };
export const TurnListLoading: ListStory = { ...TurnList, parameters: env({ api: { toolCalls: PENDING } }) };
export const TurnListFailed: ListStory = { ...TurnList, parameters: env({ api: { toolCalls: fail(404, 'No such turn.') } }) };
