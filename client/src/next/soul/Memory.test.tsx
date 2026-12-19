import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { Bookmark, Message } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { activeTags, filterBookmarks, listedBookmarks } from './bookmarks';
import { BookmarkPage, Memory } from './Memory';

const bm = (b: Partial<Bookmark>): Bookmark => ({
  number: 1,
  line: 'a line',
  summary: null,
  session_key: 's1',
  anchor_ref: 't1',
  anchor_at: '2026-11-01T10:00:00Z',
  turns_back: 1,
  tags: [],
  added_by: { kind: 'resident', id: 'r1', model: null },
  proposed_by: null,
  pinned_by: null,
  pin_evidences: null,
  register: null,
  private: false,
  pinned_at: null,
  weight: 1,
  last_indexed_at: null,
  created_at: '2026-11-01T10:00:00Z',
  ...b,
});

const pinned = bm({ number: 1, line: 'the lake in March', pinned_at: '2026-11-02T00:00:00Z', pinned_by: { kind: 'witness', id: 'w' }, tags: ['place'] });
const loose = bm({ number: 2, line: 'a song she kept', summary: 'humming', tags: ['music'] });

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

function mockReads() {
  vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [1], private: [], left_out: 1, elsewhere: 0, description: '1 pin in front of every turn.' });
  vi.spyOn(api, 'bookmarks').mockResolvedValue([loose, pinned]);
  vi.spyOn(api, 'tags').mockResolvedValue([
    { slug: 'music', state: 'active', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
    { slug: 'gone', state: 'retired', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
  ]);
  vi.spyOn(api, 'retrieval').mockResolvedValue([{ target: 'bookmark/1', considered: 4, carried: 0, returned: 2, read: 1, used: 1, last_turn_ref: 't-2', last_read_at: null, last_returned_at: null, last_used_at: null }]);
  return vi.spyOn(api, 'bookmarksPage').mockResolvedValue({ bookmarks: [loose, pinned], more: false });
}

describe('memory helpers', () => {
  it('reads the index, the tags and a filter', () => {
    expect(listedBookmarks([2, 9, 1], [pinned, loose]).map((b) => b.number)).toEqual([2, 1]);
    expect(activeTags([{ slug: 'a', state: 'active', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null }, { slug: 'b', state: 'proposed', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null }])).toEqual(['a']);
    expect(filterBookmarks([pinned, loose], 'music', '').map((b) => b.number)).toEqual([2]);
    expect(filterBookmarks([pinned, loose], null, 'HUMM').map((b) => b.number)).toEqual([2]);
  });
});

describe('Soul › Memory', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('shows what she sees every turn, with what it leaves out', async () => {
    mockReads();
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(screen.getByRole('button', { name: /^Every turn/ }));
    expect(await screen.findByText('1 pin in front of every turn.')).toBeTruthy();
    expect(screen.getByText(/1 LEFT OUT, RANKED PER TURN/)).toBeTruthy();
    expect(screen.getByText('the lake in March')).toBeTruthy();
    expect(screen.queryByText('a song she kept')).toBeNull();
  });

  it('pages every bookmark, filters by tag, and pins with the witness’s word', async () => {
    const page = mockReads();
    const pin = vi.spyOn(api, 'pin').mockResolvedValue(undefined);
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(screen.getByRole('button', { name: /^All/ }));
    expect(await screen.findByText('a song she kept')).toBeTruthy();
    expect(page).toHaveBeenCalledWith('r1', { limit: 20, before: undefined });
    // Only active tags filter.
    expect(screen.queryByRole('button', { name: '#gone' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: '#music' }));
    expect(screen.queryByText('the lake in March')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Pin' }));
    await waitFor(() => expect(pin).toHaveBeenCalledWith('r1', 2));
    fireEvent.click(screen.getByRole('button', { name: '#music' }));
  });

  it('shows how retrieval used each thing', async () => {
    mockReads();
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Use' }));
    expect(screen.getByText('bookmark/1')).toBeTruthy();
    expect(screen.getByText(/4 CONSIDERED · 2 RETURNED · 1 READ · 1 USED/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /^Every turn/ }));
  });

  it('45a · separates a read from influence and missing paths from empty ones', async () => {
    mockReads();
    const row = { considered: 1, carried: 0, returned: 1, read: 1, used: 0, last_read_at: null, last_turn_ref: null, last_returned_at: null, last_used_at: null };
    const target = 'journal/2026-12-10/1';
    vi.mocked(api.retrieval).mockResolvedValue([
      { ...row, target: 'journal/2026-12-10' },
      { ...row, target: 'transcript/main' },
      { ...row, target, last_turn_ref: 't-2' },
    ]);
    vi.spyOn(api, 'turnLearning').mockResolvedValue({
      turn_ref: 't-2',
      reading: 'list',
      facts: [
        { target, stage: 'returned', via: 'index', at: '2026-12-11T20:24:00Z', evidence: { origins: [{ origin: 'similarity', path: [] }, { origin: 'topic' }] } },
        { target, stage: 'read', via: 'journal_read', at: '2026-12-11T20:24:01Z', evidence: null },
      ],
      changes: [],
      cited: [],
    });
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Use' }));
    expect(screen.getByText(/Day total/)).toBeTruthy();
    expect(screen.getByText(/Session total/)).toBeTruthy();
    expect(screen.getAllByText(/1 READ · 0 USED/)).toHaveLength(3);
    fireEvent.click(screen.getByText('Latest turn evidence'));
    expect(await screen.findByText('No weight changes recorded.')).toBeTruthy();
    expect(screen.getByText('similarity · empty path')).toBeTruthy();
    expect(screen.getByText('topic · path not recorded')).toBeTruthy();
    expect(screen.getByText(/via journal_read/)).toBeTruthy();
    expect(screen.queryByText(/Use citation/)).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /^Every turn/ }));
  });

  it('opens one bookmark without its span’s words, and unpins it', async () => {
    const span: Message[] = [
      { session_key: 's1', turn_ref: 't1', role: 'user', content: 'words from a private session', sent_at: '', actor: { kind: 'witness', id: 'w', model: null } } as unknown as Message,
    ];
    vi.spyOn(api, 'bookmarkDetail').mockResolvedValue({ bookmark: { ...pinned, summary: 'by the water' }, span });
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [1], private: [], left_out: 0, elsewhere: 0, description: '' });
    const unpin = vi.spyOn(api, 'unpin').mockResolvedValue(undefined);
    render(wrap(<BookmarkPage number={1} onBack={() => undefined} />));
    expect(await screen.findByText('the lake in March')).toBeTruthy();
    expect(screen.getByText('by the water')).toBeTruthy();
    expect(screen.queryByText(/words from a private session/)).toBeNull();
    // The moment is linked, not shown (the witness's call).
    expect(screen.getByRole('link', { name: /Open the moment/ }).getAttribute('href')).toMatch(/^#\/r\/mira\/chat\/turn\//);
    fireEvent.click(screen.getByRole('button', { name: 'Unpin' }));
    await waitFor(() => expect(unpin).toHaveBeenCalledWith('r1', 1));
  });

  it('marks a bookmark from a private session, with no words and no link to the moment', async () => {
    const hidden = bm({ number: 9, line: null, summary: null, private: true });
    vi.spyOn(api, 'bookmarkDetail').mockResolvedValue({ bookmark: hidden, span: [] });
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [], private: [], left_out: 0, elsewhere: 0, description: '' });
    render(wrap(<BookmarkPage number={9} onBack={() => undefined} />));
    expect(await screen.findByText(/a private session of Mira's that she hasn't shared/)).toBeTruthy();
    expect(screen.queryByRole('link', { name: /Open the moment/ })).toBeNull();
  });
});
