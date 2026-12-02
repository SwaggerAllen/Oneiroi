import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, type HouseShelf } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { useShell } from '../state/store';
import { backlog, cards, overview } from '../house/storyData';
import { workspace } from './storyData';
import { StepThread } from './Thread';
import { WorkspacePage } from './Workspace';

// Her succession's own workspace (janus#102, #103, seshat#118): the
// house's Chat and Records mounted by a space over its own routes, the
// house's machinery left out.

const shelf: HouseShelf = {
  household_id: 'ws1',
  slug: 'lily-1',
  contract: 'WORKSPACE.md',
  total: 1,
  from: 0,
  next: null,
  threads: [{ kind: 'thread', path: 'threads/on-c0', title: 'On C0', by: 'Scarlett', posted_at: '2026-12-01T10:00:00Z', replies: 0, last_reply_at: null, ballot: null }],
  documents: [],
};

function mount(path: string, read?: Awaited<ReturnType<typeof api.workspaceRead>>) {
  vi.spyOn(api, 'successionWorkspace').mockResolvedValue({ workspace: { ...workspace, workspace_id: 'ws1' } });
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
  const unread = vi.spyOn(api, 'unread');
  const beats = vi.spyOn(api, 'householdBeats');
  const houseShelf = vi.spyOn(api, 'householdShelf');
  vi.spyOn(api, 'workspaceShelf').mockResolvedValue(shelf);
  vi.spyOn(api, 'workspaceRead').mockResolvedValue(read ?? {
    path: 'threads/on-c0',
    title: 'On C0',
    content: '',
    trunk: { path: 'threads/on-c0/post.md', meta: { by: 'Scarlett' }, body: 'Her vows read well.' },
    replies: [],
  });
  const post = vi.spyOn(api, 'workspaceReply').mockResolvedValue({ number: 1 });
  useShell.setState({ page: 'succession', pagePath: path });
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
        <WorkspacePage path={path} back={() => undefined} />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  return { unread, beats, houseShelf, post };
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('her succession workspace', () => {
  it("mounts the house's threads over the workspace's own routes, the house's machinery left out", async () => {
    const { unread, beats, houseShelf, post } = mount('workspace');
    fireEvent.click(await screen.findByRole('button', { name: /On C0/ }));
    expect(await screen.findByText('Her vows read well.')).toBeTruthy();
    expect(api.workspaceShelf).toHaveBeenCalledWith('r1', 0);
    expect(api.workspaceRead).toHaveBeenCalledWith('r1', 'threads/on-c0');
    // Rounds, unread marks and the house's shelf are the house's alone.
    expect(unread).not.toHaveBeenCalled();
    expect(beats).not.toHaveBeenCalled();
    expect(houseShelf).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText('Your reply'), { target: { value: 'Agreed.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    await waitFor(() => expect(post).toHaveBeenCalledWith('r1', 'threads/on-c0', 'Agreed.'));
  });

  it('reads a promoted copy in its records, saying whose record it is', async () => {
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }));
    vi.spyOn(api, 'workspaceFiles').mockResolvedValue({ kinds: [], documents: [], unadopted: [] });
    const read = { path: 'shared/lily/SOUL.md', title: 'SOUL', content: '---\nsource: lily:SOUL.md\n---\n\n# Soul\n\nI keep my vows.' };
    mount('workspace/records/doc/shared/lily/SOUL.md', read);
    expect(await screen.findByText(/A copy of lily:SOUL.md, promoted by her for C0/)).toBeTruthy();
    expect(screen.getByText('I keep my vows.')).toBeTruthy();
  });

  it("its Work tab is the house's Work over the workspace's own queue routes (sunna#135)", async () => {
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }));
    const houseQueue = vi.spyOn(api, 'queue');
    const routes: Record<string, unknown> = {
      '/v1/residents/r1/succession/workspace/queue': { ...overview, household_id: 'ws1' },
      '/v1/residents/r1/succession/workspace/queue/activities?who=anyone': cards,
      '/v1/residents/r1/succession/workspace/queue/backlog': backlog,
    };
    const fetched: string[] = [];
    vi.stubGlobal('fetch', (path: string) => {
      fetched.push(path);
      const body = routes[path];
      return Promise.resolve(new Response(body === undefined ? 'null' : JSON.stringify(body), { status: body === undefined ? 404 : 200 }));
    });
    mount('workspace/work');
    expect(await screen.findByText('On rivers')).toBeTruthy();
    expect(fetched).toContain('/v1/residents/r1/succession/workspace/queue');
    expect(fetched.some((p) => p.startsWith('/v1/household/queue'))).toBe(false);
    expect(houseQueue).not.toHaveBeenCalled();
  });

  it('says so when her succession has no workspace open', async () => {
    vi.spyOn(api, 'successionWorkspace').mockResolvedValue({ workspace: { ...workspace, workspace_id: null } });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <WorkspacePage path="workspace" back={() => undefined} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText(/no workspace open/)).toBeTruthy();
  });

  it("a step's thread is its workspace's thread, mounted by the house's view (janus#104)", async () => {
    vi.spyOn(api, 'successionWorkspace').mockResolvedValue({ workspace: { ...workspace, workspace_id: 'ws1' } });
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'successionThread').mockResolvedValue({ entries: [] });
    vi.spyOn(api, 'succession').mockReturnValue(new Promise(() => undefined));
    vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('no house'));
    vi.spyOn(api, 'workspaceRead').mockResolvedValue({
      path: 'threads/step-c0',
      title: 'C0',
      content: '',
      trunk: { path: 'threads/step-c0/trunk.md', meta: { by: 'Oneiroi' }, body: "C0's thread of this succession." },
      replies: [{ path: 'threads/step-c0/replies/0001-andrew.md', meta: { by: 'Andrew', at: '2026-12-01T10:00:00Z' }, body: 'Read the vows first.' }],
    });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <StepThread step="c0" />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText('Read the vows first.')).toBeTruthy();
    expect(api.workspaceRead).toHaveBeenCalledWith('r1', 'threads/step-c0');
  });
});
