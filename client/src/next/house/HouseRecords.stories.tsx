import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { HouseRecords } from './HouseRecords';
import { docContext, files, houseApi, weekDoc } from './storyData';

// The house's records tab: its repository as a tree, and one record open.
const meta = { title: 'House/Records', component: HouseRecords, args: { path: '' } } satisfies Meta<typeof HouseRecords>;
export default meta;
type Story = StoryObj<typeof meta>;

const api = { ...houseApi, householdRead: weekDoc, documentContext: docContext };

export const Tree: Story = { parameters: env({ subject: HOUSE, api }) };
export const ADocument: Story = { args: { path: 'doc/plans/week.md' }, parameters: env({ subject: HOUSE, api }) };
export const AThread: Story = { args: { path: 'doc/threads/checkin-2026-11-30-morning' }, parameters: env({ subject: HOUSE, api: houseApi }) };
export const EmptyTree: Story = { parameters: env({ subject: HOUSE, api: { ...api, householdFiles: { ...files, documents: [] } } }) };
export const Loading: Story = { args: { path: 'doc/plans/week.md' }, parameters: env({ subject: HOUSE, api: { ...api, householdFiles: PENDING, householdRead: PENDING } }) };
export const Unreadable: Story = { args: { path: 'doc/plans/gone.md' }, parameters: env({ subject: HOUSE, api: { ...api, householdRead: fail(404, 'No such record.') } }) };
export const LongNarrow: Story = {
  args: { path: 'doc/plans/week.md' },
  parameters: env({ subject: HOUSE, width: 'narrow', api: { ...api, householdRead: { ...weekDoc, content: `# ${LONG}\n\n${LONG}` } } }),
};
// The house's files could not be read (2026-12-13): said in the tree's place, with Reload.
export const FilesFailed: Story = { parameters: env({ subject: HOUSE, api: { ...api, householdFiles: fail(502, 'Bad gateway') } }) };
