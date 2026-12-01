import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { agreement, chatApi } from './storyData';
import { Retag, TurnTools } from './TurnTools';

// On her reply: what she was given, a bookmark to suggest, the turn's
// domain; and the domain picker itself (Retag), shared with the peek.
const given = [
  { label: 'SOUL.md', tokens: 2140, reason: 'Always given.', position: 1, text: 'Who she is, in her words.' },
  { label: 'Bookmark #12', tokens: 380, reason: 'Retrieved: near the question.', position: 2, text: null },
];

const meta = {
  title: 'Chat/TurnTools',
  component: TurnTools,
  args: { residentId: 'r1', sessionKey: 'main-1', turnRef: 't-2', residentName: 'Lily', domain: 'work', onRetag: fn(async () => undefined) },
  parameters: env({ api: chatApi({ injections: given }) }),
} satisfies Meta<typeof TurnTools>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Closed: Story = {};
export const WithoutRetag: Story = { args: { onRetag: undefined } };
export const GivenFailed: Story = { parameters: env({ api: chatApi({ injections: fail(500, 'The context could not be read.') }) }) };

type RetagStory = StoryObj<typeof Retag>;
const retag = { residentId: 'r1', turnRef: 't-2', domain: 'work', onRetag: fn(async () => undefined), onDone: fn() };
export const RetagPicker: RetagStory = { render: (a) => <Retag {...a} />, args: retag };
export const RetagNoneDeclared: RetagStory = { render: (a) => <Retag {...a} />, args: retag, parameters: env({ api: { agreement: agreement([]) } }) };
export const RetagLoading: RetagStory = { render: (a) => <Retag {...a} />, args: retag, parameters: env({ api: { agreement: PENDING } }) };
