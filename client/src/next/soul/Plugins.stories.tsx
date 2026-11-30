import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Plugins } from './Plugins';
import { plugins } from './storyData';

const meta = { title: 'Soul/Plugins', component: Plugins, args: { onBack: () => undefined } } satisfies Meta<typeof Plugins>;
export default meta;
type Story = StoryObj<typeof meta>;

/** One first-party plugin on, one installable off, and her proposal to switch it on. */
export const Typical: Story = { parameters: env({ api: { plugins } }) };

export const Empty: Story = { parameters: env({ api: { plugins: { plugins: [], proposals: [] } } }) };

export const Loading: Story = { parameters: env({ api: { plugins: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { plugins: fail(500) } }) };

export const LongTextNarrow: Story = {
  parameters: env({ width: 'narrow', api: { plugins: { ...plugins, plugins: plugins.plugins.map((p) => ({ ...p, about: LONG })), proposals: plugins.proposals.map((p) => ({ ...p, note: LONG })) } } }),
};
