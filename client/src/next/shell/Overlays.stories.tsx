import type { Meta, StoryObj } from '@storybook/react-vite';
import { me } from '../../stories/data';
import { env, HOUSE, type StoryEnv } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import type { Overlay } from '../state/store';
import { Overlays } from './Overlays';
import { hers, longNeeds, needs, noPush, residents, theme, unread } from './storyData';
import { stoppedTwo } from '../house/storyData';
import type { NeedsYouEntry } from '../../api/types';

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

// Her coder's entries (truss): two permission prompts, primary and secondary,
// each answered alone; the daemon offline with letters held; a wake that
// found the wrong conversation. Cast: the generated kinds do not carry them yet.
const inFour = () => new Date(Date.now() + 4 * 60_000).toISOString();
const coderEntries = [
  {
    kind: 'coder_permission', ref: 'p1', since: '2026-12-13T10:00:00Z', screen: 'bell', long: false, counted: true,
    about: { request_id: 'p1', step: '123.8', role: 'primary', runtime: 'claude-code', tool: 'Bash', summary: 'npm run build-storybook', delegation_id: null, expires_at: inFour() },
  },
  {
    kind: 'coder_permission', ref: 'p2', since: '2026-12-13T10:01:00Z', screen: 'bell', long: false, counted: true,
    about: { request_id: 'p2', step: '123.8', role: 'secondary', runtime: 'codex', tool: 'apply_patch', summary: 'Edit client/src/next/settings/TrussDaemon.tsx', delegation_id: 'd1', expires_at: inFour() },
  },
  { kind: 'truss_offline', ref: 'studio', since: '2026-12-13T08:00:00Z', screen: 'settings', long: false, counted: true, about: { machine: 'studio', since: '2026-12-13T07:58:00Z', held_letters: 2 } },
  { kind: 'truss_wrong_target', ref: 'w1', since: '2026-12-13T09:30:00Z', screen: 'settings', long: false, counted: true, about: { machine: 'studio', slug: 'lily', runtime: 'codex', session_key: 'codex:019b-session' } },
  // A start for a step with no conversation open failed and is parked (truss#10).
  {
    kind: 'truss_start_needed', ref: 'start-needed:r1', since: '2026-12-13T09:50:00Z', screen: 'settings', long: false, counted: true,
    about: { resident_id: 'r1', machine: 'studio', slug: 'lily', runtime: 'codex', command: 'oneiroi-codex lily', reason: 'parked', held_letters: 2 },
  },
] as unknown as NeedsYouEntry[];

// Her primary has no daemon registered at all (truss#10): the command still given, Try again answering "no_daemon".
const noDaemon = [
  {
    kind: 'truss_start_needed', ref: 'start-needed:r1', since: '2026-12-13T09:50:00Z', screen: 'settings', long: false, counted: true,
    about: { resident_id: 'r1', machine: null, slug: 'lily', runtime: 'claude-code', command: 'oneiroi-claude-code lily', reason: 'no_daemon', held_letters: 1 },
  },
] as unknown as NeedsYouEntry[];

export const BellHerCoder: Story = { parameters: open('bell', { api: { needsYou: coderEntries, retryStartNeeded: { result: 'parked' } } }) };
export const BellStartNeededNoDaemon: Story = { parameters: open('bell', { api: { needsYou: noDaemon, retryStartNeeded: { result: 'no_daemon' } } }) };
export const BellHerCoderNarrow: Story = { parameters: open('bell', { width: 'narrow', api: { needsYou: coderEntries } }) };
