import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { UpdateBar } from './UpdateBar';

const meta = { title: 'Shell/UpdateBar', component: UpdateBar, parameters: env({ shell: { newBuild: true } }) } satisfies Meta<typeof UpdateBar>;
export default meta;
type Story = StoryObj<typeof meta>;

export const NewBuild: Story = {};

/** The same build: nothing shows. */
export const Current: Story = { parameters: env({ shell: { newBuild: false } }) };

export const Narrow: Story = { parameters: env({ width: 'narrow', shell: { newBuild: true } }) };
