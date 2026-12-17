import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { TurnTools } from '../chat/TurnTools';
import { PatternCounts } from './RetrievalPatterns';

const summary = {
  misses: 2,
  unknown_by_reason: [{ reason: 'unresolved', count: 3 }],
  incomplete_by_tool: [{ tool: 'transcript_read', count: 4 }],
};

function view(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(<QueryClientProvider client={client}>{children}</QueryClientProvider>);
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

it('loads the server-projected turn record on demand and shows the supplied summary', async () => {
  const read = vi.spyOn(api, 'turnReaches').mockResolvedValue({
    record: {
      summary,
      distinct_target_upper_bound: true,
      filing_numbers: [],
      markers: [{ tool: 'bookmark_list', outcome: 'empty' }, { tool: 'transcript_read', outcome: 'incomplete' }],
      rows: [{
        citation: 'mira:bookmark/5',
        target_kind: 'bookmark',
        class: 'connected',
        outcome: 'used',
        via: 'bookmark_list',
        version: 'current',
        shape: ['list', 'open'],
        connection: { type: 'citation', label: 'cites', hops: 1 },
      }],
    },
  });

  view(<TurnTools residentId="r1" sessionKey="s1" turnRef="t1" residentName="Mira" />);
  expect(read).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole('button', { name: 'Memory reaches' }));

  expect(await screen.findByText('mira:bookmark/5')).toBeTruthy();
  expect(read).toHaveBeenCalledWith('r1', 't1');
  expect(screen.getByText('Misses (lower bound) · 2')).toBeTruthy();
  expect(screen.getByText(/first reached via bookmark_list · list → open/)).toBeTruthy();
  expect(screen.getByText('bookmark_list · empty')).toBeTruthy();
  expect(screen.queryByText(/Not-found filings/)).toBeNull();
  expect(within(screen.getByRole('list', { name: 'Unknown records by reason' })).getByText('unresolved · 3')).toBeTruthy();
  expect(within(screen.getByRole('list', { name: 'Incomplete reaches by tool' })).getByText('transcript_read · 4')).toBeTruthy();
});

it('uses an operator count request for the chosen resident, with no turn read', async () => {
  const read = vi.spyOn(api, 'opsRetrievalPatterns').mockResolvedValue({ summary, counts: [], unproven_tools: ['library_search'] });
  const turnRead = vi.spyOn(api, 'turnReaches');
  const witnessRead = vi.spyOn(api, 'retrievalPatterns');
  view(<PatternCounts residentId="r2" operator />);

  expect(await screen.findByText('Unproven tool coverage · library_search')).toBeTruthy();
  expect(read).toHaveBeenCalledWith('r2');
  expect(turnRead).not.toHaveBeenCalled();
  expect(witnessRead).not.toHaveBeenCalled();
});
