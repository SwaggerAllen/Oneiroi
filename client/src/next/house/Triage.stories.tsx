import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { filing207, triageApi, triageList } from './storyData';
import { HouseWork } from './Work';

// Triage (client#44): inside Work's Backlog at #/work/triage, and the
// Backlog's link and Work's header count that open it.
const meta = { title: 'House/Triage', component: HouseWork } satisfies Meta<typeof HouseWork>;
export default meta;
type Story = StoryObj<typeof meta>;

const at = (pagePath: string, api = triageApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: `#/work/${pagePath}` });

export const Triage: Story = { parameters: at('triage') };
export const BacklogLinkAndHeaderCount: Story = { parameters: at('') };
/** A filing with a priority given in triage (sunna/queue#46): its card says it, and Accept's Priority starts from it. */
export const WithPriority: Story = { parameters: at('triage', { ...triageApi, queueTriage: { ...triageList, open: [{ ...filing207, priority: 2 }, ...triageList.open.slice(1)] } }) };
export const SourceWaitsOnIt: Story = { parameters: at('triage', { ...triageApi, queueTriage: { ...triageList, open: [{ ...filing207, source_waits: true }, ...triageList.open.slice(1)] } }) };
export const Empty: Story = { parameters: at('triage', { ...triageApi, queueTriage: { open: [], decided: [], count: 0, holding: 0 } }) };
export const Loading: Story = { parameters: at('triage', { ...triageApi, queueTriage: PENDING }) };
export const Error: Story = { parameters: at('triage', { ...triageApi, queueTriage: fail(500, 'Triage could not be read.') }) };
export const Narrow: Story = { parameters: at('triage', triageApi, 'narrow') };
