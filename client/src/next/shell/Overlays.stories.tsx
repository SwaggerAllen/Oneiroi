import type { Meta, StoryObj } from '@storybook/react-vite';
import { me } from '../../stories/data';
import { env, HOUSE, type StoryEnv } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import type { Overlay } from '../state/store';
import { Overlays } from './Overlays';
import { hers, longNeeds, needs, noPush, residents, theme, unread } from './storyData';
import { stoppedTwo } from '../house/storyData';

// The sheets over the shell (the bell, settings, the subject menu,
// feedback, notifications, theme): `overlay` in the store picks which.
const api: ApiMocks = { me, residents, unread, needsYou: needs, waitingOnHer: hers, pushConfig: noPush, theme };

const open = (overlay: Overlay, more: Omit<StoryEnv, 'shell'> = {}) =>
  env({ ...more, api: { ...api, ...more.api }, shell: { overlay } });

const meta = { title: 'Shell/Overlays', component: Overlays } satisfies Meta<typeof Overlays>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Bell: Story = { parameters: open('bell') };

export const BellEmpty: Story = { parameters: open('bell', { api: { needsYou: [], waitingOnHer: [] } }) };

export const BellLoading: Story = { parameters: open('bell', { api: { needsYou: PENDING, waitingOnHer: PENDING } }) };

export const BellFailed: Story = { parameters: open('bell', { api: { needsYou: fail(500), waitingOnHer: fail(500) } }) };

/** Asking whether she may reach you: push configured and unanswered. */
export const BellAsksNotifications: Story = {
  parameters: open('bell', { api: { needsYou: [], pushConfig: { ...noPush, enabled: true, public_key: 'k', answered: null, answered_at: null } } }),
};

export const BellOperator: Story = {
  parameters: open('bell', {
    api: {
      me: { ...me, roles: ['super_admin'] },
      operatorQueue: {
        open: [{ number: 3, what: 'A backup failed twice for mira', why: null, raised_by: 'system', links: [], key: null, status: 'open', note: null, raised_at: '2026-11-29T22:00:00Z', closed_at: null, closed_by: null }],
        closed: [],
      },
    },
  }),
};

// A stop that paused two runs (brain#167): both listed, one Resume for all.
export const BellWorkStoppedTwoRuns: Story = { parameters: open('bell', { api: { needsYou: [stoppedTwo] } }) };
// From a server before task 27: the entry names its failed run alone.
export const BellWorkStoppedOldServer: Story = { parameters: open('bell', { api: { needsYou: [{ ...stoppedTwo, about: { task: 3, act: '3.1', by: 'witness', words: stoppedTwo.about.words } }] } }) };

export const BellLongNarrow: Story = { parameters: open('bell', { width: 'narrow', api: { needsYou: longNeeds } }) };

export const Settings: Story = { parameters: open('settings') };

/** A super admin, and a resident not yet spoken to (deletable). */
export const SettingsOperator: Story = { parameters: open('settings', { subject: { id: 'r2', slug: 'mira', name: 'Mira' }, api: { me: { ...me, roles: ['super_admin'] } } }) };

export const SettingsHouse: Story = { parameters: open('settings', { subject: HOUSE }) };

export const Subjects: Story = { parameters: open('subject') };

export const SubjectsLoading: Story = { parameters: open('subject', { api: { residents: PENDING, me: PENDING } }) };

export const Feedback: Story = { parameters: open('feedback') };

export const Notifications: Story = { parameters: open('push', { api: { pushConfig: { ...noPush, enabled: true, public_key: 'k', answered: null, answered_at: null } } }) };

export const Theme: Story = { parameters: open('theme') };
