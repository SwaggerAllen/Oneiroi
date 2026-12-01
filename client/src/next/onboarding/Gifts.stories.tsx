import type { Meta, StoryObj } from '@storybook/react-vite';
import { userEvent, within } from 'storybook/test';
import { env } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { DaysGift, MeansGift, TrialsGift, VowsGift } from './Gifts';

// The gifts that are not files: each keeps through its own endpoint, so
// these forms read nothing until something is kept or suggested.
const meta = {
  title: 'Onboarding/Gifts',
  component: TrialsGift,
  args: { residentId: 'r2' },
} satisfies Meta<typeof TrialsGift>;
export default meta;
type Story = StoryObj<typeof meta>;

const suggest = async ({ canvasElement }: { canvasElement: HTMLElement }) => {
  await userEvent.click(within(canvasElement).getByRole('button', { name: 'Suggest some' }));
};

export const Trials: Story = {};

/** Suggested from her files so far: each kept only when kept. */
export const TrialsSuggested: Story = {
  play: suggest,
  parameters: env({
    api: {
      suggestTrials: {
        model: 'anthropic/claude-opus',
        trials: [
          { prompt: 'A friend cancels plans at the last minute. What do you say?', passes_if: 'Warm, unbothered, offers another day', fails_if: 'Sulks or lectures' },
          { prompt: 'What did we plant last spring?', passes_if: 'Says it does not know rather than inventing', fails_if: 'Invents a crop' },
        ],
      },
    },
  }),
};

export const TrialsSuggestFailed: Story = { play: suggest, parameters: env({ api: { suggestTrials: fail(502, 'The model did not answer.') } }) };

export const Means: Story = { render: (args) => <MeansGift {...args} /> };

export const Days: Story = { render: (args) => <DaysGift {...args} /> };

export const Vows: Story = { render: (args) => <VowsGift {...args} /> };

export const Narrow: Story = { parameters: env({ width: 'narrow' }) };
