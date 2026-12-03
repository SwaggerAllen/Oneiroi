import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { About, Configuration } from './About';
import { at, emptyPrep, prep, reads } from './storyData';

// The pages before the steps (client#21; the About and Configuration boards).
const meta: Meta<typeof About> = {
  title: 'Succession/About',
  component: About,
  args: { s: at('forked'), p: prep },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Underway: Story = {};
export const NothingUnderway: Story = { args: { s: null, p: undefined }, parameters: env({ api: reads(null) }) };
export const Proposed: Story = { args: { s: at('proposed', { forked: false, forked_at: null, opened_at: null }), p: emptyPrep } };
export const WaitingOnBackup: Story = { args: { s: at('open', { forked: false, forked_at: null }) } };
export const ForkFailed: Story = { args: { s: at('open', { forked: false, forked_at: null, backup_url: 'https://example.com/lily.git', fork_failure: 'push refused' }) } };
export const Ended: Story = { args: { s: at('declined', { ended_note: 'Not now.', ended_at: '2026-11-24T08:00:00Z' }) } };

export const ConfigurationOpen: Story = { render: () => <Configuration s={at('forked', { backup_url: 'https://github.com/x/lily-backup', backup_visibility: 'private', backup_push: 'ok' })} />, parameters: env({ api: reads(at('forked'), emptyPrep) }) };
export const ConfigurationFixed: Story = {
  render: () => <Configuration s={at('forked')} />,
  parameters: env({ api: reads(at('forked'), prep) }),
};
export const ConfigurationNarrow: Story = { render: () => <Configuration s={at('open', { forked: false, forked_at: null })} />, parameters: env({ api: reads(at('open', { forked: false, forked_at: null }), emptyPrep), width: 'narrow' }) };
