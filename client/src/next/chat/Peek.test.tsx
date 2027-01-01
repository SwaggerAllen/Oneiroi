import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { me } from '../../stories/data';
import { api } from '../../api/client';
import type { CitationFollow } from '../../api/types';
import { Peek } from './Peek';

// jsdom has no matchMedia (useWide): a wide screen, so the peek is the panel.
window.matchMedia ??= (query: string) =>
  ({ matches: true, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function Frame({ children }: { children: ReactNode }) {
  return <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>{children}</QueryClientProvider>;
}

const followed = (over: Partial<CitationFollow>): CitationFollow => ({
  citation: '',
  resolved: true,
  label: null,
  notices: [],
  opens: null,
  content: null,
  reason: null,
  words: null,
  ...over,
});

const peek = (citation: { slug: string; kind: string; ref: string; pin?: string }) =>
  render(<Peek residentId="r1" citation={citation} onClose={vi.fn()} onOpenFully={vi.fn()} onCite={vi.fn()} />, { wrapper: Frame });

// client#38: following a chip shows the server's resolution with its
// notices, and an unresolved one its reason, in the server's words.
describe('following a chip', () => {
  it("follows the pinned citation, opens the document where it is now and says the server's notices", async () => {
    vi.spyOn(api, 'me').mockResolvedValue({ ...me, server: 'home.example' });
    const follow = vi.spyOn(api, 'citationFollow').mockResolvedValue(
      followed({
        opens: { scope: 'lily', kind: 'writing', path: 'writing/new.md', commit: null, session: null, turn: null, key: null, ref: null, number: null, act: null, question: null, respell: null, reply: null, section: null },
        notices: [
          { reason: 'followed_from', words: 'followed from writing/old.md', to: null },
          { reason: 'changed_since', words: 'cited at abc1234; changed since; @abc1234 reads the cited version', to: null },
        ],
      }),
    );
    const read = vi.spyOn(api, 'document').mockResolvedValue({ content: 'Now.' } as Awaited<ReturnType<typeof api.document>>);
    peek({ slug: 'lily', kind: 'writing', ref: 'old', pin: 'abc1234' });
    expect(await screen.findByText('followed from writing/old.md')).toBeTruthy();
    expect(screen.getByText('cited at abc1234; changed since; @abc1234 reads the cited version')).toBeTruthy();
    expect(follow).toHaveBeenCalledWith('r1', 'lily:writing/old@abc1234');
    await screen.findByText('Now.');
    expect(screen.getByText('Cited at abc1234')).toBeTruthy();
    expect(screen.queryByText('Showing abc1234')).toBeNull();
    expect(read).toHaveBeenLastCalledWith('r1', 'writing/new.md');
    expect(await screen.findByRole('button', { name: 'Copy citation lily@home.example:writing/old.md@abc1234' })).toBeTruthy();
  });

  it('copies the commit an unpinned follow opened, without citing a later head', async () => {
    vi.spyOn(api, 'me').mockResolvedValue({ ...me, server: 'home.example' });
    vi.spyOn(api, 'citationFollow').mockResolvedValue(followed({
      opens: { scope: 'lily', kind: 'writing', path: 'writing/new.md', commit: '9f31c2a', session: null, turn: null, key: null, ref: null, number: null, act: null, question: null, respell: null, reply: null, section: null },
    }));
    vi.spyOn(api, 'document').mockResolvedValue({ content: 'The full text.' });
    peek({ slug: 'lily', kind: 'writing', ref: 'old' });
    expect(await screen.findByRole('button', { name: 'Copy citation lily@home.example:writing/new.md@9f31c2a' })).toBeTruthy();
    expect(screen.getByText('Showing 9f31c2a')).toBeTruthy();
  });

  // apsu#70: a letter opens no document, so the follow's read is shown.
  it('shows a letter as the follow reads it', async () => {
    vi.spyOn(api, 'citationFollow').mockResolvedValue(
      followed({
        label: 'letter #12 (lily) from Andrew, to Lily, 2026-12-01 10:00 UTC',
        opens: { scope: 'lily', kind: 'letter', path: null, commit: null, session: null, turn: null, key: null, ref: null, number: 12, act: null, question: null, respell: null, reply: null, section: null },
        content: '#12 from Andrew, to Lily, 2026-12-01 10:00 UTC:\nThe words.',
      }),
    );
    const read = vi.spyOn(api, 'document');
    peek({ slug: 'lily', kind: 'letter', ref: '12' });
    expect(await screen.findByText(/The words\./)).toBeTruthy();
    expect(screen.queryByText('This kind of record opens in Records.')).toBeNull();
    expect(read).not.toHaveBeenCalled();
  });

  it("shows one that does not resolve with the server's reason", async () => {
    vi.spyOn(api, 'citationFollow').mockResolvedValue(followed({ resolved: false, reason: 'no_such_document', words: 'no such document' }));
    vi.spyOn(api, 'document').mockRejectedValue(new Error('404'));
    peek({ slug: 'lily', kind: 'writing', ref: 'gone' });
    expect((await screen.findByRole('status')).textContent).toBe("Doesn't resolve: no such document");
  });
});
