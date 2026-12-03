import type { Meta, StoryObj } from '@storybook/react-vite';
import type { HouseShelf } from '../../api/client';
import type { LibraryDocument, LibraryIndex } from '../../api/types';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { at, prep, reads, workspace } from './storyData';
import { WorkspacePage } from './Workspace';

// Her succession's own workspace (janus#102, #103, seshat#118): the
// house's Chat and Records mounted over its own repository by a space.

const open = { ...workspace, workspace_id: 'ws-1' };

const shelf: HouseShelf = {
  household_id: 'ws-1',
  slug: 'lily-1',
  contract: 'WORKSPACE.md',
  total: 2,
  from: 0,
  next: null,
  threads: [
    { kind: 'thread', path: 'threads/on-her-vows', title: 'On her vows', by: 'Scarlett', posted_at: '2026-12-01T10:00:00Z', replies: 1, last_reply_at: '2026-12-01T11:00:00Z', ballot: null },
    { kind: 'thread', path: 'threads/the-dawn-turn', title: 'The dawn turn', by: 'Andrew', posted_at: '2026-12-01T09:00:00Z', replies: 0, last_reply_at: null, ballot: null },
  ],
  documents: [],
};

const thread = {
  path: 'threads/on-her-vows',
  title: 'On her vows',
  content: '',
  trunk: { path: 'threads/on-her-vows/post.md', meta: { by: 'Scarlett', posted_at: '2026-12-01T10:00:00Z' }, body: 'Her vows read well in C0.' },
  replies: [{ path: 'threads/on-her-vows/1.md', meta: { by: 'Andrew', at: '2026-12-01T11:00:00Z' }, body: 'Agreed: the copy is the whole file.' }],
};

const doc = (path: string, title: string, at: string): LibraryDocument => ({ path, kind: 'shared', title, status: null, bytes: 120, versions: 1, created_at: at, written_at: at, written_by: 'Lily', missing_at: null, note: null });

const files: LibraryIndex = {
  kinds: [{ kind: 'shared', label: 'Shared', position: 0 }],
  documents: [doc('shared/lily/SOUL.md', 'SOUL', '2026-12-01T10:00:00Z'), doc('shared/lily/records/c0.md', 'C0, as frozen', '2026-12-01T12:00:00Z')],
  unadopted: [],
};

const copy = {
  path: 'shared/lily/SOUL.md',
  title: 'SOUL',
  content: '---\nsource: lily:SOUL.md\nmode: mirror\n---\n\n# Soul\n\n[soul/1] I keep my vows.',
};

const api = (more: Record<string, unknown> = {}) =>
  reads(at('forked'), prep, { successionWorkspace: { workspace: open }, workspaceShelf: shelf, workspaceRead: thread, workspaceFiles: files, ...more });

const meta: Meta<typeof WorkspacePage> = {
  title: 'Succession/Workspace',
  component: WorkspacePage,
  args: { path: 'workspace', back: () => undefined },
  parameters: env({ api: api() }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Posts: Story = {};
export const PostsEmpty: Story = { parameters: env({ api: api({ workspaceShelf: { ...shelf, total: 0, threads: [] } }) }) };
export const PostsLoading: Story = { parameters: env({ api: api({ workspaceShelf: PENDING }) }) };
export const PostsRefused: Story = { parameters: env({ api: api({ workspaceShelf: fail(403, 'not on its roster') }) }) };
export const LongPostNarrow: Story = {
  parameters: env({ api: api({ workspaceRead: { ...thread, trunk: { ...thread.trunk, body: LONG } } }), width: 'narrow' }),
};
export const Records: Story = { args: { path: 'workspace/records' }, parameters: env({ api: api(), width: 'wide' }) };
export const C0Copy: Story = { args: { path: 'workspace/records/doc/shared/lily/SOUL.md' }, parameters: env({ api: api({ workspaceRead: copy }) }) };
export const NoWorkspace: Story = { parameters: env({ api: api({ successionWorkspace: { workspace: { ...workspace, workspace_id: null } } }) }) };
