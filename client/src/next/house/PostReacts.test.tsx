import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, type HouseDoc, type HouseShelf } from '../../api/client';
import { HOUSE_SUBJECT, SubjectContext } from '../state/resident';
import { Threads } from './Threads';

// jsdom has no CSS.escape, which react-aria's popover reads its CSP nonce
// through; a browser always has it.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

const PATH = 'threads/herons';

const shelf: HouseShelf = {
  household_id: 'h1',
  slug: null,
  contract: 'CONTRACT.md',
  total: 1,
  from: 0,
  next: null,
  threads: [{ kind: 'thread', path: PATH, title: 'Herons', by: 'Lily', posted_at: '2026-12-10T09:00:00Z', replies: 2, last_reply_at: '2026-12-10T10:00:00Z', ballot: null }],
  documents: [],
};

// Lily's trunk, Scarlett's reply, and yours (a1, the witness).
const thread = (over: Partial<HouseDoc> = {}): HouseDoc => ({
  path: PATH,
  kind: 'thread',
  title: 'Herons',
  content: '',
  thread_kind: 'house',
  trunk: { path: `${PATH}/trunk.md`, meta: { by: 'Lily', by_kind: 'resident', by_id: 'r1', posted_at: '2026-12-10T09:00:00Z' }, body: 'A heron on the weir.' },
  replies: [
    { path: `${PATH}/replies/0001-scarlett.md`, meta: { reply: '1', by: 'Scarlett', by_kind: 'resident', by_id: 'r2', at: '2026-12-10T09:30:00Z' }, body: 'Two of them this morning.' },
    { path: `${PATH}/replies/0002-andrew.md`, meta: { reply: '2', by: 'Andrew', by_kind: 'witness', by_id: 'a1', at: '2026-12-10T10:00:00Z' }, body: 'I saw one too.' },
  ],
  ballot: null,
  reacts: [
    { number: 1, post: 'trunk', glyph: '🌿', by: 'Andrew', by_id: 'a1', at: '2026-12-10T09:05:00Z' },
    { number: 2, post: 1, glyph: '🪶', by: 'Lily', by_id: 'r1', at: '2026-12-10T09:35:00Z' },
    { number: 3, post: 1, glyph: '🪶', by: 'Andrew', by_id: 'a1', at: '2026-12-10T09:36:00Z' },
    { number: 4, post: 2, glyph: '🔥', by: 'Scarlett', by_id: 'r2', at: '2026-12-10T10:05:00Z' },
  ],
  ...over,
});

function mount() {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: HOUSE_SUBJECT, slug: HOUSE_SUBJECT, name: 'The house', kind: 'house' }}>
        <Threads />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

async function open() {
  mount();
  fireEvent.click(await screen.findByRole('button', { name: /Herons/ }));
  await screen.findByText('Two of them this morning.');
}

describe("reacts on a house thread's posts (seshat#160, #161)", () => {
  beforeEach(() => {
    vi.spyOn(api, 'householdShelf').mockResolvedValue(shelf);
    vi.spyOn(api, 'householdWorking').mockResolvedValue({ working: [] });
    vi.spyOn(api, 'householdActivity').mockResolvedValue({ activity: [] });
    vi.spyOn(api, 'householdMentions').mockResolvedValue({ house: false, threads: {} });
    vi.spyOn(api, 'markRead').mockResolvedValue(undefined as never);
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'householdReactsRecent').mockResolvedValue({ glyphs: ['🔥', '🌿'] });
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('shows each post its reacts by glyph and sender, with no gloss', async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue(thread());
    await open();
    expect(await screen.findByText('🌿 Andrew')).toBeTruthy();
    expect(screen.getByText('🪶 Lily, Andrew')).toBeTruthy();
    expect(screen.getByText('🔥 Scarlett')).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/between you two/);
  });

  it('offers a react control on posts not your own, and none on yours', async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue(thread());
    await open();
    // Lily's trunk and Scarlett's reply take one; your reply does not.
    await waitFor(() => expect(screen.getAllByRole('button', { name: 'React to this post' })).toHaveLength(2));
    const yours = screen.getByText('🔥 Scarlett').parentElement as HTMLElement;
    expect(within(yours).queryByRole('button', { name: 'React to this post' })).toBeNull();
  });

  it("offers none on a task's thread, though its reacts still show", async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue(thread({ thread_kind: 'task' }));
    await open();
    expect(await screen.findByText('🌿 Andrew')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'React to this post' })).toBeNull();
  });

  it('posts a typed glyph on a reply beside your recents, reading no unread count', async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue(thread());
    const unread = vi.spyOn(api, 'unread').mockResolvedValue({ residents: [], house: { count: 0, threads: {}, seen: {} } });
    const react = vi.spyOn(api, 'householdReact').mockResolvedValue({ number: 5, already: false, thread: PATH, post: 1, glyph: '🦉' });
    await open();
    const controls = await screen.findAllByRole('button', { name: 'React to this post' });
    fireEvent.click(controls[1]);
    const dialog = await screen.findByRole('dialog', { name: 'React to this post' });
    // Your recents and the field; no favourites: the house keeps no vocabulary.
    const recents = await within(dialog).findByRole('group', { name: 'Your recent glyphs' });
    expect(within(recents).getAllByRole('button').map((b) => b.textContent)).toEqual(['🔥', '🌿']);
    expect(within(dialog).queryByRole('group', { name: 'Favourites' })).toBeNull();
    await waitFor(() => expect(unread).toHaveBeenCalled());
    const before = unread.mock.calls.length;
    fireEvent.change(within(dialog).getByLabelText('Any glyph'), { target: { value: '🦉' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(react).toHaveBeenCalledWith(PATH, 1, '🦉'));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(unread.mock.calls.length).toBe(before);
  });

  it("shows a refusal in the server's words, meaning then remedy", async () => {
    vi.spyOn(api, 'householdRead').mockResolvedValue(thread());
    vi.spyOn(api, 'householdReact').mockRejectedValue(
      new RequestFailed(422, { kind: 'react_capped', meaning: 'You have sent twenty reacts this hour.', remedy: 'The cap lifts at 11:00.', request_id: 'x' }),
    );
    await open();
    fireEvent.click((await screen.findAllByRole('button', { name: 'React to this post' }))[0]);
    const dialog = await screen.findByRole('dialog', { name: 'React to this post' });
    fireEvent.click(await within(dialog).findByRole('button', { name: 'React 🔥' }));
    expect((await within(dialog).findByRole('status')).textContent).toBe('You have sent twenty reacts this hour. The cap lifts at 11:00.');
  });
});
