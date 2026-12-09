import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { SuccessionHeaderEnd, SuccessionMenu } from './Menu';
import { SuccessionRow } from './Subjects';
import { at, reads } from './storyData';

// The succession's menu and its header controls (client#22; the Settings
// board), and its row under her in the Subjects sheet (client#21; the Main board).
const meta: Meta<typeof SuccessionMenu> = {
  title: 'Succession/Menu',
  component: SuccessionMenu,
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Underway: Story = {};
export const Ended: Story = { parameters: env({ api: reads(at('rehearsed', { dry_run: true, ended_at: '2026-12-04T08:00:00Z' })) }) };
export const HeaderEnd: Story = { parameters: env({ api: reads(at('forked', { dry_run: true })) }), render: () => <SuccessionHeaderEnd /> };
export const SubjectsRow: Story = {
  parameters: env({
    api: reads(at('encounter'), undefined, { needsYou: [{ kind: 'succession_room', about: { page: 'encounter', words: 'Her turn has run 25 minutes' }, long: false, counted: true, ref: 1, screen: 'succession', since: '2026-12-03T14:02:00Z' }] }),
  }),
  render: () => <SuccessionRow residentId="r1" slug="lily" shown />,
};
export const SubjectsRowNothing: Story = { parameters: env({ api: reads(null) }), render: () => <SuccessionRow residentId="r1" slug="lily" shown /> };
