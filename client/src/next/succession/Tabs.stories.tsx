import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { SuccessionTabs } from './Tabs';
import { at, reads } from './storyData';

// The succession's own tab bars, in the shell's place at the bottom.
const meta: Meta<typeof SuccessionTabs> = {
  title: 'Succession/Tabs',
  component: SuccessionTabs,
  args: { path: 'questions' },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const StepOwn: Story = {};
export const StepThread: Story = { args: { path: 'questions/thread' } };
export const StepNoThreadYet: Story = { args: { path: 'c0' }, parameters: env({ api: reads(at('forked'), undefined, { successionThread: { entries: [] } }) }) };
export const Deliberation: Story = { args: { path: 'deliberation/panel' } };
