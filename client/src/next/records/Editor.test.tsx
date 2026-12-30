import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, type Lease } from '../../api/client';
import { useDrafts } from '../state/drafts';
import { SubjectContext } from '../state/resident';
import { Editor } from './Editor';

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const lease: Lease = {
  path: 'notes/a.md',
  holder_id: 'w1',
  state: 'held',
  acquired_at: '2026-12-28T00:00:00Z',
  renewed_at: '2026-12-28T00:00:00Z',
  takeable_at: '2026-12-28T00:02:00Z',
  takeable: false,
  waiting_at: null,
  has_draft: false,
  taken_at: null,
  kept_at: null,
};

const doc = { content: 'The words.', document: {} as never };

// The "+" WithCite draws beside the text area, or none.
const plusBeside = (box: HTMLElement) => Array.from(box.parentElement!.parentElement!.children).find((c) => c.matches('button[aria-label="Add a citation"]')) ?? null;

describe('the records editor\'s "+" (client#47)', () => {
  beforeEach(() => {
    useDrafts.setState({ drafts: {} });
    vi.spyOn(api, 'acquireLease').mockResolvedValue(lease);
    vi.spyOn(api, 'releaseLease').mockResolvedValue(undefined);
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('is not shown before the file loads, and is once it has', async () => {
    let loaded!: (d: typeof doc) => void;
    vi.spyOn(api, 'documentRead').mockReturnValue(new Promise((r) => (loaded = r)) as never);
    render(wrap(<Editor residentId="r1" path="notes/a.md" onDone={() => undefined} />));
    const box = screen.getByRole('textbox', { name: 'notes/a.md, as it will be' }) as HTMLTextAreaElement;
    expect(box.disabled).toBe(true);
    expect(plusBeside(box)).toBeNull();
    await act(async () => loaded(doc));
    expect(await screen.findByDisplayValue('The words.')).toBe(box);
    expect(box.disabled).toBe(false);
    expect(plusBeside(box)).not.toBeNull();
  });

  it('is gone once the lease is taken', async () => {
    let tick: (() => void) | null = null;
    const real = window.setInterval.bind(window);
    vi.spyOn(window, 'setInterval').mockImplementation(((fn: () => void, ms?: number) => (ms === 60_000 ? ((tick = fn), 1) : real(fn, ms))) as never);
    vi.spyOn(api, 'documentRead').mockResolvedValue(doc as never);
    vi.spyOn(api, 'renewLease').mockRejectedValue(new RequestFailed(409, null));
    render(wrap(<Editor residentId="r1" path="notes/a.md" onDone={() => undefined} />));
    const box = (await screen.findByDisplayValue('The words.')) as HTMLTextAreaElement;
    expect(plusBeside(box)).not.toBeNull();
    await act(async () => tick?.());
    expect(await screen.findByText(/the lease was taken/)).toBeTruthy();
    expect(box.disabled).toBe(true);
    expect(plusBeside(box)).toBeNull();
  });
});
