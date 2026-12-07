import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import type { WorkLine } from '../../api/types';
import { fail, type ApiMocks } from '../../stories/mockApi';
import { houseCeiling, oldServer, overrun, twoRuns } from './storyData';
import { LineStatus } from './Work';

// A resident's line on the house queue (sunna#96, #162, #166, #169): each
// live run apart, how many it may hold at once with the household's limit
// beside it, a witness's setting of N, the house's own ceiling on N for a
// witness of the household (sunna#179), and an overrun past the cap.
const meta = { title: 'House/Work/Her line', component: LineStatus, args: { residentId: 'r1', name: 'Lily', witness: true } } satisfies Meta<typeof LineStatus>;
export default meta;
type Story = StoryObj<typeof meta>;

const line = (work: WorkLine, more: ApiMocks = {}) => env({ subject: HOUSE, api: { work, ...more } });

export const TwoRuns: Story = { parameters: line(twoRuns) };
export const TwoRunsAsResident: Story = { args: { witness: false }, parameters: line(twoRuns) };
export const Overrun: Story = { parameters: line(overrun) };
export const OneRun: Story = { parameters: line({ ...twoRuns, runs: twoRuns.runs?.slice(0, 1) }) };
export const Resting: Story = { parameters: line({ ...twoRuns, runs: [], running_act: null, running_key: null, running_since: null, running_task: null, rested: 'holding: nothing is ready' }) };
// A server from before task 27: no runs, N or money, its one run from `running_*`.
export const OldServer: Story = { parameters: line(oldServer) };
// Setting N is refused by the server, naming the limit; shown as it says it.
export const SetRefused: Story = { parameters: line(twoRuns, { setWorkParallel: fail(422, 'Above the household limit: M is 3.') }) };
// A witness of the household on the house's queue: the house's own ceiling
// on N, set or cleared with a note (sunna#179).
export const HouseCeilingUnset: Story = { args: { householdId: 'h1' }, parameters: line(twoRuns) };
export const HouseCeilingSet: Story = { args: { householdId: 'h1' }, parameters: line(houseCeiling) };
