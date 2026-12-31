import type { api, Book, DocumentVersion } from '../../api/client';
import type { KindEntry, LibraryDocument, LibraryIndex, MemoryAnnotations, MemoryFiling, MemoryReadback, MemoryReports, RoutesData } from '../../api/types';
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

export const docContext: Answer<'documentContext'> = { citation: 'lily:notes/the-lake.md', revision: null, resident_id: 'r1', mine: null, house: null, tasks: [], threads: [], review: null, merge: null, binding: null, returns: null };

// ---- Memory reports (seshat#134 to #141): shapes from the task's contract ----

const HASH = 'a3f1c2d4e5b6978877665544332211009988aabbccddeeff0011223344556677';

export const filing = (f: Partial<MemoryFiling> & { number: number }): MemoryFiling => ({
  kind: 'correction',
  subject: 'notes/the-lake.md',
  record_kind: 'notes',
  how: 'revision',
  base: HASH,
  version: HASH,
  old: 'a Monday',
  new: 'a Tuesday',
  reason: 'date',
  other: null,
  account: 'The ice went out the day after the storm, a Tuesday.',
  what: null,
  looked: [],
  found: null,
  report: { memory_kind: 'correction', reason: 'date', other: null, record_kind: 'notes', day: '2026-12-11', body: 'The ice went out the day after the storm, a Tuesday.' },
  notice_to: 'witness',
  proposal: null,
  filed_by: 'resident',
  filed_at: '2026-12-11T10:00:00Z',
  ...f,
});

export const memoryReports: MemoryReports = {
  filings: [
    filing({ number: 4, subject: 'human/andrew/trip.md', record_kind: 'human', how: 'in_place', old: '2019', new: '2018', reason: 'number', filed_by: 'witness', notice_to: null, filed_at: '2026-12-11T12:00:00Z' }),
    filing({ number: 3, consent: { text: 'Andrew outstanding. Mira consented since 2026-12-11T08:02:03.123456Z', can_give: true, can_decline: true, can_revoke: false, can_ask: false } }),
    filing({
      number: 2,
      kind: 'not_found',
      subject: null,
      record_kind: null,
      how: null,
      base: null,
      version: null,
      old: null,
      new: null,
      reason: 'never_found',
      account: 'She remembered a letter about the lake, and no letter says so.',
      what: 'a letter about the lake in March',
      looked: [{ cited: 'transcript/s-12', named: null }, { cited: null, named: 'searched for "lake" in her letters' }],
      notice_to: null,
      report: { memory_kind: 'not_found', reason: 'never_found', other: null, record_kind: 'record', day: '2026-12-10', body: 'She remembered a letter about the lake, and no letter says so.' },
      filed_at: '2026-12-10T09:00:00Z',
    }),
  ],
  proposals: [
    { number: 7, subject: 'bookmark/12', record_kind: 'bookmark', how: 'annotation', base: HASH, old: 'in June', new: 'in July', reason: 'date', other: null, account: 'We went in July.', proposed_by: 'witness', proposed_at: '2026-12-11T11:00:00Z', state: 'open', filing: null, answer_note: null, answered_at: null },
    { number: 6, subject: 'notes/the-lake.md', record_kind: 'notes', how: 'revision', base: HASH, old: 'grey-blue', new: 'grey-green', reason: 'other', other: 'a colour', account: 'It was green.', proposed_by: 'witness', proposed_at: '2026-12-09T11:00:00Z', state: 'declined', filing: null, answer_note: 'I saw it blue.', answered_at: '2026-12-09T12:00:00Z' },
  ],
  notices: [
    { id: 'filing:3', kind: 'correction', to: 'witness', filing: 3, subject: 'notes/the-lake.md', record_kind: 'notes', reason: 'date', path: null, hash: null, at: '2026-12-11T10:00:00Z', read_at: null },
    { id: 'write:2', kind: 'write', to: 'resident', filing: null, subject: null, record_kind: null, reason: null, path: 'essays/on-attention.md', hash: HASH, at: '2026-12-10T08:00:00Z', read_at: '2026-12-10T09:30:00Z' },
  ],
  reasons: { correction: ['date', 'name', 'number', 'citation', 'attribution', 'quotation', 'other'], not_found: ['found_later', 'never_found', 'other'] },
};

export const noMemoryReports: MemoryReports = { ...memoryReports, filings: [], proposals: [], notices: [] };

export const readback = (f: MemoryFiling = memoryReports.filings[1]): MemoryReadback => ({
  filing: f,
  effect: f.kind === 'not_found' ? { state: 'open', text: 'Nothing points anywhere yet.' } : { state: 'applied', text: 'Applied in place.' },
  report_text: `Memory report: a ${f.kind === 'correction' ? 'correction' : 'not-found'}, reason ${f.reason}, about ${f.report.record_kind}, filed ${f.report.day}. Account: ${f.report.body}`,
  report_number: 41,
  report_status: 'new',
  report_note: null,
  notice: f.notice_to ? { id: `filing:${f.number}`, kind: 'correction', to: f.notice_to, filing: f.number, subject: f.subject, record_kind: f.record_kind, reason: f.reason, path: null, hash: null, at: f.filed_at, read_at: '2026-12-11T13:00:00Z' } : null,
});

export const annotations = (subject = 'notes/the-lake.md', a: MemoryFiling[] = []): MemoryAnnotations => ({ subject, version: HASH, annotations: a });
