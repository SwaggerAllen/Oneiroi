import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { CoderNoticeItem, type CoderEntry } from './CoderNotice';

// Her coder's six bell entries (contract §8), as the bell lists them.
const since = '2026-12-13T09:00:00Z';
const at = (kind: CoderEntry['kind'], about: Record<string, unknown>, screen = 'queue'): CoderEntry => ({ kind, ref: `${kind}-1`, since, screen, about });

const meta = { title: 'Shell/CoderNotice', component: CoderNoticeItem, args: { entry: at('secondary_reset', { runtime: 'codex' }, 'settings') } } satisfies Meta<typeof CoderNoticeItem>;
export default meta;
type Story = StoryObj<typeof meta>;

export const CoderLimit: Story = {
  args: {
    entry: at('coder_limit', { runtime: 'claude-code', turn_ref: 't-121', reset: '2026-12-13T20:00:00Z', blocked: ['123.8', '123.9'], refused: [{ step: '123.10', reason: 'its binding ended before the limit' }] }),
    href: '#/work',
  },
};
export const CoderLimitNoReset: Story = { args: { entry: at('coder_limit', { runtime: 'codex', turn_ref: 't-4', reset: null, blocked: ['7.2'], refused: [] }) } };
export const SecondaryLimited: Story = { args: { entry: at('secondary_limited', { runtime: 'codex', step: '123.8', reset: '2026-12-13T20:00:00Z' }, 'settings'), href: '#/settings/connections' } };
export const SecondaryReset: Story = { args: { entry: at('secondary_reset', { runtime: 'codex' }, 'settings') } };
export const LimitResetDue: Story = { args: { entry: at('limit_reset_due', { step: '123.8', runtime: 'claude-code', reset: '2026-12-13T08:00:00Z' }) } };
export const BindingEnded: Story = { args: { entry: at('binding_ended', { step: '123.8', title: 'Task 123: the client' }) } };
export const DelegationOrphaned: Story = { args: { entry: at('delegation_orphaned', { step: '123.8', delegation_id: '7d0c2a9e-1f53-4b8e-9a2c-3e4f5a6b7c8d', outcome: 'done' }) } };
export const WorkCheckDisagreed: Story = { args: { entry: at('work_check_disagreed', { step: '163.5', rest: 'running, holding: nothing of yours is ready in what is open' }) } };
export const Narrow: Story = {
  args: { entry: { ...at('coder_limit', { runtime: 'claude-code', turn_ref: 't-121', reset: null, blocked: ['123.8', '123.9', '123.10', '123.11'], refused: [] }), long: true } },
  parameters: env({ width: 'narrow' }),
};
