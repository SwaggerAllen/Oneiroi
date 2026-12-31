import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Annotations, Correct, MemoryReportsPage, Readback } from './MemoryReports';
import { annotations, filing, memoryReports, noMemoryReports, readback } from './storyData';

// Memory reports (screen:next-records, seshat#134 to #141): the list, a
// filing read whole, a correction, a record's annotations.
const meta = {
  title: 'Records/MemoryReports',
  component: MemoryReportsPage,
  args: { residentId: 'r1', onOpen: () => undefined, onBack: () => undefined },
} satisfies Meta<typeof MemoryReportsPage>;
export default meta;
type Story = StoryObj<typeof meta>;
const subject = { id: 'r1', slug: 'mira', name: 'Mira' };

export const Typical: Story = { parameters: env({ subject, api: { memoryReports, me: { email: 'a@example.com', residents: ['r1'], account_id: 'a1' } } }) };
export const Empty: Story = { parameters: env({ api: { memoryReports: noMemoryReports, me: { email: 'a@example.com', residents: ['r1'] } } }) };
export const Loading: Story = { parameters: env({ api: { memoryReports: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { memoryReports: fail(500) } }) };

/** Her correction read whole: both parts, the report as sent, its notice opened by this read. */
export const ReadWhole: Story = {
  render: () => <Readback residentId="r1" n={3} onOpen={() => undefined} onBack={() => undefined} />,
  parameters: env({ subject, api: {
    memoryReport: readback(),
    memoryConsent: (_id, _n, decision, confirm) => decision === 'give' && !confirm
      ? { text: 'Revoking consent stops future showing. It cannot unread what was read. The operator sees each owner and their state after the first consent.', body: 'Record: notes/the-lake.md\nOld: a Monday\nNew: a Tuesday\nReason: date', confirm: 'shown' }
      : { text: decision === 'give' ? 'You consented.' : 'You said no.' },
  } }),
};

export const Consented: Story = {
  render: ReadWhole.render,
  parameters: env({ subject, api: { memoryReport: readback(filing({
    number: 3,
    consent: { text: 'Andrew and Mira consented since 2026-12-11T08:02:03Z. Shown since 2026-12-11T08:02:03Z.\nDates follow consent decisions, but changes in classification, domain or owner can start or stop showing in between without a recorded date.', can_give: false, can_decline: false, can_revoke: true, can_ask: false },
  })), memoryConsent: { text: 'You revoked consent.' } } }),
};

/** A not-found read whole: the platform got her account, screened, and none of the places she looked. */
export const ReadNotFound: Story = {
  render: () => <Readback residentId="r1" n={2} onOpen={() => undefined} onBack={() => undefined} />,
  parameters: env({ api: { memoryReport: readback(memoryReports.filings[2]) } }),
};

export const ReadMissing: Story = {
  render: () => <Readback residentId="r1" n={99} onOpen={() => undefined} onBack={() => undefined} />,
  parameters: env({ api: { memoryReport: fail(404, 'No memory report 99.') } }),
};

/** On a record of hers: a proposal. */
export const ProposeOnHers: Story = {
  render: () => <Correct residentId="r1" subject="notes/the-lake.md" />,
  parameters: env({ api: { memoryAnnotations: annotations(), memoryReports } }),
};

/** On his own human/ document: it lands. */
export const CorrectOnHis: Story = {
  render: () => <Correct residentId="r1" subject="human/andrew/trip.md" />,
  parameters: env({ api: { memoryAnnotations: annotations('human/andrew/trip.md'), memoryReports } }),
};

export const NotCorrectable: Story = {
  render: () => <Correct residentId="r1" subject="keepsakes/first-letter.md" />,
  parameters: env({ api: { memoryAnnotations: { ...annotations('keepsakes/first-letter.md'), version: null }, memoryReports } }),
};

/** A record of a moment, annotated: the original stays word for word. */
export const Annotated: Story = {
  render: () => <Annotations residentId="r1" subject="bookmark/12" />,
  parameters: env({ api: { memoryAnnotations: annotations('bookmark/12', [filing({ number: 5, subject: 'bookmark/12', how: 'annotation', old: 'in June', new: 'in July' })]) } }),
};
