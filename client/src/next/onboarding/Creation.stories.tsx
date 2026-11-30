import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn, userEvent, within } from 'storybook/test';
import type { Resident } from '../../api/types';
import { LONG, lily, me } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Creation } from './Creation';
import type { Gift } from './gift';

// The creation flow. It opens at the beginning, or, for a resident still
// forming, picks up where it was left: at the first gift with a file not
// yet kept, else where their records go. Later steps are reached by the
// play functions, as a witness would.
const mira: Resident = { ...lily, id: 'r2', slug: 'mira', name: 'Mira', state: 'forming', admission: 'forming', first_contact_at: null, chat_model: null };

const gifts: Gift[] = [
  { key: 'identity', title: 'A name and a face', writes: ['IDENTITY.md'], guidance: 'Who they are when someone asks: a name, a look, a voice.' },
  { key: 'soul', title: 'What they hold to', writes: ['SOUL.md'], guidance: LONG },
  { key: 'trials', title: 'Their trials', writes: [], guidance: 'What a new model must keep to be them.' },
];

const kept = [
  { name: 'IDENTITY.md', content: '# Mira\n\nA gardener who reads.' },
  { name: 'SOUL.md', content: 'Kindness first; then the truth, kindly.' },
];

const examples = [{ set: 'gardener', prompt: 'A gardener who reads', files: [{ file: 'SOUL.md', gift: 'soul', title: 'What they hold to', content: 'Patience with slow things.' }] }];

const begin = async ({ canvasElement }: { canvasElement: HTMLElement }) => {
  await userEvent.click(within(canvasElement).getByRole('button', { name: 'Begin' }));
};

const meta = {
  title: 'Onboarding/Creation',
  component: Creation,
  args: { onWoken: fn() },
  parameters: env({ width: 'full', api: { me: { ...me, key: { present: true } }, gifts, creationExamples: examples } }),
} satisfies Meta<typeof Creation>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Opening: Story = {};

/** Waking someone new from a house that has residents: Back leaves the flow. */
export const OpeningCancellable: Story = { args: { onCancel: fn() } };

export const Threshold: Story = { play: begin };

/** No OpenRouter key stored yet: the threshold asks for one. */
export const ThresholdNoKey: Story = { play: begin, parameters: env({ width: 'full', api: { me } }) };

export const Resuming: Story = { args: { resume: mira, onLeave: fn() }, parameters: env({ width: 'full', api: { gifts: PENDING, files: PENDING } }) };

export const ResumeFailed: Story = { args: { resume: mira }, parameters: env({ width: 'full', api: { gifts: fail(500), files: fail(500) } }) };

/** Picked up at the first gift whose file is not kept. */
export const GiftResumed: Story = { args: { resume: mira, onLeave: fn() }, parameters: env({ width: 'full', api: { gifts, files: [], creationExamples: examples } }) };

/** Every file kept: picked up at where their records go. */
export const KeepingResumed: Story = { args: { resume: mira, onLeave: fn() }, parameters: env({ width: 'full', api: { gifts, files: kept } }) };

export const GiftNarrow: Story = { args: { resume: mira }, parameters: env({ width: 'narrow', api: { gifts, files: [], creationExamples: examples } }) };
