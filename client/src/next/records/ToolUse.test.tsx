import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { api, RequestFailed, type ToolUseAudience } from '../../api/client';
import { ToolUse } from './ToolUse';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function open(audience: ToolUseAudience) {
  render(<QueryClientProvider client={new QueryClient()}><ToolUse audience={audience} /></QueryClientProvider>);
  fireEvent.click(screen.getByRole('button'));
}

const row = { period: '2026-10', family: 'letter', action: 'send', kind: 'write', outcome: 'refused', turn_kind: 'runner', model: 'unrecorded', calls: 5 } as const;

it('refreshing a witness read drops old counts when permission is withdrawn', async () => {
  const read = vi.spyOn(api, 'toolUse').mockResolvedValueOnce({ counts: [row] }).mockRejectedValue(new RequestFailed(403, null));
  open({ resident: 'r1' });
  await screen.findByText('5 · letter send');
  expect(read).toHaveBeenCalledWith({ resident: 'r1' });
  fireEvent.click(screen.getByText('Refresh counts'));
  await screen.findByText(/agreement does not give/);
  expect(screen.queryByText(/letter send/)).toBeNull();
});

it.each(['household', 'platform'] as const)('shows %s sums and filters the returned rows', async (audience) => {
  const read = vi.spyOn(api, 'toolUse').mockResolvedValue({ counts: [row] });
  open(audience);
  await screen.findByText(/model unrecorded/);
  expect(read).toHaveBeenCalledWith(audience);
  expect(!!screen.queryByText(/infer whose counts/)).toBe(audience === 'platform');
  fireEvent.change(screen.getByRole('searchbox'), { target: { value: 'journal' } });
  expect(screen.queryByText(/letter send/)).toBeNull();
});
