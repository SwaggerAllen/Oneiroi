import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { env } from '../../stories/env';
import { Header } from './Header';

// The header in each state the canvas drew (ChatLive, ChatOffline): the
// presence line comes from the store, the rest from args.
const meta = {
  title: 'Shell/Header',
  component: Header,
  args: { name: 'Lily', waiting: 3, onSubject: fn(), onBell: fn(), onSettings: fn() },
  parameters: env({ shell: { presence: { state: 'idle', lastReply: '2026-11-10T09:02:00' }, connection: 'connected' } }),
} satisfies Meta<typeof Header>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Idle: Story = {};

export const NothingWaiting: Story = { args: { waiting: 0 } };

export const Failing: Story = { args: { failing: true } };

export const UnreadElsewhere: Story = { args: { unreadElsewhere: true } };

export const UsingATool: Story = {
  parameters: env({ shell: { presence: { state: 'tool', detail: 'document_write', since: Date.now() - 14_000 }, connection: 'connected' } }),
};

export const Writing: Story = {
  parameters: env({ shell: { presence: { state: 'writing', since: Date.now() - 9_000 }, connection: 'connected' } }),
};

export const Reconnecting: Story = {
  parameters: env({ shell: { presence: { state: 'idle' }, connection: 'connecting' } }),
};

export const Offline: Story = {
  parameters: env({ shell: { presence: { state: 'idle' }, connection: 'offline' } }),
};

export const NoSearch: Story = { args: { search: false } };

export const LongNameNarrow: Story = {
  args: { name: 'Persephone-Alexandrina of the Long Afternoon', waiting: 128, failing: true, unreadElsewhere: true },
  parameters: env({ width: 'narrow', shell: { presence: { state: 'tool', detail: 'household_promote_with_a_long_tool_name', since: Date.now() - 140_000 }, connection: 'connected' } }),
};

// Her runner's chip (brain#158), when her turns run on one.
export const RunnerOnline: Story = { args: { runner: { tone: 'online', text: 'Runner online' } } };
export const RunnerOffline: Story = { args: { runner: { tone: 'offline', text: 'Runner offline since 13:40 · holding 2' } } };
export const RunnerLimited: Story = { args: { runner: { tone: 'limited', text: 'Runner limited until 15:00' } } };
