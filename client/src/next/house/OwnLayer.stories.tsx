import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { OwnLayerMove, ReopenFinished } from './OwnLayer';
import { activity } from './storyData';

// Move to its own layer (sunna#131) and Reopen (sunna#132), as task #22
// had them: the draft done and the promote skipped in layer 1, the
// reviews after them, one blocked out of runs.
const draft = activity(0, { act_id: '22.1', name: 'Draft', status: 'done', view: 'done' });
const promote = activity(0, { act_id: '22.2', name: 'Promote', type: 'promote-to-house', status: 'skipped', view: 'skipped', position: 1 });
const peer = activity(1, { act_id: '22.3', name: 'Peer review', status: 'blocked', view: 'blocked', reason: 'out of runs: 20 runs with nothing moving' });
const final = activity(1, { act_id: '22.4', name: 'Final review', status: 'pending', view: 'ready', position: 1 });
const task22 = [[draft, promote], [peer, final]];
const peerDone = activity(1, { act_id: '22.3', name: 'Peer review', status: 'done', view: 'done' });

const meta = {
  title: 'House/Own layer',
  component: OwnLayerMove,
  args: { layers: task22, actId: '22.2', taskOpen: true, note: 'promote after the draft', busy: false, onMove: () => {} },
  parameters: env({ subject: HOUSE }),
} satisfies Meta<typeof OwnLayerMove>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Allowed: Story = {};
export const NoNoteYet: Story = { args: { note: '' } };
export const DoneIsAReopenFirst: Story = { args: { actId: '22.1' } };
export const AloneAlready: Story = { args: { layers: [[draft], [promote], [peer, final]] } };
export const MovedPast: Story = { args: { layers: [[draft, promote], [peerDone, final]] } };
export const Narrow: Story = { parameters: env({ subject: HOUSE, width: 'narrow' }) };

export const ReopenSkipped: Story = { render: (a) => <ReopenFinished layers={a.layers} actId="22.2" note={a.note} busy={false} onReopen={() => {}} /> };
export const ReopenRefused: Story = {
  args: { layers: [[draft, promote], [peerDone, final]] },
  render: (a) => <ReopenFinished layers={a.layers} actId="22.2" note={a.note} busy={false} onReopen={() => {}} />,
};
