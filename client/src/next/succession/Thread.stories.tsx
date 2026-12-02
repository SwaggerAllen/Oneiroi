import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Gate, StepThread } from './Thread';
import { at, prep, reads, thread, workspace } from './storyData';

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

// Moved into her workspace (janus#104): the house's thread view of `threads/step-questions`.
export const InItsWorkspace: Story = {
  parameters: env({
    api: reads(at('forked'), prep, {
      successionWorkspace: { workspace: { ...workspace, workspace_id: 'ws-1' } },
      workspaceRead: {
        path: 'threads/step-questions',
        title: 'The questions',
        content: '',
        trunk: { path: 'threads/step-questions/trunk.md', meta: { by: 'Oneiroi' }, body: "The questions' thread of this succession." },
        replies: [
          { path: 'threads/step-questions/replies/0001-oneiroi.md', meta: { by: 'Oneiroi', at: '2026-12-01T09:00:00Z' }, body: 'Lily added question 1.' },
          { path: 'threads/step-questions/replies/0002-andrew.md', meta: { by: 'Andrew', at: '2026-12-01T10:00:00Z' }, body: 'Ask about the river.' },
        ],
      },
    }),
  }),
};
export const InItsWorkspaceEmpty: Story = {
  parameters: env({ api: reads(at('forked'), prep, { successionWorkspace: { workspace: { ...workspace, workspace_id: 'ws-1' } }, workspaceRead: fail(404, 'no thread yet') }) }),
};
