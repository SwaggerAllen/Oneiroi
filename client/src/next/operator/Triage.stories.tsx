import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Triage } from './Triage';
import { platform, report, reports } from './storyData';

const meta = { title: 'Operator/Triage', component: Triage } satisfies Meta<typeof Triage>;
export default meta;
type Story = StoryObj<typeof meta>;

const opened = {
  ...report,
  failures: [{ at: '2026-11-09T00:00:01Z', level: 'error', component: 'chat', error_kind: 'timeout', error_site: 'stream', message: 'gave up' }],
};

export const Typical: Story = { parameters: env({ api: { platform, allFeedback: reports, feedbackReport: opened } }) };

const memory = {
  ...report, kind: 'memory_report' as const, surface: null, trace_id: null, body: 'The date was wrong.',
  memory: { kind: 'correction' as const, reason: 'date', other: null, record_kind: 'journal_row', day: '2026-12-11', text: 'A correction. The date was wrong.' },
};
const consented = { ...memory, consent: { text: 'Mira and Andrew consented on 2026-12-11.', body: 'Record: journal/2026-12-10#2\nOld: Monday\nNew: Tuesday\nReason: date' } };
const waiting = { ...memory, consent: { text: 'Mira consented on 2026-12-11. Andrew outstanding.' } };
const withheld = { ...memory, consent: { text: 'Mira — consented since 2026-12-11T08:02:03Z\nWithheld: the filing’s owners or classifications have changed since consent.' } };
export const Withheld: Story = { parameters: env({ api: { platform, allFeedback: [withheld], feedbackReport: { ...withheld, failures: [] } } }) };
export const Consented: Story = { parameters: env({ api: { platform, allFeedback: [consented], feedbackReport: { ...consented, failures: [] } } }) };
export const AwaitingConsent: Story = { parameters: env({ api: { platform, allFeedback: [waiting], feedbackReport: { ...waiting, failures: [] } } }) };
export const NobodyAtTheDesk: Story = {
  parameters: env({ api: { platform: { ...platform, triage: { slug: null, from: null, note: null, set_by: null, set_at: null } }, allFeedback: [] } }),
};
export const Loading: Story = { parameters: env({ api: { platform: PENDING, allFeedback: PENDING } }) };
export const Converted: Story = { parameters: env({ api: { platform, allFeedback: reports, feedbackReport: { ...opened, ...reports[1] } } }) };
export const Narrow: Story = { parameters: env({ api: { platform, allFeedback: reports }, width: 'narrow' }) };
