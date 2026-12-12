import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { LibraryIndex } from '../../api/types';
import { SubjectContext, type Subject } from '../state/resident';
import { Markdown } from './Markdown';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const frame = (subject: Subject) =>
  function Frame({ children }: { children: ReactNode }) {
    return (
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
      </QueryClientProvider>
    );
  };

const LILY: Subject = { id: 'r1', slug: 'lily', name: 'Lily' };

// client#38: every citation the grammar reads is a chip, hers opening her peek.
describe('citation chips', () => {
  it("opens hers in the peek, links the house's, a housemate's and code's, and shows the rest unfollowed", async () => {
    vi.spyOn(api, 'library').mockResolvedValue({ kinds: [{ kind: 'writing' }, { kind: 'design' }], documents: [], unadopted: [] } as unknown as LibraryIndex);
    const onCite = vi.fn();
    render(
      <Markdown
        text="Mine lily:design/x.md@abc1234#Intro, the house's house/strut:thread/t-9, hers scarlett:writing/b, code github/o/r:pr/12, a workspace's succession/lily-1:doc/a.md, and `lily:bookmark/1`; lily:recipes/bread."
        onCite={onCite}
      />,
      { wrapper: frame(LILY) },
    );
    fireEvent.click(await screen.findByRole('button', { name: 'design/x.md@abc1234#Intro' }));
    expect(onCite).toHaveBeenCalledWith({ slug: 'lily', kind: 'design', ref: 'x.md', pin: 'abc1234', anchor: 'Intro' });
    expect(screen.getByRole('link', { name: 'house/strut:thread/t-9' }).getAttribute('href')).toBe('#/house/records/doc/threads/t-9');
    expect(screen.getByRole('link', { name: 'scarlett:writing/b' }).getAttribute('href')).toBe('#/r/scarlett/records/doc/writing/b.md');
    const pr = screen.getByRole('link', { name: 'github/o/r:pr/12' });
    expect(pr.getAttribute('href')).toBe('https://github.com/o/r/pull/12');
    expect(pr.getAttribute('target')).toBe('_blank');
    expect(screen.getByText('succession/lily-1:doc/a.md').tagName).toBe('SPAN');
    expect(screen.getByText('lily:bookmark/1').tagName).toBe('CODE');
    expect(screen.queryByRole('button', { name: /recipes/ })).toBeNull();
  });
});
