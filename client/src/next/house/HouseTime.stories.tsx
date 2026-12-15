import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { HouseTime } from './HouseTime';
import { houseApi, roundRobin, turns, wakesFailing } from './storyData';

// The house's time tab: its check-ins, how it talks, its activity.
const meta = { title: 'House/Time', component: HouseTime } satisfies Meta<typeof HouseTime>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OnTheSheet: Story = { parameters: env({ subject: HOUSE, api: houseApi }) };
export const RoundRobin: Story = {
  parameters: env({
    subject: HOUSE,
    api: {
      ...houseApi,
      householdTurns: roundRobin,
      householdActivity: {
        activity: [
          { kind: 'wake', at: '2026-11-30T10:00:00Z', resident_id: 'r1', name: 'Lily', channel: 'turn', causes: [{ kind: 'turn', turn_id: '3', thread: 'threads/herons' }], delivered: true, read_at: null, wake_id: 'w1' },
          { kind: 'mention', at: '2026-11-30T09:59:00Z', resident_id: 'r2', name: 'Scarlett', channel: 'mention', causes: [{ kind: 'mention', by: 'Andrew', thread: 'threads/tea' }], delivered: false, read_at: null, wake_id: 'w2' },
          { kind: 'letter', at: '2026-11-30T09:58:00Z', resident_id: 'r1', name: 'Lily', number: 12, from: 'claude-code', to: 'Oneiroi chat', in_reply_to: null, read_by: [] },
        ],
      },
    },
  }),
};
// Failed wakes (gaia#78): the turns' words, a thread stopped for them, a suspension with Clear.
export const WakesFailing: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdTurns: wakesFailing } }) };
export const IdleSheet: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdTurns: { ...turns, sheet: { fenced: false, queue: [], live: null, lately: [] } } } }) };
export const NoCheckins: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, houseCheckins: { zone: null, checkins: [] } } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, houseCheckins: PENDING, householdTurns: PENDING } }) };
export const NoHousehold: Story = { parameters: env({ subject: HOUSE, api: { houseCheckins: fail(404, 'No household.'), householdTurns: fail(404, 'No household.') } }) };
export const Narrow: Story = { parameters: env({ subject: HOUSE, api: houseApi, width: 'narrow' }) };
