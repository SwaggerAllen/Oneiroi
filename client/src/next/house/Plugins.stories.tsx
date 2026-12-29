import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { ActivityPlugins } from './Plugins';
import { pluggedOverview, pluginApi, residentOverview } from './pluginStoryData';
import { housePlugins } from './storyData';

// The household's activity plugins in Setting up (sunna/queue#34).
const meta = { title: 'House/Activity plugins', component: ActivityPlugins, args: { overview: pluggedOverview } } satisfies Meta<typeof ActivityPlugins>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = pluginApi) => env({ subject: HOUSE, api, hash: '#/work' });
const enabled = { plugins: housePlugins.plugins.map((p) => (p.key === 'influencer' ? { ...p, state: 'enabled' as const, needs: p.needs.map((n) => ({ ...n, met: true })), enabled: { by: 'Andrew', at: '2026-12-20T10:00:00Z', note: 'for the community' } } : p)) };

export const Conditional: Story = { parameters: on() };
export const EnableRefused: Story = { parameters: on({ ...pluginApi, enableActivityPlugin: fail(422, 'influencer needs your attested subscription to the community list first.') }) };
export const Enabled: Story = { parameters: on({ ...pluginApi, activityPlugins: enabled }) };
export const DisableRefused: Story = {
  parameters: on({ ...pluginApi, activityPlugins: enabled, disableActivityPlugin: fail(422, "the schedule community names influencer-day, which holds influencer's activities: remove the schedule or point it at another template first.") }),
};
export const AsAResident: Story = { args: { overview: residentOverview }, parameters: on() };
export const Loading: Story = { parameters: on({ ...pluginApi, activityPlugins: PENDING }) };
