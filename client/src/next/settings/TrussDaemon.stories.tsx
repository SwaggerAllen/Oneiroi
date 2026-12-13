import type { Decorator, Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { TrussDaemon, trussDaemonApi, type TrussRegistration } from './TrussDaemon';

// The machine's truss daemon (screen:next-settings, inside Her coder): its
// registrations, Register with the token shown once, Revoke on a second tap.
// Its routes are hand-typed outside `api` until the client is regenerated,
// so each story stands in for them here.
const online: TrussRegistration = { token_hash: 'h1', machine: 'studio', daemon_id: 'd1', online: true, since: '2026-12-13T09:00:00Z', version: '0.1.0' };
const offline: TrussRegistration = { token_hash: 'h2', machine: 'old-laptop', daemon_id: 'd2', online: false, since: '2026-12-12T22:00:00Z', version: '0.1.0' };
const fresh: TrussRegistration = { token_hash: 'h3', machine: 'windows-pc', daemon_id: null, online: false, since: null, version: null };

const pending = () => new Promise<never>(() => undefined);
const daemons =
  (list: TrussRegistration[] | 'pending'): Decorator =>
  (Story) => {
    trussDaemonApi.list = () => (list === 'pending' ? pending() : Promise.resolve(structuredClone(list)));
    trussDaemonApi.register = (machine) => Promise.resolve({ token: 'tk_7Qm2story', registration: { ...fresh, machine } });
    trussDaemonApi.revoke = () => Promise.resolve();
    return <Story />;
  };

const meta = { title: 'Settings/TrussDaemon', component: TrussDaemon, args: { canEdit: true }, parameters: env({}) } satisfies Meta<typeof TrussDaemon>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OnlineAndOffline: Story = { decorators: [daemons([online, offline])] };
export const NeverConnected: Story = { decorators: [daemons([fresh])] };
export const NoneYet: Story = { decorators: [daemons([])] };
/** What she sees: the list, nothing to change. */
export const ReadOnly: Story = { args: { canEdit: false }, decorators: [daemons([online])] };
/** Loading, or a read the server refused: nothing. */
export const Loading: Story = { decorators: [daemons('pending')] };
export const Narrow: Story = { parameters: env({ width: 'narrow' }), decorators: [daemons([online, offline])] };
