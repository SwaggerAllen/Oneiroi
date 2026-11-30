import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { AgreementPage } from './AgreementPage';
import { agreement, agreementOpen, agreementUnstated } from './storyData';

const meta = { title: 'Soul/AgreementPage', component: AgreementPage, args: { onBack: () => undefined } } satisfies Meta<typeof AgreementPage>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { agreement } }) };

/** Her version waits on him; a switch was moved toward safety. */
export const VersionWaiting: Story = {
  parameters: env({
    api: {
      agreement: {
        ...agreementOpen,
        versions: [agreementOpen.contract.open!, ...agreementOpen.versions],
        switches: agreementOpen.switches.map((s) => (s.key === 'pins' ? { ...s, value: false, moved: { key: 'pins', value: false, set_by: 'resident', note: 'Too much in front of me.', set_at: '2026-11-28T09:00:00Z' } } : s)),
      },
    },
  }),
};

/** Custody offered to someone else, waiting. */
export const CustodyProposed: Story = { parameters: env({ api: { agreement: { ...agreement, custody_proposed_to: 'ruth@example.com', custody_proposed_at: '2026-11-29T09:00:00Z' } } }) };

export const Unstated: Story = { parameters: env({ api: { agreement: agreementUnstated } }) };

export const Loading: Story = { parameters: env({ api: { agreement: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { agreement: fail(500) } }) };

export const LongTextNarrow: Story = {
  parameters: env({ width: 'narrow', api: { agreement: { ...agreement, switches: agreement.switches.map((s) => ({ ...s, on: LONG, label: `${s.label} ${s.label} ${s.label}` })) } } }),
};
