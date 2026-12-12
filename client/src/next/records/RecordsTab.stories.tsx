import type { Meta, StoryObj } from '@storybook/react-vite';
import { me } from '../../stories/data';
import { env } from '../../stories/env';
import type { ApiMocks } from '../../stories/mockApi';
import { RecordsTab } from './RecordsTab';
import { annotations, books, diff, docContext, kinds, lease, library, memoryReports, read, readback, routes, versions } from './storyData';

// The whole tab, one story per page its stack's top can name.
const meta = { title: 'Records/RecordsTab', component: RecordsTab, args: { residentId: 'r1', path: '' } } satisfies Meta<typeof RecordsTab>;
export default meta;
type Story = StoryObj<typeof meta>;

const all: ApiMocks = {
  library,
  kinds,
  routes,
  books,
  versions,
  diff,
  me: { ...me, folder: 'andrew' },
  documentRead: read(),
  acquireLease: lease,
  citedBy: [],
  documentReacts: [],
  reactVocabulary: [],
  documentContext: docContext,
  memoryAnnotations: annotations(),
  memoryReports,
  memoryReport: readback(),
};
const at = (path: string): Story => ({ args: { path }, parameters: env({ api: all, hash: `#/r/lily/records/${path}` }) });

export const TheTree: Story = { parameters: env({ api: all }) };
export const ARecord = at('doc/notes/the-lake.md');
export const ItsHistory = at('history/notes/the-lake.md');
export const Editing = at('edit/notes/the-lake.md');
export const FolderSettings = at('folder/notes');
export const NewRecord = at('new');
export const Paste = at('paste');
export const Book = at('book');
export const MemoryReports = at('reports');
export const AMemoryReport = at('reports/3');
