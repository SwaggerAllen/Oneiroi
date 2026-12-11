import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Notifications } from './Notifications';

// What this device can do comes from the browser itself (shell/push.ts),
// so the device line follows whatever browser shows the story.
const meta = { title: 'Settings/Notifications', component: Notifications } satisfies Meta<typeof Notifications>;
export default meta;
type Story = StoryObj<typeof meta>;

// Two devices, one turned on at each origin; neither is this browser's
// in a story, whose own subscription is whatever the viewer's browser holds.
const devices = [
  { endpoint: 'https://web.push.apple.com/story-one', origin: 'https://oneiroi.onrender.com', subscribed_at: '2026-11-20T10:00:00Z' },
  { endpoint: 'https://fcm.googleapis.com/fcm/send/story-two', origin: 'https://oneiroi.ai', subscribed_at: '2026-12-08T09:00:00Z' },
];
const on = { enabled: true, public_key: 'pk', devices: 2, subscriptions: devices, answered: 'subscribed' as const, answered_at: '2026-11-20T10:00:00Z' };

export const Subscribed: Story = { parameters: env({ api: { pushConfig: on } }) };
export const NotRecorded: Story = {
  parameters: env({ api: { pushConfig: { ...on, devices: 1, subscriptions: [{ ...devices[0], origin: null }] } } }),
};
export const Declined: Story = { parameters: env({ api: { pushConfig: { ...on, devices: 0, subscriptions: [], answered: 'declined' } } }) };
export const NotSetUp: Story = { parameters: env({ api: { pushConfig: { enabled: false, public_key: null, devices: 0, subscriptions: [], answered: null, answered_at: null } } }) };
export const Loading: Story = { parameters: env({ api: { pushConfig: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { pushConfig: fail() } }) };
