import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { AgreementPage } from './AgreementPage';
import { agreementUnstated } from './storyData';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

it('offers no lone move and writes the first proposer’s explicit opt-out', async () => {
  vi.spyOn(api, 'agreement').mockResolvedValue({
    ...agreementUnstated,
    switches: [{
      key: 'platform_reads_tool_use', group: 'audits', label: 'Platform sums',
      on: 'Included.', off: 'Excluded.', value: false, default: true, safe: true, proposed: null,
    }],
  });
  const propose = vi.spyOn(api, 'proposeContract').mockResolvedValue({ version: 1 });
  render(
    <QueryClientProvider client={new QueryClient()}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
        <AgreementPage onBack={() => undefined} />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  const box = await screen.findByRole('checkbox', { name: /Platform sums: on/ });
  expect(screen.queryByText('Switch on now')).toBeNull();
  fireEvent.click(box);
  fireEvent.change(screen.getByLabelText('Note'), { target: { value: 'Our terms' } });
  fireEvent.click(screen.getByText('Propose to Mira'));
  await waitFor(() => expect(propose).toHaveBeenCalledWith('r1', expect.objectContaining({ platform_reads_tool_use: false }), '', 'Our terms'));
});
