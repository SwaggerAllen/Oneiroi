import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, renderHook, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { Session } from '../../api/types';
import { keysFor } from '../live/notices';
import { residentKey } from '../state/keys';
import { useChat } from './useChat';

// client#183 (2026-12-31): every chat notice read the main session's key
// again, a POST, once a second through a burst of her letters moving.

describe("the main session's key", () => {
  afterEach(() => vi.restoreAllMocks());

  it('is asked for once, whatever notices read the chat again', async () => {
    const main = vi.spyOn(api, 'mainSession').mockResolvedValue({ key: 'k' } as never);
    const page = vi.spyOn(api, 'transcriptPage').mockResolvedValue({ session: { key: 'k' } as unknown as Session, messages: [], drew_on: {}, more: false });
    vi.spyOn(api, 'captureFailures').mockResolvedValue([] as never);

    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    const wrapper = ({ children }: { children: ReactNode }) => <QueryClientProvider client={client}>{children}</QueryClientProvider>;
    const { result } = renderHook(() => useChat('r'), { wrapper });
    await waitFor(() => expect(result.current.key).toBe('k'));
    await waitFor(() => expect(page).toHaveBeenCalledTimes(1));

    const notices = ['memory-r', 'conversation-r-k', 'no-such-stream'].map((stream) => ({ kind: null, stream, ref: null, position: 1 }));
    for (const notice of notices) {
      for (const queryKey of keysFor('r', notice)) await act(() => client.invalidateQueries({ queryKey }));
    }
    // A reset reads her whole root again.
    await act(() => client.invalidateQueries({ queryKey: residentKey('r') }));

    expect(page.mock.calls.length).toBeGreaterThan(1);
    expect(main).toHaveBeenCalledTimes(1);
  });
});
