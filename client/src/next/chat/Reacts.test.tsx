import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, type ReactRow } from '../../api/client';
import { Reacts } from './Reacts';
import { recentGlyphs } from './useReacts';

// jsdom has no CSS.escape, which react-aria's popover reads its CSP nonce
// through; a browser always has it.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

const row = (number: number, emoji: string, by: 'witness' | 'resident'): ReactRow => ({
  number,
  target_kind: 'message',
  session_key: 'main-1',
  turn_ref: 't-2',
  letter: null,
  emoji,
  by,
  reacted_at: '2026-12-10T10:00:00Z',
  told_at: null,
});

function mount(props: Partial<Parameters<typeof Reacts>[0]> = {}) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <Reacts residentId="r1" sessionKey="main-1" turnRef="t-2" residentName="Lily" canReact reacts={[]} {...props} />
    </QueryClientProvider>,
  );
}

describe('recents (brain#189)', () => {
  it("are the witness's own glyphs, newest first, each once, at most eight", () => {
    const rows = [
      row(1, '🌿', 'witness'),
      row(2, '🔥', 'resident'),
      row(3, '🦉', 'witness'),
      row(4, '🌿', 'witness'),
      ...['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'].map((g, i) => row(10 + i, g, 'witness')),
    ];
    expect(recentGlyphs(rows)).toEqual(['h', 'g', 'f', 'e', 'd', 'c', 'b', 'a']);
    expect(recentGlyphs(rows.slice(0, 4))).toEqual(['🌿', '🦉']);
    expect(recentGlyphs([row(5, '🔥', 'resident')])).toEqual([]);
  });
});

describe('the React menu (kumbukumbu#167)', () => {
  beforeEach(() => {
    vi.spyOn(api, 'reactVocabulary').mockResolvedValue([{ emoji: '🌿', meaning: 'merged' }]);
    vi.spyOn(api, 'allReacts').mockResolvedValue([row(1, '🦉', 'witness'), row(2, '🔥', 'resident'), row(3, '🪨', 'witness')]);
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  // Acceptance example 20.
  it("shows a free-text field beside recents and the dyad's favourites, and a free-text glyph posts on a reply", async () => {
    const react = vi.spyOn(api, 'react').mockResolvedValue({ number: 9 });
    mount();
    fireEvent.click(screen.getByRole('button', { name: 'React' }));
    const dialog = await screen.findByRole('dialog', { name: 'React' });
    // The favourites, the vocabulary glossed as theirs.
    const favourites = await within(dialog).findByRole('group', { name: 'Favourites' });
    expect(await within(favourites).findByText('between you two: merged')).toBeTruthy();
    // His own recents, newest first; hers are not among them.
    const recents = await within(dialog).findByRole('group', { name: 'Your recent glyphs' });
    expect(within(recents).getAllByRole('button').map((b) => b.textContent)).toEqual(['🪨', '🦉']);
    // Any glyph typed posts as typed, trimmed.
    fireEvent.change(within(dialog).getByLabelText('Any glyph'), { target: { value: ' 🫖 ' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(react).toHaveBeenCalledWith('r1', { kind: 'message', session_key: 'main-1', turn_ref: 't-2' }, '🫖'));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
  });

  it("shows a refusal in the server's words, meaning then remedy, by the field", async () => {
    vi.spyOn(api, 'react').mockRejectedValue(
      new RequestFailed(422, { kind: 'glyph_refused', meaning: 'That is not one glyph (kumbukumbu#167 clause 7).', remedy: 'Send one emoji.', request_id: 'x' }),
    );
    mount();
    fireEvent.click(screen.getByRole('button', { name: 'React' }));
    const dialog = await screen.findByRole('dialog', { name: 'React' });
    fireEvent.change(within(dialog).getByLabelText('Any glyph'), { target: { value: 'hello' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Send' }));
    expect((await within(dialog).findByRole('status')).textContent).toBe('That is not one glyph (kumbukumbu#167 clause 7). Send one emoji.');
    expect(screen.getByRole('dialog')).toBeTruthy();
  });

  it('labels a gloss as the vocabulary between the two of them, and shows a glyph it lacks bare', async () => {
    mount({
      canReact: false,
      reacts: [
        { turn_ref: 't-2', emoji: '🌿', by: 'witness' },
        { turn_ref: 't-2', emoji: '🦉', by: 'witness' },
      ],
    });
    const glossed = await screen.findByText(/🌿 you · between you two: merged/);
    expect(glossed.getAttribute('title')).toBe('between you two: merged');
    const bare = screen.getByText(/🦉/);
    expect(bare.textContent?.trim()).toBe('🦉 you');
    expect(bare.getAttribute('title')).toBeNull();
    expect(screen.queryByRole('button', { name: 'React' })).toBeNull();
  });
});
