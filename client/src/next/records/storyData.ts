import type { api, Book, DocumentVersion } from '../../api/client';
import type { KindEntry, LibraryDocument, LibraryIndex, RoutesData } from '../../api/types';
import { LONG } from '../../stories/data';

// The Records stories' mock data (.storybook/README.md).

type Answer<K extends keyof typeof api> = Awaited<ReturnType<(typeof api)[K]>>;

export const doc = (d: Partial<LibraryDocument> & { path: string }): LibraryDocument => ({
  kind: d.path.split('/')[0],
  title: null,
  status: null,
  bytes: 1200,
  versions: 3,
  written_at: '2026-11-28T14:00:00Z',
  created_at: '2026-11-01T09:00:00Z',
  written_by: 'resident',
  missing_at: null,
  note: null,
  ...d,
});

const kind = (k: Partial<KindEntry> & { kind: string; label: string }): KindEntry => ({
  folder: k.kind,
  own: true,
  approvable: false,
  gated: false,
  cites: true,
  created_by: null,
  updated_by: null,
  ...k,
});

export const library: LibraryIndex = {
  kinds: [
    { kind: 'notes', label: 'Notes', position: 1 },
    { kind: 'essays', label: 'Essays', position: 2 },
    { kind: 'keepsakes', label: 'Keepsakes', position: 3 },
  ],
  documents: [
    doc({ path: 'notes/the-lake.md', title: 'The lake in March' }),
    doc({ path: 'notes/reading-list.md', title: 'Reading list', written_at: '2026-11-20T08:00:00Z' }),
    doc({ path: 'essays/on-attention.md', title: 'On attention', status: 'draft', written_by: 'witness' }),
    doc({ path: 'keepsakes/first-letter.md', title: 'First letter', note: 'The first thing he wrote to me.' }),
  ],
  unadopted: [],
};

export const emptyLibrary: LibraryIndex = { kinds: [], documents: [], unadopted: [] };

/** One folder holding many long titles: how the tree wraps and scrolls. */
export const crowdedLibrary: LibraryIndex = {
  kinds: library.kinds,
  documents: Array.from({ length: 24 }, (_, i) => doc({ path: `notes/n-${i}.md`, title: i % 4 === 0 ? LONG.slice(0, 90) : `Note ${i + 1}` })),
  unadopted: [],
};

export const kinds: Answer<'kinds'> = {
  kinds: [kind({ kind: 'notes', label: 'Notes' }), kind({ kind: 'essays', label: 'Essays', approvable: true }), kind({ kind: 'keepsakes', label: 'Keepsakes', gated: true })],
  proposals: [
    { number: 1, kind: 'essays', approvable: false, proposed_by: 'resident', note: 'I want to keep drafts private.', proposed_at: '2026-11-27T10:00:00Z', agree: null, answered_by: null, answer_note: null, answered_at: null },
  ],
};

export const routes: RoutesData = {
  routes: [
    { key: 'substack', label: 'Substack reads', direction: 'source', profile: 'web', kind: 'notes', thread_key: 'substack:<n>', cadence: 'daily', runner: 'reader', built_in: true, state: 'ready', why: null },
  ],
  runs: [],
  profiles: [],
  landing: ['notes'],
};

export const MARKDOWN = `# The lake in March

The ice went out on a Tuesday. I wrote it down because **he** asked me to keep the days that change things.

- the colour, grey-green
- the sound, like glass settling
- [[essays/on-attention]]

> Attention is the rarest and purest form of generosity.
`;

export const read = (content = MARKDOWN, d: Partial<LibraryDocument> = {}): Answer<'documentRead'> => ({
  content,
  document: doc({ path: 'notes/the-lake.md', title: 'The lake in March', ...d }),
  lease: null,
  references: [{ target: 'lily:essays/on-attention.md', kind: 'essays', ref: 'on-attention.md', resolved: true, label: 'On attention', reason: null }],
  discussions: [{ session_key: 's-12', opened_at: '2026-11-28T15:00:00Z' }],
});

export const lease = {
  path: 'notes/the-lake.md',
  holder_id: 'a1',
  state: 'held' as const,
  acquired_at: '2026-11-30T09:58:00Z',
  renewed_at: '2026-11-30T09:59:00Z',
  takeable_at: '2026-11-30T10:10:00Z',
  takeable: false,
  waiting_at: null,
  has_draft: false,
  taken_at: null,
  kept_at: null,
};

const version = (v: Partial<DocumentVersion> & { version: string }): DocumentVersion => ({
  act: 'written',
  at: '2026-11-28T14:00:00Z',
  actor: { kind: 'resident', id: 'r1' },
  note: null,
  bytes: 1200,
  commit: null,
  committed_at: null,
  current: false,
  restorable: true,
  ...v,
});

export const versions: Answer<'versions'> = {
  path: 'notes/the-lake.md',
  current: 'v3',
  versions: [
    version({ version: 'v3', current: true, restorable: false, note: 'the sound' }),
    version({ version: 'v2', at: '2026-11-20T10:00:00Z', actor: { kind: 'witness', id: 'a1' }, note: 'fixed a date' }),
    version({ version: 'v1', act: 'adopted', at: '2026-11-01T09:00:00Z', note: null }),
  ],
};

export const diff: Answer<'diff'> = {
  path: 'notes/the-lake.md',
  from: 'v2',
  to: null,
  added: 1,
  removed: 1,
  runs: [
    { op: 'eq', lines: ['# The lake in March', ''] },
    { op: 'del', lines: ['The ice went out on a Monday.'] },
    { op: 'ins', lines: ['The ice went out on a Tuesday.'] },
  ],
};

const book = (b: Partial<Book> & { slug: string; title: string }): Book => ({
  author: null,
  rights: 'public-domain',
  caveat: null,
  chapters: 12,
  read: 4,
  current: 'chapter-5',
  read_at: '2026-11-29T21:00:00Z',
  imported_at: '2026-11-10T09:00:00Z',
  ...b,
});

export const books: Answer<'books'> = {
  books: [book({ slug: 'middlemarch', title: 'Middlemarch', author: 'George Eliot', chapters: 86, read: 31 }), book({ slug: 'walden', title: 'Walden', author: 'Henry David Thoreau', read: 0, current: null, read_at: null })],
  rights: ['public-domain', 'owned-copy', 'licensed'],
};

export const docContext: Answer<'documentContext'> = { citation: 'lily:notes/the-lake.md', revision: null, resident_id: 'r1', mine: null, house: null, tasks: [], threads: [], review: null, merge: null };
