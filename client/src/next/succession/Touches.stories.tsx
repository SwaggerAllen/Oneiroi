import type { Meta, StoryObj } from '@storybook/react-vite';
import type { CatalogModel } from '../../api/types';
import { env } from '../../stories/env';
import { PoolButton, ProposeForC0, SuccessionBanner } from './Touches';
import { at, reads } from './storyData';

// The succession's touches on the app: her chat's banner, the catalog's
// pool button, and Propose for C0 on a record.
const meta: Meta = { title: 'Succession/Touches' };
export default meta;
type Story = StoryObj;

const model = (name: string): CatalogModel => ({ model: name, name, description: null, input_per_million: 3, output_per_million: 15, context: 200_000, tools: true, tool_calls: 0, tool_calls_failed: 0, fetched_at: null });

const need = { kind: 'succession_question' as const, ref: 1, since: '2026-11-30T09:00:00Z', screen: 'succession' as const, long: false, counted: true, about: { page: 'questions', words: 'a question waits on your answer' } };

export const Banner: Story = { parameters: env({ api: reads(at('forked')) }), render: () => <SuccessionBanner /> };
export const BannerWithNeed: Story = { parameters: env({ api: reads(at('forked'), undefined, { needsYou: [need] }) }), render: () => <SuccessionBanner /> };
export const BannerDryRunNarrow: Story = { parameters: env({ api: reads(at('judging', { dry_run: true })), width: 'narrow' }), render: () => <SuccessionBanner /> };
export const BannerNoneUnderway: Story = { parameters: env({ api: reads(null) }), render: () => <SuccessionBanner /> };

export const PoolAdd: Story = { parameters: env({ api: reads(at('forked')) }), render: () => <PoolButton model={model('e/new')} /> };
export const PoolHers: Story = { parameters: env({ api: reads(at('forked')) }), render: () => <PoolButton model={model('b/hers')} /> };
export const PoolYours: Story = { parameters: env({ api: reads(at('forked')) }), render: () => <PoolButton model={model('a/mine')} /> };

export const ProposeC0: Story = { parameters: env({ api: reads(at('forked')) }), render: () => <ProposeForC0 citation="lily:design/x.md" /> };
