import { QueryClient } from '@tanstack/react-query';
import { RequestTimedOut } from '../../api/client';

/**
 * The app's one query client: here, so a subject switch can wait on what
 * the new view reads. A failed read is tried once more, but a read that
 * timed out is not: a second wait would double the time before the page
 * says it failed and offers Reload.
 */
export const queries = new QueryClient({
  defaultOptions: { queries: { staleTime: 60_000, refetchOnWindowFocus: false, retry: (n, e) => n < 1 && !(e instanceof RequestTimedOut) } },
});
