import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { Nouns } from './Nouns';

// The 64.10 review's fourth round: Start and Rewrite offer only his own declared
// domains, and a refused act leaves his words in place (kumbukumbu/memory#9).
afterEach(() => { cleanup(); vi.restoreAllMocks(); });

const agreement = {
  persons: { witness: 'account:a', resident: 'resident:r' },
  domains: [{ person: 'account:a', domain: 'recovery' }, { person: 'resident:r', domain: 'duet' }, { person: 'account:b', domain: 'brother' }],
};
const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'h', history: [], backlinks: [], observations: [], statement: [],
  candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'I owe my brother.', state: 'live', label: 'Quoted', source: 'transcript/s/t', labels: [{ domain: 'secrets', person: 'account:b' }] }] };
const nouns = { documents: [doc], proposals: [], goals: { cut_over: true, migrated: null, list: [], framing: [] } };

// The page with its reads stubbed; each statement act refused once, then accepted.
function page(target = '') {
  vi.spyOn(api, 'nouns').mockResolvedValue(nouns as never);
  vi.spyOn(api, 'agreement').mockResolvedValue(agreement as never);
  const write = vi.spyOn(api, 'nounStatement').mockRejectedValueOnce(new Error('That domain is not yours.')).mockResolvedValue({ rows: [] });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}>
    <Nouns residentId="r" target={target} onOpen={vi.fn()} onBack={vi.fn()} />
  </QueryClientProvider>);
  return write;
}
const options = (label: string) => [...(screen.getByLabelText(label) as HTMLSelectElement).options].map(o => o.value);

it("offers only his declared domains on Start and Rewrite, never another person's", async () => {
  page();
  fireEvent.click(await screen.findByText('Start a goal or project'));
  await waitFor(() => expect(options('Its domain, name and first part')).toEqual(['common_room', 'recovery']));
  cleanup();
  page('noun/9');
  fireEvent.click(await screen.findByText('Rewrite'));
  // The candidate's own domain, with its person, stays offered beside his.
  await waitFor(() => expect(options('Its domain')).toEqual(['common_room', 'secrets', 'recovery']));
});

it('keeps what he typed in Start when the act is refused, and clears it once it succeeds', async () => {
  const write = page();
  fireEvent.click(await screen.findByText('Start a goal or project'));
  fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Stay sober' } });
  fireEvent.change(screen.getByLabelText('Its words'), { target: { value: 'For the kids.' } });
  fireEvent.click(screen.getByText('Start'));
  expect(await screen.findByRole('alert')).toBeTruthy();
  expect((screen.getByLabelText('Name') as HTMLInputElement).value).toBe('Stay sober');
  expect((screen.getByLabelText('Its words') as HTMLTextAreaElement).value).toBe('For the kids.');
  fireEvent.click(screen.getByText('Start'));
  fireEvent.click(await screen.findByText('Start a goal or project'));
  expect((screen.getByLabelText('Name') as HTMLInputElement).value).toBe('');
  expect((screen.getByLabelText('Its words') as HTMLTextAreaElement).value).toBe('');
  expect(write).toHaveBeenCalledTimes(2);
});

it('keeps his rewrite when the act is refused, and closes it once it succeeds', async () => {
  const write = page('noun/9');
  fireEvent.click(await screen.findByText('Rewrite'));
  fireEvent.change(screen.getByLabelText('Rewrite'), { target: { value: 'I owe my brother money.' } });
  fireEvent.click(screen.getByText('Save'));
  expect(await screen.findByRole('alert')).toBeTruthy();
  expect((screen.getByLabelText('Rewrite') as HTMLTextAreaElement).value).toBe('I owe my brother money.');
  fireEvent.click(screen.getByText('Save'));
  await waitFor(() => expect(screen.queryByLabelText('Rewrite')).toBeNull());
  expect(write).toHaveBeenCalledTimes(2);
});

it('keeps the words box when the act is refused, and closes it once it succeeds', async () => {
  const write = page();
  fireEvent.click(await screen.findByText('Write framing'));
  fireEvent.change(screen.getByLabelText('Write framing'), { target: { value: 'Family first, a long edit.' } });
  fireEvent.click(screen.getByText('Save'));
  expect(await screen.findByRole('alert')).toBeTruthy();
  expect((screen.getByLabelText('Write framing') as HTMLTextAreaElement).value).toBe('Family first, a long edit.');
  fireEvent.click(screen.getByText('Save'));
  await waitFor(() => expect(screen.queryByLabelText('Write framing')).toBeNull());
  expect(write).toHaveBeenCalledTimes(2);
});
