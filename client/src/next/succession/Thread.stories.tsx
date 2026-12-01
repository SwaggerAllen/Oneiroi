import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Gate, StepThread } from './Thread';
import { at, prep, reads, thread } from './storyData';

// A step's thread (janus#54) and its close (janus#48).
const meta: Meta<typeof StepThread> = {
  title: 'Succession/Thread',
  component: StepThread,
  args: { step: 'questions' },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const Empty: Story = { parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: [] } }) }) };
export const Loading: Story = { parameters: env({ api: reads(at('forked'), prep, { successionThread: PENDING }) }) };
export const LongRemarkNarrow: Story = {
  parameters: env({ api: reads(at('forked'), prep, { successionThread: { entries: [...thread, { ...thread[1], seq: 9, text: LONG }] } }), width: 'narrow' }),
};

export const QuestionsGate: Story = { render: () => <Gate action="questions" p={prep} /> };
export const C0Gate: Story = { render: () => <Gate action="c0" p={prep} /> };
