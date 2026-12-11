import type { Meta, StoryObj } from '@storybook/react-vite';
import { lily } from '../../stories/data';
import { env } from '../../stories/env';
import { FirstDay } from './FirstDay';
import { agreement, chatApi, schedule } from './storyData';

// Her first week's three things, each ticked from what is so; hidden
// once all are done or the week is past.
const fresh = { ...lily, first_contact_at: new Date(Date.now() - 86_400_000).toISOString() };
const unanswered = { enabled: true, public_key: null, devices: 0, subscriptions: [], answered: null, answered_at: null };

const meta = {
  title: 'Chat/FirstDay',
  component: FirstDay,
  args: { residentId: 'r1', residentName: 'Lily' },
} satisfies Meta<typeof FirstDay>;
export default meta;
type Story = StoryObj<typeof meta>;

export const NothingDone: Story = {
  parameters: env({ api: chatApi({ residents: [fresh], schedule: schedule(false), agreement: agreement([], false), pushConfig: unanswered }) }),
};
export const OneOfThree: Story = {
  parameters: env({ api: chatApi({ residents: [fresh], agreement: agreement([], false), pushConfig: unanswered }) }),
};
export const AllDoneHidden: Story = { parameters: env({ api: chatApi({ residents: [fresh] }) }) };
export const PastFirstWeekHidden: Story = { parameters: env({ api: chatApi({ residents: [lily] }) }) };
