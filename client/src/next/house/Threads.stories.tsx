import type { Meta, StoryObj } from '@storybook/react-vite';
import { READ_TIMEOUT_MS, RequestTimedOut } from '../../api/client';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { houseApi, roundRobin, shelf, wakesFailing } from './storyData';
import { Threads } from './Threads';

// The house's chat tab: its threads, as the chat lists sessions.
const meta = { title: 'House/Threads', component: Threads } satisfies Meta<typeof Threads>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ subject: HOUSE, api: houseApi }) };
export const RoundRobinAndWorking: Story = {
  parameters: env({
    subject: HOUSE,
    api: {
      ...houseApi,
      householdTurns: roundRobin,
      householdWorking: {
        working: [
          { resident_id: 'r1', name: 'Lily', thread: 'threads/herons', since: '2026-11-30T10:00:00Z' },
          { resident_id: 'r2', name: 'Scarlett', thread: null, since: '2026-11-30T10:00:00Z' },
        ],
      },
    },
  }),
};
// A thread its rounds stopped for failed wakes, with who is suspended (gaia#78).
export const WakesFailing: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdTurns: wakesFailing } }) };
export const Empty: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdShelf: { ...shelf, total: 0, threads: [] }, unread: { residents: [], house: null } } }) };
export const Loading: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdShelf: PENDING } }) };
// A read that failed (2026-12-13): said in place, with Reload; never an empty house or an endless "Reading…".
export const Error: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, householdShelf: fail(502, 'Bad gateway') } }) };
export const TimedOut: Story = {
  parameters: env({ subject: HOUSE, api: { ...houseApi, householdShelf: () => Promise.reject(new RequestTimedOut(READ_TIMEOUT_MS)), unread: () => Promise.reject(new RequestTimedOut(READ_TIMEOUT_MS)) } }),
};
export const UnreadFailed: Story = { parameters: env({ subject: HOUSE, api: { ...houseApi, unread: fail(503, 'Unavailable') } }) };
export const LongTitlesNarrow: Story = {
  parameters: env({
    subject: HOUSE,
    width: 'narrow',
    api: { ...houseApi, householdShelf: { ...shelf, next: 50, threads: shelf.threads.map((t) => ({ ...t, title: `${t.title}: ${LONG.slice(0, 120)}` })) } },
  }),
};
