import type { ToolCall, ToolCallList } from '../../api/types';

// Fixtures shaped as the server's contract for a turn's calls
// (kumbukumbu#258, brain#227): the tests' and the stories'.

const readSchema = {
  name: 'records_read',
  description: 'Read one of your records.',
  input_schema: { type: 'object', properties: { action: { type: 'string', enum: ['read', 'list'] }, path: { type: 'string' } }, required: ['action', 'path'] },
};

export const REFUSAL =
  "records_read refused: the arguments carry keys this tool does not take: 'file', 'depth'. This tool takes action and path; send the read again with path naming the record. (round 2 of 12)";

const REFUSED_ARGS = '{"action":"read","file":"journal/2026-12-20.md","depth":2}';

/** Example 1: a refused read, both copies identical, two keys found nowhere in the schema. */
export const refusedRead: ToolCall = {
  state: 'open',
  message: null,
  turn_ref: 't-2',
  number: 1,
  of: 3,
  tool: 'records_read',
  action: 'read',
  head: { round: 2, at: '2026-12-20T09:14:03Z', model: 'anthropic/claude-opus-5.5', host: null, runtime: 'platform' },
  emitted: {
    recorded: true,
    text: REFUSED_ARGS,
    pieces: ['{"action":"read",', '"file":"journal/2026-12-20.md",', '"depth":2}'],
    undecodable: null,
    why: null,
    label: 'As emitted: the earliest copy the platform gets; a change upstream of it, by the provider or OpenRouter, is invisible here',
  },
  received: { recorded: true, text: REFUSED_ARGS, why: null, label: 'As received: what the tool code was handed, before parsing' },
  comparison: { verdict: 'identical', words: 'Identical, character for character.', removed_turn: false, added: [], missing: [], changed: [] },
  unknown_keys: [
    { key: 'file', verdict: 'nowhere', actions: [], words: "found nowhere in this tool's schema" },
    { key: 'depth', verdict: 'nowhere', actions: [], words: "found nowhere in this tool's schema" },
  ],
  keys_check: { status: 'checked', words: null },
  shown_back: null,
  schema: {
    status: 'offered',
    heading: 'Schema offered on this turn',
    words: null,
    tool: readSchema,
    digest: 'sha256:4f1c9a',
    lists: [{ digest: 'sha256:4f1c9a', role: 'main', first_round: 1, tools: [readSchema] }],
  },
  result: { text: REFUSAL, words: null },
  line: null,
  matched: null,
  reached: true,
};

/** Example 1 on a folded family: the keys read as found nowhere, and the panel says why they are no fault. */
export const foldedRead: ToolCall = {
  ...refusedRead,
  keys_check: {
    status: 'folded',
    words: "This tool's family was folded on this turn: its actions' keys were not offered, so a key found nowhere here is not counted as a fault.",
  },
};

/** Example 5: a 60,000-character document write, whole. */
export const LONG_TEXT = Array.from({ length: 60000 }, (_, i) => 'abcdefghij'[i % 10]).join('');
const longArgs = LONG_TEXT;

export const longWrite: ToolCall = {
  ...refusedRead,
  number: 2,
  tool: 'records_write',
  action: 'write',
  emitted: { ...refusedRead.emitted!, text: longArgs, pieces: null },
  received: { ...refusedRead.received!, text: longArgs },
  unknown_keys: null,
  keys_check: { status: 'unchecked', words: 'Could not be checked: the tool list this call\'s request carried was not kept.' },
  schema: { ...refusedRead.schema!, status: 'unknown', tool: null, lists: [] },
  result: { text: 'Written: design/long.md', words: null },
};

export const sealedCall: ToolCall = { state: 'sealed', message: 'This turn is sealed.' };
export const privateCall: ToolCall = { state: 'private', message: "This conversation is private: she hasn't shared it." };
export const sealedList: ToolCallList = { state: 'sealed', message: 'This turn is sealed.' };
export const privateList: ToolCallList = { state: 'private', message: "This conversation is private: she hasn't shared it." };

export const turnCalls: ToolCallList = {
  state: 'open',
  turn_ref: 't-2',
  record: 'kept',
  message: null,
  calls: [
    { number: 1, tool: 'records_read', action: 'read', refused: true, round: 2 },
    { number: 2, tool: 'records_write', action: 'write', refused: false, round: 3 },
  ],
};
