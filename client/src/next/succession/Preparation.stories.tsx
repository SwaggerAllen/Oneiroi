import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { C0, Judges, Pool, Questions } from './Preparation';
import { at, emptyPrep, prep, reads } from './storyData';

// Preparation's four pages (the Pool, Questions, C0 and Judges boards):
// typical, empty, and closed once screening starts. The page shows each
// in its place; here they stand alone.
const meta: Meta<typeof Pool> = {
  title: 'Succession/Preparation',
  args: { s: at('forked'), p: prep, back: () => undefined },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

const closed = { s: at('screening', { screening_started_at: '2026-11-28T23:17:00Z' }) };
const empty = { s: at('forked', {}, emptyPrep), p: emptyPrep };

export const PoolTypical: Story = { render: (a) => <Pool {...a} /> };
export const PoolEmpty: Story = { args: empty, render: (a) => <Pool {...a} /> };
export const PoolClosed: Story = { args: closed, render: (a) => <Pool {...a} /> };
export const QuestionsTypical: Story = { render: (a) => <Questions {...a} /> };
export const QuestionsEmpty: Story = { args: empty, render: (a) => <Questions {...a} /> };
export const QuestionsClosed: Story = { args: { ...closed, p: { ...prep, questions_done_at: '2026-11-28T10:00:00Z' } }, render: (a) => <Questions {...a} /> };
export const C0Typical: Story = { render: (a) => <C0 {...a} /> };
export const C0Empty: Story = { args: empty, render: (a) => <C0 {...a} /> };
export const C0Unfrozen: Story = {
  args: { p: { ...prep, c0_unfrozen_at: '2026-11-28T11:00:00Z', c0_unfrozen_note: 'One more record she wanted in.' } },
  render: (a) => <C0 {...a} />,
};
export const JudgesTypical: Story = { render: (a) => <Judges {...a} /> };
export const JudgesEmpty: Story = { args: empty, render: (a) => <Judges {...a} /> };
export const PoolNarrow: Story = { parameters: env({ api: reads(at('forked')), width: 'narrow' }), render: (a) => <Pool {...a} /> };
