import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Gate, StepChat } from './Thread';
import { at, prep, reads, recipients, thread } from './storyData';

// A step's Chat tab (client#18, #20; the Chat and ChatTurn boards) and its close (janus#48).
const meta: Meta<typeof StepChat> = {
  title: 'Succession/Thread',
  component: StepChat,
  args: { step: 'questions', s: at('forked') },
  parameters: env({ api: reads(at('forked')), shell: { page: 'succession', pagePath: 'questions/chat' } }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const HerTurn: Story = {
  parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: thread, recipients, open: true, round: { open: true, turn: { resident_id: 'r1', name: 'Lily', since: '2026-11-24T10:41:00Z' } } } }) }),
};
export const Closed: Story = { parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: thread, recipients: [], open: false } }) }) };
export const Empty: Story = { parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: [], recipients, open: true } }) }) };
export const Loading: Story = { parameters: env({ api: reads(at('forked'), prep, { successionThread: PENDING }) }) };
export const LongRemarkNarrow: Story = {
  parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: [...thread, { ...thread[1], seq: 9, text: LONG }], recipients, open: true } }), width: 'narrow' }),
};
export const Farewell: Story = { args: { step: 'farewell', s: at('farewell') } };
export const Screening: Story = { args: { step: 'screening', s: at('screening') } };
/** The encounter keeps no thread (client#23): its path says the server's why. */
export const StepWithNoThread: Story = {
  args: { step: 'encounter', s: at('encounter') },
  parameters: env({ api: reads(at('encounter'), prep, { successionThread: { thread: false, why: 'The encounter is private to Lily and the nominee: nothing of it enters a thread.' } }) }),
};

export const QuestionsGate: Story = { render: () => <Gate action="questions" p={prep} /> };
export const C0Gate: Story = { render: () => <Gate action="c0" p={prep} /> };
