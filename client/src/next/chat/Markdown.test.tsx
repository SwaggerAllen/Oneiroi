import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { LibraryIndex } from '../../api/types';
import { SubjectContext, type Subject } from '../state/resident';
import { Markdown, UseCitations } from './Markdown';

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
  it('shows a folder as a chip without a link or peek (client#75)', () => {
    vi.spyOn(api, 'library').mockResolvedValue({ kinds: [], documents: [], unadopted: [] } as unknown as LibraryIndex);
    const onCite = vi.fn();
    render(<Markdown text="lily:folder/work/influencer/task-12/@a1b2c3d" onCite={onCite} />, { wrapper: frame(LILY) });
    const chip = screen.getByText('folder/work/influencer/task-12/@a1b2c3d');
    expect(chip.tagName).toBe('SPAN');
    fireEvent.click(chip);
    expect(onCite).not.toHaveBeenCalled();
  });

  it('shows the same baseline with an absent or empty generated list', () => {
    const { container, rerender } = render(<UseCitations />, { wrapper: frame(LILY) });
    const baseline = container.innerHTML;
    expect(container.textContent).toBe('Citations you can see');
    rerender(<UseCitations citations={[]} />);
    expect(container.innerHTML).toBe(baseline);
  });

  it("opens hers in the peek, links the house's, a housemate's and code's, and shows the rest unfollowed", async () => {
    vi.spyOn(api, 'library').mockResolvedValue({ kinds: [{ kind: 'writing' }, { kind: 'design' }], documents: [], unadopted: [] } as unknown as LibraryIndex);
    const onCite = vi.fn();
    render(
      <Markdown
        text="Mine lily:design/x.md@abc1234#Intro, the house's house/strut:thread/t-9, hers scarlett:writing/b, code github/o/r:pr/12, a workspace's succession/lily-1:doc/a.md, and `lily:bookmark/1`; lily:recipes/bread. My lily:letter/12 and lily:self_letter/2."
        onCite={onCite}
      />,
      { wrapper: frame(LILY) },
    );
    const own = await screen.findByRole('link', { name: 'design/x.md@abc1234#Intro' });
    expect(own.getAttribute('href')).toBe('#/r/lily/records/doc/design/x.md');
    for (const modifiers of [{ ctrlKey: true }, { metaKey: true }, { shiftKey: true }, { altKey: true }, { button: 1 }]) {
      const click = new MouseEvent('click', { ...modifiers, bubbles: true, cancelable: true });
      expect(fireEvent(own, click)).toBe(true);
    }
    expect(onCite).not.toHaveBeenCalled();
    fireEvent.click(own);
    expect(onCite).toHaveBeenCalledWith({ slug: 'lily', kind: 'design', ref: 'x.md', pin: 'abc1234', anchor: 'Intro' });
    expect(screen.getByRole('link', { name: 'house/strut:thread/t-9' }).getAttribute('href')).toBe('#/house/records/doc/threads/t-9');
    expect(screen.getByRole('link', { name: 'scarlett:writing/b' }).getAttribute('href')).toBe('#/r/scarlett/records/doc/writing/b.md');
    const pr = screen.getByRole('link', { name: 'github/o/r:pr/12' });
    expect(pr.getAttribute('href')).toBe('https://github.com/o/r/pull/12');
    expect(pr.getAttribute('target')).toBe('_blank');
    expect(screen.getByText('succession/lily-1:doc/a.md').tagName).toBe('SPAN');
    fireEvent.click(screen.getByRole('button', { name: 'letter/12' }));
    expect(onCite).toHaveBeenLastCalledWith({ slug: 'lily', kind: 'letter', ref: '12' });
    expect(screen.getByRole('button', { name: 'self_letter/2' })).toBeTruthy();
    expect(screen.getByText('lily:bookmark/1').tagName).toBe('CODE');
    expect(screen.queryByRole('button', { name: /recipes/ })).toBeNull();
  });
});
