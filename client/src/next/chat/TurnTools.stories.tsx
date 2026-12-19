import { turnLearning } from './evidenceData';
import type { Meta, StoryObj } from '@storybook/react-vite';
import type { Injection } from '../../api/types';
import { fn, userEvent, within } from 'storybook/test';
import { env } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { agreement, chatApi } from './storyData';
import { Retag, TurnTools } from './TurnTools';
import { noTraversals, traversals } from './traversalData';

// On her reply: what she was given, a bookmark to suggest, the turn's
// domain; and the domain picker itself (Retag), shared with the peek.
const given: Injection[] = [
  { chars: 10, cites: ['lily:root/SOUL.md'], digest: null, reason_missing: null, status: 'stored', label: 'SOUL.md', tokens: 2140, reason: 'Always given.', position: 1, text: 'Who she is, in her words.' },
  { chars: 31, cites: ['lily:bookmark/3'], digest: null, reason_missing: null, status: 'stored', label: 'index', tokens: 380, reason: 'Ranked against the turn.', position: 2, text: '#3 The morning the river froze.' },
];
const openGiven = async ({ canvasElement }: { canvasElement: HTMLElement }) => {
  await userEvent.click(within(canvasElement).getByRole('button', { name: 'What she was given' }));
};

const meta = {
  title: 'Chat/TurnTools',
  component: TurnTools,
  args: { residentId: 'r1', sessionKey: 'main-1', turnRef: 't-2', residentName: 'Lily', domain: 'work', onRetag: fn(async () => undefined) },
  parameters: env({ api: chatApi({ injections: given, traversals }) }),
} satisfies Meta<typeof TurnTools>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Closed: Story = {};
export const WithoutRetag: Story = { args: { onRetag: undefined } };
export const GivenFailed: Story = { parameters: env({ api: chatApi({ injections: fail(500, 'The context could not be read.') }) }), play: openGiven };
// Its traversal runs (kumbukumbu#155): the index's beside the index part, hers below.
export const GivenWithTraversals: Story = { play: openGiven };
export const GivenNoTraversals: Story = { parameters: env({ api: chatApi({ injections: given, traversals: noTraversals }) }), play: openGiven };
export const TraversalsLoading: Story = { parameters: env({ api: chatApi({ injections: given, traversals: PENDING }) }), play: openGiven };
export const TraversalsFailed: Story = { parameters: env({ api: chatApi({ injections: given, traversals: fail(500, 'The runs could not be read.') }) }), play: openGiven };

const openEvidence = async (args: { canvasElement: HTMLElement }) => {
  await openGiven(args);
  await userEvent.click(within(args.canvasElement).getByText('Memory evidence'));
};
export const Evidence: Story = { parameters: env({ api: chatApi({ injections: given, traversals, turnLearning }) }), play: openEvidence };
export const EvidenceLoading: Story = { parameters: env({ api: chatApi({ injections: given, traversals, turnLearning: PENDING }) }), play: openEvidence };
export const EvidenceUnavailable: Story = { parameters: env({ api: chatApi({ injections: given, traversals, turnLearning: fail(404) }) }), play: openEvidence };

type RetagStory = StoryObj<typeof Retag>;
const retag = { residentId: 'r1', turnRef: 't-2', domain: 'work', onRetag: fn(async () => undefined), onDone: fn() };
export const RetagPicker: RetagStory = { render: (a) => <Retag {...a} />, args: retag };
export const RetagNoneDeclared: RetagStory = { render: (a) => <Retag {...a} />, args: retag, parameters: env({ api: { agreement: agreement([]) } }) };
export const RetagLoading: RetagStory = { render: (a) => <Retag {...a} />, args: retag, parameters: env({ api: { agreement: PENDING } }) };
