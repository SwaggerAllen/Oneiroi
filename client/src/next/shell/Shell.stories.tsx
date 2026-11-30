import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { Header } from './Header';
import { OfflineBar } from './OfflineBar';
import { TabBar } from './TabBar';

// The shell's pieces in each state the canvas drew (ChatLive, ChatOffline):
// one story per state, the state's name as the variation's.
const meta: Meta = { title: 'Shell/Pieces' };
export default meta;

export const Idle: StoryObj = {
  parameters: env({ shell: { presence: { state: 'idle', lastReply: '2026-11-10T09:02:00' }, connection: 'connected' } }),
  render: () => <Header name="Lily" waiting={3} />,
};

export const UsingATool: StoryObj = {
  parameters: env({ shell: { presence: { state: 'tool', detail: 'document_write', since: Date.now() - 14_000 }, connection: 'connected' } }),
  render: () => <Header name="Lily" waiting={3} />,
};

export const Offline: StoryObj = {
  parameters: env({ shell: { presence: { state: 'writing', since: Date.now() - 9_000 }, connection: 'offline', offlineSince: Date.now() - 5000 } }),
  render: () => (
    <>
      <Header name="Lily" waiting={0} />
      <OfflineBar onReconnect={() => undefined} />
    </>
  ),
};

export const Tabs: StoryObj = {
  parameters: env({ shell: { connection: 'connected' } }),
  render: () => <TabBar active="records" onSelect={() => undefined} />,
};
