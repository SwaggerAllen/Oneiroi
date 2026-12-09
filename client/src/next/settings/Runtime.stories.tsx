import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { notAnthropic, onPlatform, runnerLimited, runnerNeverHeard, runnerOffline, runnerOnline } from '../shell/runnerData';
import { Runtime } from './Runtime';

// Where her turns run (brain#154, #158): the platform or the runner, its backend, and what happens while it is offline.
const meta = { title: 'Settings/Runtime', component: Runtime } satisfies Meta<typeof Runtime>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OnThePlatform: Story = { parameters: env({ api: { runtime: onPlatform } }) };
export const RunnerOnline: Story = { parameters: env({ api: { runtime: runnerOnline } }) };
export const RunnerOffline: Story = { parameters: env({ api: { runtime: runnerOffline } }) };
export const RunnerNeverHeard: Story = { parameters: env({ api: { runtime: runnerNeverHeard } }) };
export const RunnerLimited: Story = { parameters: env({ api: { runtime: runnerLimited } }) };
export const ModelNotAnthropic: Story = { parameters: env({ api: { runtime: notAnthropic } }) };
export const Narrow: Story = { parameters: env({ api: { runtime: runnerOffline }, width: 'narrow' }) };
