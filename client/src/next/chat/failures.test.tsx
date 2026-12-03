import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, renderHook, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { Session, Transcript } from '../../api/types';
import { useGenerations } from '../state/generations';
import { useChat } from './useChat';
import { residentKey } from '../state/keys';

// brain#143 (the witness, 2026-12-01): a failed turn showed in the chat
// and under the bell, acting on the chat's did not clear the bell's, and
// clearing them ran duplicate turns. One record, two views: the chat acts
// on the server's record, a second retry is refused in words, and a
// failure settled in the bell leaves the chat when its notice reads the
// list again.

const failure = { turn_ref: 't-1', session_key: 'k', reason: 'brain_turn_crashed', failed_at: '2026-12-01T20:24:00Z' };
const transcript: Transcript = { session: { key: 'k' } as unknown as Session, messages: [], drew_on: {} };

function setup() {
  vi.spyOn(api, 'mainSession').mockResolvedValue({ key: 'k' } as never);
  vi.spyOn(api, 'transcriptPage').mockResolvedValue({ ...transcript, more: false });
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const wrapper = ({ children }: { children: ReactNode }) => <QueryClientProvider client={client}>{children}</QueryClientProvider>;
  return { client, wrapper };
}

describe('a failed turn in the chat is the record the bell shows', () => {
  afterEach(() => {
    vi.restoreAllMocks();
    useGenerations.setState({ by: {} } as never);
  });

  it('runs again through the record once, and says the second is refused', async () => {
    vi.spyOn(api, 'captureFailures').mockResolvedValue([failure] as never);
    const retry = vi
      .spyOn(api, 'retryFailure')
      .mockResolvedValueOnce({ started: 'Wake her now' })
      .mockRejectedValueOnce(
        new RequestFailed(409, { kind: 'brain_failure_retried', meaning: 'that failed turn was already run again, from the chat or the bell, and runs once (brain#143)', request_id: 'req-1' }),
      );
    const submit = vi.spyOn(api, 'submit');
    const { wrapper } = setup();
    const { result } = renderHook(() => useChat('r'), { wrapper });

    await waitFor(() => expect(result.current.unanswered.map((f) => f.turn_ref)).toEqual(['t-1']));

    await act(() => result.current.retryFailure('t-1'));
    expect(result.current.failureSaid['t-1']).toBe('Started: Wake her now.');

    await act(() => result.current.retryFailure('t-1'));
    expect(retry).toHaveBeenCalledTimes(2);
    expect(result.current.failureSaid['t-1']).toMatch(/already run again/);
    // Never sent again as a message of his: the record runs it, once.
    expect(submit).not.toHaveBeenCalled();
  });

  it('dismissing one the bell settled already says so, and the notice clears both', async () => {
    const failures = vi.spyOn(api, 'captureFailures').mockResolvedValueOnce([failure] as never);
    const resolve = vi.spyOn(api, 'resolveFailure').mockResolvedValue({ already: 'retried' });
    const { client, wrapper } = setup();
    const { result } = renderHook(() => useChat('r'), { wrapper });
    await waitFor(() => expect(result.current.unanswered).toHaveLength(1));

    // The bell settled it; this view had not heard yet.
    failures.mockResolvedValue([] as never);
    await act(() => result.current.dismissFailure('t-1'));
    expect(resolve).toHaveBeenCalledWith('r', 'k', 't-1', 'dismissed from the chat');
    expect(result.current.failureSaid['t-1']).toBe('Already run again.');
    await waitFor(() => expect(result.current.unanswered).toHaveLength(0));

    // And a settling heard as the conversation's notice reads the list
    // again (`live/notices.ts`), with no poll.
    const reads = failures.mock.calls.length;
    await act(() => client.invalidateQueries({ queryKey: residentKey('r', 'capture-failures') }));
    expect(failures.mock.calls.length).toBe(reads + 1);
  });
});
