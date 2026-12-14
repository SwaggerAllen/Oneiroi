import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PermissionEntry, type CoderPermissionAbout, type PermissionOutcome, type TrussEntry } from './PermissionEntry';

// Her coder's permission prompt in the bell (screen:next-bell-settings, Her
// coder): who asks to run what for which step, the runtime's description,
// the time left, and Allow and Deny, each prompt answered alone.
const inFour = () => new Date(Date.now() + 4 * 60_000).toISOString();
const entry = (about: Partial<CoderPermissionAbout> = {}): TrussEntry<CoderPermissionAbout> => ({
  kind: 'coder_permission',
  ref: 'p1',
  since: '2026-12-13T10:00:00Z',
  screen: 'bell',
  about: {
    request_id: 'p1',
    step: '123.8',
    role: 'primary',
    runtime: 'codex',
    tool: 'Bash',
    summary: 'cd client && npm run lint && npm run typecheck',
    delegation_id: null,
    expires_at: inFour(),
    ...about,
  },
});
const answers =
  (outcome: PermissionOutcome) =>
  (): Promise<PermissionOutcome> =>
    Promise.resolve(outcome);

const meta = { title: 'Shell/PermissionEntry', component: PermissionEntry, parameters: env({}) } satisfies Meta<typeof PermissionEntry>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Primary: Story = { args: { entry: entry(), onAnswer: answers('sent') } };
export const Secondary: Story = {
  args: { entry: entry({ role: 'secondary', runtime: 'claude-code', tool: 'Edit', summary: 'Edit client/src/next/shell/Overlays.tsx', delegation_id: 'd1' }), onAnswer: answers('sent') },
};
/** A long description, as the runtime sent it, wrapped on a narrow screen. */
export const LongSummaryNarrow: Story = {
  parameters: env({ width: 'narrow' }),
  args: { entry: entry({ summary: `rm -rf _build.nosync/test && ${'MIX_ENV=test mix compile --force --warnings-as-errors '.repeat(6)}` }), onAnswer: answers('sent') },
};
export const AnsweredAllowed: Story = { args: { entry: entry(), onAnswer: answers('sent'), outcome: { outcome: 'sent', decision: 'allow' } } };
export const TimedOut: Story = { args: { entry: entry({ expires_at: '2026-12-13T09:00:00Z' }), onAnswer: answers('expired'), outcome: { outcome: 'expired', decision: 'allow' } } };
export const AnsweredAtTheMachine: Story = { args: { entry: entry(), onAnswer: answers('answered_at_machine'), outcome: { outcome: 'answered_at_machine', decision: 'deny' } } };
/** The answer on its way: both buttons wait. */
export const Sending: Story = { args: { entry: entry(), onAnswer: () => new Promise<never>(() => undefined) } };
