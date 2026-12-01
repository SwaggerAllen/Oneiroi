import type { Meta, StoryObj } from '@storybook/react-vite';
import type { Hour } from '../../api/client';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { HourPage } from './HourPage';

const at = (minutes: number) => new Date(Date.parse('2026-11-30T09:00:00Z') + minutes * 60_000).toISOString();

const hour: Hour = {
  window: { from: at(0), to: at(60), bucket_minutes: 5 },
  updated_at: at(60),
  next_at: at(65),
  since: at(-600),
  commit: 'a1b2c3d',
  deployed_at: at(-300),
  few_below: 5,
  trend: Array.from({ length: 12 }, (_, i) => ({ at: at(i * 5), units: i === 4 ? ('few' as const) : 10 + ((i * 7) % 23), failed: 0, p95_ms: 120 + i * 30 })),
  work: [
    { kind: 'job', name: 'Oneiroi.Sunna.WorkWorker', units: 42, failed: 'few', p50_ms: 1_800, p95_ms: 25_000, mean_db_ms: 120, mean_pool_wait_ms: 3 },
    { kind: 'http', name: 'GET /v1/residents/:id/needs_you', units: 310, failed: 0, p50_ms: 40, p95_ms: 160, mean_db_ms: 12, mean_pool_wait_ms: null },
    { kind: 'turn', name: 'chat', units: 'few', failed: 0, p50_ms: 9_000, p95_ms: 60_000, mean_db_ms: null, mean_pool_wait_ms: null },
  ],
  pressure: { jobs_waiting: 3, oldest_wait_s: 14, failures_by_kind: { provider_timeout: 'few' } },
};

const meta = { title: 'Hour/HourPage', component: HourPage, parameters: env({ width: 'full', api: { hour } }) } satisfies Meta<typeof HourPage>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};

/** Just deployed: nothing has run yet, no pressure read. */
export const Quiet: Story = { parameters: env({ width: 'full', api: { hour: { ...hour, trend: [], work: [], pressure: null } } }) };

export const Loading: Story = { parameters: env({ width: 'full', api: { hour: PENDING } }) };

export const Failed: Story = { parameters: env({ width: 'full', api: { hour: fail(502) } }) };

/** A phone: the table scrolls sideways inside its own box. */
export const Narrow: Story = { parameters: env({ width: 'narrow', api: { hour } }) };
